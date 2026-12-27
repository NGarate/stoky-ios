import Foundation
import StokyAPI

/// The queue on disk: `{v, pending, failed}`, read and replaced whole.
struct QueueFile {
    struct Contents: Codable {
        var v = 1
        var pending: [QueuedOperation] = []
        var failed: [FailedOperation] = []
    }

    let url: URL
    /// Replaced by the tests that need a save to fail or to be photographed.
    var write: (Data, URL) throws -> Void = AccountDirectory.write

    init(directory: URL) {
        url = directory.appendingPathComponent("queue.json")
    }

    func save(pending: [QueuedOperation], failed: [FailedOperation]) throws {
        try write(JSONEncoder().encode(Contents(pending: pending, failed: failed)), url)
    }

    /// Throws only when what is on the device could not be read, or could not
    /// be set aside: either way it must not be written over.
    func load(now: Date) throws -> (contents: Contents, damaged: Bool) {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return (Contents(), false)
        }

        let saved = try? JSONDecoder().decode(Readable.self, from: data)
        let contents = Contents(pending: saved?.pending.compactMap(\.value) ?? [],
                                failed: saved?.failed.compactMap(\.value) ?? [])
        let damaged = saved.map {
            $0.v != 1 || $0.pending.count != contents.pending.count || $0.failed.count != contents.failed.count
        } ?? true
        if damaged {
            // Copied, not moved: until the next save lands, this file is the
            // only one that holds the changes that could be read.
            let date = ISO8601.string(now).replacingOccurrences(of: ":", with: "")
            try FileManager.default.copyItem(
                at: url, to: url.deletingLastPathComponent().appendingPathComponent("queue-damaged-\(date).json"))
        }
        return (contents, damaged)
    }

    private struct Readable: Decodable {
        var v: Int
        var pending: [Lossy<QueuedOperation>]
        var failed: [Lossy<FailedOperation>]
    }

    private struct Lossy<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: any Decoder) { value = try? Value(from: decoder) }
    }
}
