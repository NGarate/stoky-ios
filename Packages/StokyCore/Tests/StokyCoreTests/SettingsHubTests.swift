import Foundation
import StokyAPI
import Testing
@testable import StokyCore

/// Ported from `SettingsPage.test.tsx`, over the web's Spanish for the words
/// the tests look for.
@MainActor
struct SettingsHubTests {
    private static let spanish = [
        "settings.hub.groupHouse": "Organizar la casa", "settings.hub.groupLook": "Cómo se ve y cómo avisa",
        "settings.hub.groupData": "Tus datos", "settings.hub.exportTitle": "Descargar tus datos",
        "settings.snackbarDuration": "Duración de los avisos",
        "settings.hub.locationsDescription": "Di dónde guardas los productos: la nevera, la despensa",
        "household.tabNameLabel": "Nombre en la pestaña del navegador",
    ]

    private func hub(_ search: String = "", _ admin: Permission = .allowed) -> SettingsHub {
        SettingsHub(admin: admin, search: search) { Self.spanish[$0.key] ?? "" }
    }

    @Test func inTheOwnersOrder() {
        #expect(hub().sections.map(\.id) == [.house, .look, .security, .data, .accounts])
        #expect(hub().sections.map(\.settings) == [
            [.household, .people, .locations, .stores], [.language, .snackbar, .theme, .screen],
            [.security], [.unsaved, .export], [.accounts],
        ])
    }

    @Test(arguments: [Permission.refused, .unknown])
    func theHouseholdsNamesAreForWhoMayChangeThem(admin: Permission) {
        #expect(hub("", admin).sections[0].settings == [.people, .locations, .stores])
        // The server refuses the export to anyone else, so it is not offered.
        #expect(hub("", admin).sections[3].settings == [.unsaved])
        // Nor are they found, which would keep a group with nothing in it.
        #expect(hub("pestaña", admin).found == 0)
        #expect(hub("pestaña").sections.map(\.settings) == [[.household]])
    }

    @Test func accentsAndCapitalsAreNotInTheWay() {
        #expect(hub("  DURACION ").sections.map(\.settings) == [[.snackbar]])
        #expect(hub("nevera").sections.map(\.settings) == [[.locations]])
    }

    @Test func aGroupIsFoundWholeByItsName() {
        #expect(hub("tus datos").sections.map(\.id) == [.data])
        #expect(hub("tus datos").found == 2)
        #expect(hub("zzz").sections.isEmpty)
    }

    // MARK: Its controls

    @Test func theNamesAreSentAsTheWebSendsThem() async throws {
        let session = try await phone.session(role: "OWNER")
        phone.server.answers["household.update"] = try .contract("household.update")
        var names = HouseholdNames(session.me?.household)
        #expect(names.name == "Casa")
        names.name = "Casa Contratos"
        names.tabName = "Casa"
        #expect(await session.rename(household: names) == nil)
        #expect(phone.server.sent("household.update") == (try request("household.update")))
        // `me` holds the name.
        #expect(phone.server.requests.last?.url?.lastPathComponent == "auth.me")
    }

    @Test func aHouseholdHasAName() {
        var names = HouseholdNames(nil)
        #expect(!names.canSave)
        names.name = "   "
        #expect(!names.canSave)
        names.name = String(repeating: "a", count: 200)
        #expect(names.canSave)
        names.appName = String(repeating: "a", count: 201)
        #expect(!names.canSave)
    }

    /// Four ways a direct write ends, and only one asks again for nothing.
    @Test func eachEndOfAWriteSaysWhatIsTrue() async throws {
        let session = try await phone.session()
        func set(_ answer: ScriptedServer.Answer) async -> (Phrase?, Int) {
            phone.server.answers["auth.setSnackbarDuration"] = answer
            let mark = session.reads.mark
            return (await session.setNotices(.forever), session.reads.mark - mark)
        }
        #expect(await set(.offline) == (.writeNotSent, 0))
        #expect(await set(.lost) == (.writeUnknown, 1))
        #expect(await set(.no(500, "INTERNAL_SERVER_ERROR")) == (.web("stores.saveFailed"), 0))
        // Applied, whatever the answer looks like.
        #expect(await set(.init(body: #"{"result":{"data":{"json":7}}}"#)) == (nil, 1))
        #expect(await set(try .contract("auth.setSnackbarDuration")) == (nil, 1))
        #expect(await set(.ended) == (.web("security.passkeysSignedOut"), 0))
        #expect(session.needsSignIn)
    }

    private let phone = SignInPhone()

    // MARK: Export

    @Test func theFileKeepsTheExactAmounts() async throws {
        phone.server.answers["data.exportHousehold"] = try .contract("data.exportHousehold")
        let session = try await phone.session(role: "OWNER")
        let payload = try await session.client.call(Procedures.Data.exportHousehold)
        let file = try await HouseholdExport.file(payload)
        #expect(try JSONValue.parse(file) == JSONValue.parse(contract("data.exportHousehold"))["result"]?["data"]?["json"])
        #expect(String(decoding: file, as: UTF8.self).contains("\n  \"household\""))
    }

    /// The UTC day, as `toISOString` has it.
    @Test func theFileIsDated() {
        #expect(HouseholdExport.fileName(at: Date(timeIntervalSince1970: 1_798_329_599)) == "stoky-2026-12-26.json")
    }
}
