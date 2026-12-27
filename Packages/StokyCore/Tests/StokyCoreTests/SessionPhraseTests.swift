import Foundation
import Testing
import StokyAPI
@testable import StokyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
struct SessionPhraseTests {
    private let phone = SignInPhone()

    private nonisolated static let root: URL = {
        var root = URL(filePath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root
    }()

    /// Both catalogues, read from the app: a key that is not there would be
    /// shown to the person as it is.
    private static let catalogues: [Bool: JSONValue] = {
        func read(_ name: String) -> JSONValue {
            let file = root.appending(path: "App/Resources/\(name).xcstrings")
            return (try? JSONValue.parse(Data(contentsOf: file)))?["strings"] ?? .null
        }
        return [false: read("Localizable"), true: read("AppOnly")]
    }()

    private func exists(_ phrase: Phrase) -> Bool {
        let languages = Self.catalogues[phrase.isAppOnly]?[phrase.key]?["localizations"]
        return ["es", "en"].allSatisfy { languages?[$0]?["stringUnit"]?["value"]?.stringValue?.isEmpty == false }
    }

    @Test func everyReasonIsInBothLanguages() {
        for reason in FailureReason.allCases {
            #expect(exists(reason.why), "\(reason)")
            #expect(exists(reason.status), "\(reason)")
        }
        for phrase in [Phrase.writeNotSent, .writeUnknown, .web("snackbar.undoTooLate"), .web("offline.discarded")] {
            #expect(exists(phrase), "\(phrase.key)")
        }
    }

    /// No screen can be built without the banner by forgetting it. Read from the
    /// source, since nothing that draws runs here.
    @Test func everySignedInScreenBeginsWithTheBanner() throws {
        let screens = Self.root.appending(path: "App/Sources/Screens")
        let files = try #require(FileManager.default.enumerator(at: screens, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && !$0.path.contains("/SignIn/") }
        var found = 0
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.hasPrefix("//") }
            for start in lines.indices where lines[start].contains("PageScaffold(") {
                let opening = try #require(lines[start...].firstIndex { $0.hasSuffix("{") })
                #expect(lines[opening + 1] == "SyncBanner()", "\(file.lastPathComponent): \(lines[start])")
                found += 1
            }
        }
        #expect(found > 0)
    }

    @Test func everyStateHasItsSentence() async throws {
        let session = try await phone.session()
        #expect(session.syncPhrase == nil)
        var said: [Phrase] = []
        func say() throws { said.append(try #require(session.syncPhrase)) }

        session.tick("a")
        try say() // pending
        session.notices.undo(try #require(session.notices.visible.first).id)

        let gate = Gate()
        phone.server.gate = gate
        session.tick("b", undo: false)
        await gate.arrival()
        #expect(session.sync.state == .syncing)
        try say() // syncing
        gate.open()
        await settle()

        phone.server.answers = ["inventory.consumeStock": .refusal(409), "shopping.updateItem": .refusal(400)]
        session.tick("c", undo: false)
        await settle()
        try say() // failed
        session.consume("milk")
        await settle()
        try say() // needsReconciliation
        for change in session.queue.state.failed { session.queue.discard(change.id) }

        phone.server.answers["shopping.updateItem"] = .init(body: "<html>")
        session.tick("d", undo: false)
        for _ in 0..<8 {
            session.sendNow()
            await settle()
        }
        try say() // notStoky

        #expect(said == [
            .web("offline.pending", ["count": 1]), .web("offline.syncing"), .web("offline.failed", ["count": 1]),
            .web("offline.needsReconciliation", ["count": 1]), .app("sync.notStoky", ["count": 1]),
        ])
        let rest: [Phrase] = [.web("offline.needsSignin"), .web("security.passkeysSignedOut"), .web("offline.needsReview"),
                              .web("offline.unsaved"), .web("offline.full"), .web("offline.unrepresented"),
                              .app("sync.mayBeSaved")]
        for phrase in said + rest { #expect(exists(phrase), "\(phrase.key)") }
    }

    /// First sent more than 80 days ago: a doubt, and not a refusal.
    @Test func aChangeThatMayBeSavedIsNotCalledUnsaved() async throws {
        let session = try await phone.session()
        phone.server.answers["shopping.updateItem"] = .offline
        session.tick("a", undo: false)
        await settle()
        await phone.clock.advance(81 * day)
        #expect(session.queue.reasons == [.mayBeSaved])
        #expect(session.syncPhrase == .app("sync.mayBeSaved", ["count": 1]))

        // Beside a refusal, the sentence that covers both.
        phone.server.answers["shopping.updateItem"] = .refusal(400)
        session.tick("b", undo: false)
        await settle()
        #expect(session.syncPhrase == .web("offline.failed", ["count": 2]))

        // "It did not happen, send it."
        phone.server.answers = [:]
        session.retry(try #require(session.queue.state.failed.first))
        await settle()
        #expect(session.failed == ["b"])
    }

    @Test func waitingAndSendingAreSaidOnce() async throws {
        let session = try await phone.session()
        let gate = Gate()
        phone.server.gate = gate
        session.tick("a", undo: false)
        #expect(session.spokenSync == .pending)
        await gate.arrival()
        #expect(session.sync.state == .syncing)
        #expect(session.spokenSync == .pending)
        gate.open()
        await settle()
        #expect(session.spokenSync == .synced)
    }

    @Test func aDiscardedChangeCanBeTakenBack() async throws {
        let session = try await phone.session()
        phone.server.answers["shopping.updateItem"] = .refusal(400)
        session.tick("a", undo: false)
        await settle()
        let change = try #require(session.queue.state.failed.first)
        session.discard(change, named: "Marcaste «a»")
        #expect(session.failed == [])
        let notice = try #require(session.notices.visible.first)
        #expect(notice.phrase == .web("offline.discarded", ["label": "Marcaste «a»"]))
        // As long as every other undo: 30 seconds for this person.
        await phone.clock.advance(29)
        session.notices.undo(notice.id)
        await settle()
        #expect(session.failed == ["a"])
    }

    // MARK: Values

    private func words(_ values: [String: JSONValue]) -> [String: String] {
        Phrase.web("k", values).arguments { "\($0) \($1["count"] ?? "")" }
    }

    @Test func aStoredUnitBecomesAWord() {
        #expect(words(["quantity": 24, "unit": "ud", "name": "Pan"])
            == ["quantity": "24", "unit": "common.unitCount 24", "name": "Pan"])
        #expect(words(["stock": 1, "unit": "unit"])["unit"] == "common.unitCount 1")
        #expect(words(["quantity": 0.5, "unit": "kg"]) == ["quantity": "0.5", "unit": "kg"])
        #expect(words(["name": "Pan", "note": nil]) == ["name": "Pan"])
    }

    // MARK: Direct writes

    @Test func aDirectWriteThatThrewIsOneOfFour() async throws {
        let session = try await phone.session()
        func outcome(_ answer: ScriptedServer.Answer) async -> String {
            phone.server.answers["store.delete"] = answer
            do {
                _ = try await session.client.call(Procedures.Store.delete, ByID(id: "s"))
                return "no error"
            } catch {
                return switch session.outcome(of: error) {
                case .applied: "applied"
                case .refused(let verdict): "refused \(verdict.httpStatus) \(verdict.message)"
                case .notSent: "not sent"
                case .unknown: "unknown"
                }
            }
        }
        #expect(await outcome(.ok) == "no error")
        #expect(await outcome(.init(body: #"{"result":{"data":{"json":[1]}}}"#)) == "applied")
        #expect(await outcome(.refusal(409, "in use")) == "refused 409 in use")
        #expect(await outcome(.offline) == "not sent")
        #expect(await outcome(.init(failure: .cannotConnectToHost)) == "not sent")
        #expect(await outcome(.init(failure: .timedOut)) == "unknown")
        #expect(await outcome(.init(failure: .networkConnectionLost)) == "unknown")
        #expect(await outcome(.init(status: 502, body: "<html>")) == "unknown")
        #expect(!session.needsSignIn)
        #expect(await outcome(.ended) == "refused 401 Not signed in")
        #expect(session.needsSignIn)
    }
}
