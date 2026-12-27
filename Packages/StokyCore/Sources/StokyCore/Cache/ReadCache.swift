import Foundation
import Observation
import StokyAPI

/// What one account's screens last saw: `stoky/src/lib/offline/persist.ts` and
/// the query client of `src/lib/trpc/client.tsx`. Seven reads are also kept on
/// disk, so the app opens without a signal; the rest last as long as this does.
/// Made with the account and gone with it. Screens read it through a `Loader`.
// shortcut: memory is not trimmed until the account goes, so a photograph
// (`receipt.getImage`) is asked for with `client.call`; drop the oldest entries
// if a session is ever seen to hold too much.
@MainActor
@Observable
public final class ReadCache {
    /// `MAX_AGE_MS`: an older answer is not shown.
    nonisolated static let maxAge: TimeInterval = 24 * 60 * 60
    /// `staleTime`: a newer one is not asked for again.
    static let staleAfter: TimeInterval = 30
    /// `PERSISTED_QUERIES`: what a screen needs before it can show anything.
    /// Not everything, because this is a copy of household data on a device.
    static let persisted: Set<String> = [
        Procedures.Shopping.getBuyList.path,
        Procedures.Shopping.getById.path,
        Procedures.Shopping.list.path,
        Procedures.Inventory.getStockOverview.path,
        Procedures.Inventory.getExpiringItems.path,
        Procedures.Inventory.getExpiredItems.path,
        Procedures.Product.list.path,
    ]

    /// Moves when whatever is on screen should look again.
    private(set) var revision = 0
    /// Moves when no answer from before can be trusted.
    @ObservationIgnored private(set) var mark = 0

    @ObservationIgnored let client: TRPCClient
    @ObservationIgnored let report: (any Error) -> Void
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let pause: (TimeInterval) async -> Void

    private struct Entry {
        var value: any Sendable
        var fetchedAt: Date
        var mark: Int
    }
    @ObservationIgnored private var entries: [String: Entry] = [:]
    @ObservationIgnored private let files: ReadFiles

    /// - Parameters:
    ///   - root: the directory that holds every account's own, as `WriteQueue`'s.
    ///   - report: hears every read that failed; a 401 is among them.
    public init(client: TRPCClient, userId: String, root: URL, report: @escaping (any Error) -> Void,
                now: @escaping () -> Date = { Date() },
                pause: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.client = client
        self.report = report
        self.now = now
        self.pause = pause
        files = ReadFiles(directory: AccountDirectory.url(for: client.server, userId: userId, in: root)
            .appendingPathComponent("reads", isDirectory: true))
    }

    /// A drain sent something, or a write went straight to the server: what is
    /// on screen is asked for again now, and everything else when it is opened.
    public func serverChanged() {
        mark += 1
        revision += 1
    }

    /// The app came to the foreground, or the signal came back: what is on
    /// screen is asked for again if it is stale or its last refresh failed.
    public func recheck() {
        revision += 1
    }

    /// Sign-out. Nothing is written after it, not even an answer already on
    /// its way, so call it before the queue removes the account's directory.
    public func purge() async {
        entries = [:]
        await files.purge()
    }

    // MARK: For the loader

    func entry<Output>(_ key: String, as type: Output.Type) -> (value: Output, fetchedAt: Date)? {
        guard let entry = entries[key], Self.isServable(entry.fetchedAt, at: now()),
              let value = entry.value as? Output else { return nil }
        return (value, entry.fetchedAt)
    }

    /// Whether asking again would be a waste.
    func isFresh(_ key: String) -> Bool {
        guard let entry = entries[key], entry.mark == mark else { return false }
        return (0..<Self.staleAfter).contains(now().timeIntervalSince(entry.fetchedAt))
    }

    /// Brings what the device kept into memory, if there is anything. Shown,
    /// never trusted: a copy written seconds before the queue drained would
    /// otherwise pass for fresh, so no mark matches this one.
    func restore<Input, Output>(_ procedure: Procedure<Input, Output>, _ key: String) async {
        guard entries[key] == nil, Self.persisted.contains(procedure.path),
              let saved = await files.read(procedure, key, now: now()), entries[key] == nil else { return }
        entries[key] = Entry(value: saved.value, fetchedAt: saved.fetchedAt, mark: -1)
    }

    /// - Parameter mark: the cache's when the question was asked.
    func remember(_ value: any Sendable, _ key: String, fetchedAt: Date, mark: Int) {
        entries[key] = Entry(value: value, fetchedAt: fetchedAt, mark: mark)
    }

    func persist(_ payload: JSONValue, path: String, _ key: String, fetchedAt: Date) async {
        guard Self.persisted.contains(path) else { return }
        await files.write(StoredRead(key: key, fetchedAt: fetchedAt, payload: payload))
    }

    /// Either way from now: a clock set back must not make an answer eternal.
    nonisolated static func isServable(_ fetchedAt: Date, at now: Date) -> Bool {
        abs(now.timeIntervalSince(fetchedAt)) <= maxAge
    }
}

struct StoredRead: Codable {
    var v = 1
    var key: String
    var fetchedAt: Date
    var payload: JSONValue
}

/// The files, one for each question, away from the main actor: a catalogue with
/// its nutrition data takes a quarter of a second to read.
actor ReadFiles {
    private let directory: URL
    private var isSwept = false
    private var isPurged = false

    init(directory: URL) { self.directory = directory }

    /// Nothing when there is no file. One that cannot be read, is too old or
    /// answers another question is removed: unlike the queue, this can be lost.
    func read<Input, Output>(_ procedure: Procedure<Input, Output>, _ key: String,
                             now: Date) -> (value: Output, fetchedAt: Date)? {
        sweep()
        let file = Self.file(for: key, in: directory)
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(StoredRead.self, from: data),
              stored.v == 1, stored.key == key, ReadCache.isServable(stored.fetchedAt, at: now),
              let value = try? procedure.decode(stored.payload) else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return (value, stored.fetchedAt)
    }

    /// Not written is a slower app, not a broken one.
    func write(_ read: StoredRead) {
        guard !isPurged, let data = try? JSONEncoder().encode(read) else { return }
        try? AccountDirectory.write(data, to: Self.file(for: read.key, in: directory))
    }

    func purge() {
        isPurged = true
        try? FileManager.default.removeItem(at: directory)
    }

    /// Questions nobody asks again, an old search or a deleted list, would
    /// leave their answers on the device for good.
    private func sweep() {
        guard !isSwept else { return }
        isSwept = true
        let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        for file in files ?? [] {
            let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let written, !ReadCache.isServable(written, at: Date()) { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// The path, to tell what it is, and a hash of the key (FNV-1a), whose text
    /// has no limit. Two keys may share one: that is why the file holds its own.
    static func file(for key: String, in directory: URL) -> URL {
        let hash = key.utf8.reduce(14_695_981_039_346_656_037 as UInt64) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return directory.appendingPathComponent("\(key.prefix { $0 != " " })-\(String(hash, radix: 16)).json")
    }
}
