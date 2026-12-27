import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// Configuración (`src/app/(dashboard)/settings/page.tsx`): by what somebody
/// came to do, with a search for whoever does not know what it is called.
struct SettingsScreen: View {
    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL
    @AppStorage(ThemeMode.key) private var theme = ThemeMode.system

    @State private var search = ""
    // Here and not in the rows, which a search takes away: what was typed stays.
    @State private var names: HouseholdNames?
    @State private var isRenaming = false
    @State private var duration: SnackbarDuration?
    @State private var isSavingDuration = false
    @State private var isExporting = false
    @State private var exported: ExportedFile?
    @State private var addsAccount = false

    private var hub: SettingsHub {
        SettingsHub(admin: session.permission(.admin), search: search) { Messages.text($0) }
    }

    var body: some View {
        let title = Messages.text("settings.hub.title")
        let hub = hub
        PageScaffold(title: title, width: .form) {
            SyncBanner()
            PageHeader(title: title, intro: Messages.text("settings.hub.intro"))
            Field(label: Messages.text("settings.hub.search")) {
                TextField("", text: $search)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .stokyInput()
            }
            if hub.sections.isEmpty {
                Text(Messages.text("settings.hub.searchEmpty", ["query": search.trimmingCharacters(in: .whitespaces)]))
                    .font(.stokyBody)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
            ForEach(hub.sections) { section in
                PageSection(title: Messages.text(section.id.title)) {
                    if section.id == .look {
                        Text(Messages.app("settings.preferencesDescription"))
                            .font(.stokyBody)
                            .foregroundStyle(Color.stokyMutedForeground)
                    }
                    ForEach(section.settings, id: \.self) { row($0) }
                }
                .padding(.top, Spacing.s)
            }
        }
        .onChange(of: search) {
            guard !search.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            AccessibilityNotification.Announcement(Messages.text("settings.hub.searchFound", ["count": hub.found])).post()
        }
        .sheet(isPresented: $addsAccount) { SignInSheet(accounts.signIn()) }
        .sheet(item: $exported) { file in
            ShareSheet(file: file.url) { completed in
                exported = nil
                if completed { session.notices.done(.web("settings.hub.exportDone")) }
            }
            // It holds everybody's names and addresses.
            .onDisappear { try? FileManager.default.removeItem(at: file.url) }
        }
    }

    @ViewBuilder private func row(_ setting: Setting) -> some View {
        switch setting {
        case .household: household
        case .people: link("household.peopleTitle", "household.peopleDescription", to: .people)
        case .locations: link("settings.hub.locationsTitle", "settings.hub.locationsDescription", to: .locations)
        case .stores: link("settings.hub.storesTitle", "settings.hub.storesDescription", to: .stores)
        case .language: language
        case .snackbar: snackbar
        case .theme:
            SettingsCard {
                Field(label: Messages.text("settings.theme")) {
                    RadioGroup(choices: [
                        Choice(ThemeMode.system, Messages.text("settings.themeSystem")),
                        Choice(ThemeMode.light, Messages.text("settings.themeLight")),
                        Choice(ThemeMode.dark, Messages.text("settings.themeDark")),
                    ], selection: $theme)
                }
            }
        case .screen: link("start.settingsLink", "start.settingsLinkDescription", to: .startScreen)
        case .security: link("security.title", "security.hubDescription", to: .security)
        case .unsaved: link("offline.unsavedTitle", "offline.unsavedDescription", to: .unsavedChanges)
        case .export: export
        case .accounts: accountList
        }
    }

    private func link(_ title: String, _ description: String, to route: Route) -> some View {
        ItemRow(title: Messages.text(title), description: Messages.text(description), onOpen: { navigator.push(route) })
    }

    private func heading(_ key: String) -> some View {
        Text(Messages.text(key))
            .font(.stokySectionTitle)
            .foregroundStyle(Color.stokyHeading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHeading(.h3)
    }

    // MARK: Organizar la casa

    private var household: some View {
        let saved = HouseholdNames(session.me?.household)
        let typed = Binding { names ?? saved } set: { names = $0 }
        return VStack(alignment: .leading, spacing: Spacing.m) {
            heading("household.settingsTitle")
            SettingsCard {
                Field(label: Messages.text("household.nameLabel")) {
                    TextField("", text: typed.name).stokyInput()
                }
                Field(label: Messages.text("household.tabNameLabel"), hint: Messages.text("household.tabNameHint")) {
                    TextField("", text: typed.tabName).stokyInput()
                }
                Field(label: Messages.text("household.appNameLabel"), hint: Messages.text("household.appNameHint")) {
                    TextField("", text: typed.appName).stokyInput()
                }
                Button(Messages.text("common.save")) { rename(to: names ?? saved) }
                    .buttonStyle(.stoky())
                    .disabled(isRenaming || !(names ?? saved).canSave)
            }
        }
    }

    private func rename(to new: HouseholdNames) {
        isRenaming = true
        Task {
            if let failure = await session.rename(household: new) {
                session.notices.failed(failure)
            } else {
                // Typed over while it was being saved: that is not saved yet.
                if names == new { names = nil }
                session.notices.done(.web("household.renamed", ["name": .string(new.name)]))
            }
            isRenaming = false
        }
    }

    // MARK: Cómo se ve y cómo avisa

    /// The server cannot be told from here, and iOS has a place for it.
    private var language: some View {
        SettingsCard {
            Text(Messages.text("settings.language")).font(.stokySmallMedium).foregroundStyle(Color.stokyForeground)
            Text(Messages.app("settings.languageHint")).settingsNote()
            Button(Messages.app("permission.openSettings")) {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            .buttonStyle(.stoky(.outline))
        }
    }

    private var snackbar: some View {
        SettingsCard {
            Field(label: Messages.text("settings.snackbarDuration"), hint: Messages.text("settings.snackbarDurationHint")) {
                RadioGroup(choices: [
                    Choice(SnackbarDuration.default, Messages.text("settings.snackbarDefault")),
                    Choice(SnackbarDuration.long, Messages.text("settings.snackbarLong")),
                    Choice(SnackbarDuration.forever, Messages.text("settings.snackbarForever")),
                ], selection: Binding { duration ?? session.me?.snackbarDuration ?? .default } set: { setNotices($0) })
                .disabled(isSavingDuration)
            }
        }
    }

    private func setNotices(_ new: SnackbarDuration) {
        duration = new
        isSavingDuration = true
        Task {
            let failure = await session.setNotices(new)
            if let failure { session.notices.failed(failure) }
            // Saved and not read back: the choice stays on screen.
            if failure != nil || session.me?.snackbarDuration == new { duration = nil }
            isSavingDuration = false
        }
    }

    // MARK: Tus datos

    /// To every role, as on the web; the server gives it to who administers.
    private var export: some View {
        SettingsCard {
            heading("settings.hub.exportTitle")
            Text(Messages.text("settings.hub.exportDescription")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
            Text(Messages.text("settings.hub.exportImagesNote")).settingsNote()
            Text(Messages.text("settings.hub.exportPrivacyNote")).settingsNote()
            Button(Messages.text(isExporting ? "settings.hub.exportWorking" : "settings.hub.exportAction")) { exportAll() }
                .buttonStyle(.stoky())
                .disabled(isExporting)
        }
    }

    private func exportAll() {
        isExporting = true
        Task {
            if await DeviceOwner.isConfirmed(orSay: { session.notices.failed($0) }) {
                do {
                    let payload = try await session.client.call(Procedures.Data.exportHousehold)
                    let url = FileManager.default.temporaryDirectory.appending(path: HouseholdExport.fileName(at: Date()))
                    try await HouseholdExport.file(payload).write(to: url, options: .completeFileProtection)
                    exported = ExportedFile(url: url)
                } catch {
                    session.report(error)
                    session.notices.failed(.web("settings.hub.exportFailed"))
                }
            }
            isExporting = false
        }
    }

    // MARK: Cuentas en este dispositivo

    @ViewBuilder private var accountList: some View {
        ForEach(accounts.sessions) { account in
            if account.id == session.id {
                ItemRow(title: account.name, meta: meta(of: account), status: {
                    Badge(text: Messages.app("settings.accountCurrent"))
                })
            } else {
                ItemRow(title: account.name, meta: meta(of: account), actions: {
                    Button(Messages.app("accounts.open", ["name": account.name, "server": account.serverName])) {
                        accounts.open(account)
                    }
                    .buttonStyle(.stoky(.outline, size: .small))
                })
            }
        }
        Button(Messages.app("accounts.add")) { addsAccount = true }
            .buttonStyle(.stoky(.outline))
    }

    private func meta(of account: AccountSession) -> [RowMeta] {
        [RowMeta(label: Messages.text("auth.email"), value: account.email),
         RowMeta(label: Messages.app("settings.accountServer"), value: account.serverName)]
    }
}

private struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}
