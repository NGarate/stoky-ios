import Foundation
import Observation
import StokyAPI

/// The accounts on this device and which one is active.
///
/// Account metadata (no secrets) lives in a JSON file under Application
/// Support; secrets live in the Keychain under `Account.keychainKey`. This is
/// the only `@Observable` object that outlives a screen besides the write
/// queue: the same restraint the web applies to its one store.
@MainActor
@Observable
final class AccountStore {
    private(set) var accounts: [Account] = []
    private(set) var activeId: UUID?

    var active: Account? { accounts.first { $0.id == activeId } }

    private let fileURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stoky", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("accounts.json")
        load()
    }

    func add(_ account: Account, secret: Data) throws {
        try Keychain.set(secret, for: account.keychainKey)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        activeId = account.id
        save()
    }

    func update(_ account: Account) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[index] = account
        save()
    }

    func activate(_ id: UUID) {
        guard accounts.contains(where: { $0.id == id }) else { return }
        activeId = id
        save()
    }

    /// Sign-out. The caller purges the account's queue and cache first
    /// (`WriteQueue.purgeAll`), because nothing of the household's may stay
    /// on a device that no longer has its credentials.
    func remove(_ id: UUID) throws {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        try Keychain.remove(account.keychainKey)
        accounts.removeAll { $0.id == id }
        if activeId == id { activeId = accounts.first?.id }
        save()
    }

    func secret(for account: Account) throws -> Data? {
        try Keychain.get(account.keychainKey)
    }

    // MARK: Persistence

    private struct Snapshot: Codable {
        var accounts: [Account]
        var activeId: UUID?
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        accounts = snapshot.accounts
        activeId = snapshot.activeId ?? snapshot.accounts.first?.id
    }

    private func save() {
        let snapshot = Snapshot(accounts: accounts, activeId: activeId)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}
