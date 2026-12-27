import StokyAPI
import StokyCore
import SwiftUI

/// Seguridad y acceso (`src/app/(dashboard)/settings/security/page.tsx`): where
/// this account is signed in, and its password. Two-step verification and
/// passkeys are changed on the web. Whether this server takes a two-step code
/// from the app it says only when asked to sign in, so the words are for both.
struct SecurityScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(\.openURL) private var openURL
    @State private var devices = Loader(Procedures.Auth.listSessions)
    @State private var account = Loader(Procedures.Auth.me)
    @State private var ending: SessionEnding?

    private var me: Me? { account.value ?? session.me }
    private var others: Int { devices.value?.count { $0.current != true } ?? 0 }

    var body: some View {
        let title = Messages.text("security.title")
        PageScaffold(title: title, width: .form, onRefresh: { await refresh() }) {
            SyncBanner()
            PageHeader(title: title, intro: Messages.text("security.intro"))
            PageSection(title: Messages.text("security.devicesTitle")) { deviceList }
            PageSection(title: Messages.text("password.title")) {
                ChangePasswordForm(hasTwoFactor: me?.twoFactorEnabled == true)
            }
            .padding(.top, Spacing.l)
            PageSection(title: Messages.text("auth.twoFactorTitle")) { twoFactor }
                .padding(.top, Spacing.l)
            PageSection(title: Messages.text("security.passkeysTitle")) {
                Text(Messages.text("security.passkeysExplain")).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
                onTheWeb(Messages.app("settings.passkeysOnWeb"))
            }
            .padding(.top, Spacing.l)
        }
        .task(id: devices.trigger(reads)) { await devices.load(from: reads) }
        .task(id: account.trigger(reads)) { await account.load(from: reads) }
        .sheet(item: $ending) { SessionEndingSheet(ending: $0, open: $ending, others: others) }
    }

    private func refresh() async {
        async let devices: Void = devices.refresh()
        async let account: Void = account.refresh()
        _ = await (devices, account)
    }

    // MARK: Tus dispositivos

    @ViewBuilder private var deviceList: some View {
        if let open = devices.value {
            Staleness(loader: devices)
            ForEach(open) { one in
                if one.current == true {
                    ItemRow(title: one.title, meta: one.meta(expiry: true)) {
                        Badge(text: Messages.text("security.thisDevice"))
                    } actions: {
                        endButton(one)
                    }
                } else {
                    ItemRow(title: one.title, meta: one.meta(expiry: true), actions: { endButton(one) })
                }
            }
            FlowLayout {
                if others > 0 {
                    Button(Messages.text("security.endOthers")) { ending = .others }
                        .buttonStyle(.stoky(.outline))
                }
                Button(Messages.text("security.endAll")) { ending = .all }
                    .buttonStyle(.stoky(.destructive))
            }
            Text(Messages.text("security.devicesCap")).settingsNote()
        } else {
            SectionState(phase: devices.phase) { Task { await devices.refresh() } }
        }
    }

    private func endButton(_ one: DeviceSession) -> some View {
        Button(Messages.text("security.endOne")) { ending = .one(one) }
            .buttonStyle(.stoky(.ghost))
            .accessibilityLabel(Text(Messages.text("security.endOneNamed", ["device": one.title])))
    }

    // MARK: What the web sets up

    @ViewBuilder private var twoFactor: some View {
        if let isOn = me?.twoFactorEnabled {
            FlowLayout {
                Text(Messages.text("twoFactorSettings.status")).font(.stokyBody).foregroundStyle(Color.stokyForeground)
                Badge(text: Messages.text(isOn ? "twoFactorSettings.statusOn" : "twoFactorSettings.statusOff"),
                      tone: isOn ? .ok : .neutral)
            }
            .accessibilityElement(children: .combine)
            Text(Messages.text(isOn ? "twoFactorSettings.explainOn" : "twoFactorSettings.explainOff"))
                .font(.stokyBody)
                .foregroundStyle(Color.stokyMutedForeground)
            onTheWeb(Messages.app(isOn ? "settings.twoFactorIsOn" : "settings.twoFactorOnWeb"))
        } else {
            SectionState(phase: account.phase) { Task { await account.refresh() } }
        }
    }

    @ViewBuilder private func onTheWeb(_ sentence: String) -> some View {
        Text(sentence).font(.stokyBody).foregroundStyle(Color.stokyForeground)
        Button(Messages.app("settings.openSecurityWeb")) {
            openURL(session.client.server.baseURL.appending(path: "settings/security"))
        }
        .buttonStyle(.stoky(.outline))
    }
}

/// `src/components/session/ChangePasswordForm.tsx`. There this device stays
/// signed in; a session like this one ends with the rest, and the sign-in form
/// follows.
private struct ChangePasswordForm: View {
    let hasTwoFactor: Bool

    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @Environment(\.revealInPage) private var reveal
    @State private var top = UUID()
    @State private var form = PasswordChange()
    @State private var problems: [Phrase] = []
    @State private var refusals = 0
    @State private var isWorking = false
    @State private var isChanged = false
    @State private var signsIn = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(Messages.text("password.intro")).settingsNote().id(top)
            FormErrorSummary(title: Messages.text("password.refusedTitle"),
                             messages: problems.map { Messages.text($0) }, refusals: refusals)
            if isChanged {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(Messages.text("password.changedTitle")).font(.stokySmallMedium).foregroundStyle(Color.stokyForeground)
                    Text(Messages.text("password.changedDetail")).settingsNote()
                }
                .accessibilityElement(children: .combine)
            }
            Field(label: Messages.text("password.current"), hint: Messages.text("password.currentHint")) {
                SecureField("", text: $form.current).textContentType(.password).stokyInput()
            }
            Field(label: Messages.text("password.new"),
                  hint: Messages.text("password.newPasswordHint", ["min": PasswordRule.shortest])) {
                SecureField("", text: $form.new).textContentType(.newPassword).stokyInput()
            }
            Field(label: Messages.text("password.confirm"), hint: Messages.text("password.confirmHint")) {
                SecureField("", text: $form.again).textContentType(.newPassword).stokyInput()
            }
            Text(Messages.app("settings.passwordEndsSessions")).settingsNote()
            if hasTwoFactor { Banner(Messages.app("settings.twoFactorIsOn"), urgent: true) }
            Button(Messages.text(isWorking ? "password.working" : "password.submit"), action: submit)
                .buttonStyle(.stoky())
                .disabled(isWorking)
                .accessibilityHint(Text(Messages.app("settings.passwordEndsSessions")))
        }
        .sheet(isPresented: $signsIn) { SignInSheet(accounts.signIn(again: session)) }
    }

    private func submit() {
        isChanged = false
        problems = form.problems
        guard problems.isEmpty else { return refuse() }
        isWorking = true
        Task {
            if let failure = await session.changePassword(form) {
                problems = [failure]
                refuse()
            } else {
                form = PasswordChange()
                isChanged = true
                signsIn = true
            }
            isWorking = false
        }
    }

    private func refuse() {
        refusals += 1
        reveal?(top)
    }
}
