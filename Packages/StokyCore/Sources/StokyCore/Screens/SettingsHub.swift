import Foundation
import StokyAPI

/// One thing on Configuración, and the words it is found by
/// (`src/app/(dashboard)/settings/page.tsx`).
public enum Setting: Sendable {
    case household, people, locations, stores
    case language, snackbar, theme, screen
    case security
    case unsaved, export
    /// Not on the web: a browser has a profile for each.
    case accounts

    var words: [Phrase] {
        switch self {
        case .household: ["settingsTitle", "nameLabel", "tabNameLabel", "appNameLabel"].map { .web("household.\($0)") }
        case .people: [.web("household.peopleTitle"), .web("household.peopleDescription")]
        case .locations: [.web("settings.hub.locationsTitle"), .web("settings.hub.locationsDescription")]
        case .stores: [.web("settings.hub.storesTitle"), .web("settings.hub.storesDescription")]
        case .language: [.web("settings.language")]
        case .snackbar: [.web("settings.snackbarDuration"), .web("settings.snackbarDurationHint")]
        case .theme: [.web("settings.theme")]
        case .screen: [.web("start.settingsLink"), .web("start.settingsLinkDescription")]
        case .security: [.web("security.title"), .web("security.hubDescription")]
        case .unsaved: [.web("offline.unsavedTitle"), .web("offline.unsavedDescription")]
        case .export: [.web("settings.hub.exportTitle"), .web("settings.hub.exportDescription")]
        case .accounts: [.app("accounts.add")]
        }
    }
}

public enum SettingsGroup: CaseIterable, Sendable {
    case house, look, security, data, accounts

    public var title: Phrase {
        switch self {
        case .house: .web("settings.hub.groupHouse")
        case .look: .web("settings.hub.groupLook")
        case .security: .web("settings.hub.groupSecurity")
        case .data: .web("settings.hub.groupData")
        case .accounts: .app("settings.accountsTitle")
        }
    }

    fileprivate var settings: [Setting] {
        switch self {
        case .house: [.household, .people, .locations, .stores]
        case .look: [.language, .snackbar, .theme, .screen]
        case .security: [.security]
        case .data: [.unsaved, .export]
        case .accounts: [.accounts]
        }
    }
}

/// What Configuración shows for a role and a search. The search looks, without
/// accents or capitals in the way, in a setting's words and its group's name.
public struct SettingsHub {
    public struct Section: Identifiable {
        public let id: SettingsGroup
        public let settings: [Setting]
    }

    /// Without the groups that have nothing left in them.
    public let sections: [Section]
    public var found: Int { sections.reduce(0) { $0 + $1.settings.count } }

    /// - Parameter words: the app's `Messages.text`.
    public init(admin: Permission, search: String, words: (Phrase) -> String) {
        let wanted = Suggestions.fold(search)
        sections = SettingsGroup.allCases.compactMap { group in
            let settings = group.settings.filter { setting in
                // Only who may change the household's names finds them; the web shows
                // the export to everyone and the server then refuses all but admins.
                if [.household, .export].contains(setting), admin != .allowed { return false }
                return wanted.isEmpty || ([group.title] + setting.words).contains { Suggestions.fold(words($0)).contains(wanted) }
            }
            return settings.isEmpty ? nil : Section(id: group, settings: settings)
        }
    }
}

/// The household's names as they are being typed.
public struct HouseholdNames: Equatable, Sendable {
    public var name: String
    public var tabName: String
    public var appName: String

    public init(_ household: Household?) {
        name = household?.name ?? ""
        tabName = household?.tabName ?? ""
        appName = household?.appName ?? ""
    }

    public var canSave: Bool {
        SettingsName.isValid(name) && [tabName, appName].allSatisfy { $0.utf16.count <= SettingsName.longest }
    }

    var input: UpdateHouseholdInput { UpdateHouseholdInput(name: name, tabName: tabName, appName: appName) }
}

/// What a row may be called: `MAX_NAME_LENGTH` in `src/lib/validations/bounds.ts`.
public enum SettingsName {
    static let longest = 200

    public static func isValid(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.utf16.count <= longest
    }
}

/// The household's data as a file (`src/components/settings/ExportButton.tsx`).
public enum HouseholdExport {
    /// Dated, to tell one from the next.
    public static func fileName(at date: Date) -> String {
        "stoky-\(date.formatted(.iso8601.year().month().day())).json"
    }

    /// As the server sent it, exact decimals included, and indented for a person
    /// to read. Away from the main actor: it is everything there is.
    @concurrent
    public static func file(_ payload: JSONValue) async throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(payload)
    }
}
