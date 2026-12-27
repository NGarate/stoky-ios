import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// The whole page while nobody is signed in.
struct SignInScreen: View {
    @State private var flow: SignInFlow

    init(_ flow: SignInFlow) { self.flow = flow }

    var body: some View {
        PageScaffold(title: Messages.text("auth.login"), width: .form, refusals: flow.refusals) {
            PageHeader(title: Messages.text("auth.login"), intro: Messages.text("auth.loginSubtitle"))
            SignInForm(flow: flow)
        }
    }
}

/// The same form over what is open: again after a session has ended, or for
/// one more account.
struct SignInSheet: View {
    @State private var flow: SignInFlow
    @Environment(\.dismiss) private var dismiss

    init(_ flow: SignInFlow) { self.flow = flow }

    var body: some View {
        SignInForm(flow: flow)
            .stokySheet(title: Messages.text("auth.login"))
            .onChange(of: flow.isSignedIn) { dismiss() }
    }
}

/// `src/components/session/LoginForm.tsx`, after the one question a browser's
/// address bar answers there: which server.
private struct SignInForm: View {
    @Bindable var flow: SignInFlow
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            FormErrorSummary(
                title: Messages.app(flow.server == nil ? "setup.errorTitle" : "signIn.errorTitle"),
                messages: flow.refusal?.messages ?? [],
                refusals: flow.refusals)
            if let kind = flow.codeKind {
                code(kind)
            } else if let server = flow.server {
                password(server.baseURL.serverName)
            } else {
                address
            }
        }
        .onChange(of: flow.server) {
            if flow.server != nil { AccessibilityNotification.Announcement(Messages.app("setup.ok")).post() }
        }
        .onChange(of: flow.codeKind) {
            if let kind = flow.codeKind { AccessibilityNotification.Announcement(kind.title).post() }
        }
    }

    @ViewBuilder private var address: some View {
        Field(label: Messages.app("setup.address"), hint: Messages.app("setup.addressHint"), error: error(.address)) {
            TextField("", text: $flow.address, prompt: .placeholder(Messages.app("setup.addressPlaceholder")))
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(checkAddress)
                .stokyInput()
        }
        Button(Messages.app(flow.isWorking ? "setup.checking" : "setup.check"), action: checkAddress)
            .buttonStyle(.stoky(fullWidth: true))
            .disabled(flow.isWorking)
        if case .unreachable(_, isLocal: true) = flow.refusal {
            Button(Messages.app("permission.openSettings")) {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            .buttonStyle(.stoky(.outline, fullWidth: true))
        }
    }

    @ViewBuilder private func password(_ serverName: String) -> some View {
        if flow.isDegraded {
            Banner(Messages.app("setup.degraded"), urgent: true)
        }
        VStack(alignment: .leading, spacing: 0) {
            Text(serverName).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground)
            Button(Messages.app("signIn.changeServer")) { flow.changeServer() }
                .buttonStyle(.stoky(.link))
                .disabled(flow.isWorking)
        }
        Field(label: Messages.text("auth.email"), hint: Messages.text("auth.emailHint"), error: error(.email)) {
            TextField("", text: $flow.email)
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .stokyInput()
        }
        Field(label: Messages.text("auth.password"), hint: Messages.text("auth.passwordHintLogin"), error: error(.password)) {
            SecureField("", text: $flow.password)
                .textContentType(.password)
                .submitLabel(.go)
                .onSubmit(signIn)
                .stokyInput()
        }
        Button(Messages.text(flow.isWorking ? "auth.loggingIn" : "auth.login"), action: signIn)
            .buttonStyle(.stoky(fullWidth: true))
            .disabled(flow.isWorking)
    }

    /// The authenticator's code, or one button away a backup one.
    @ViewBuilder private func code(_ kind: BearerSignIn.CodeKind) -> some View {
        PageSection(title: kind.title) {
            if kind == .totp {
                Field(label: Messages.text("auth.totpLabel"), hint: Messages.text("auth.totpHint"), error: error(.code)) {
                    TextField("", text: $flow.code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .stokyInput()
                }
            } else {
                Field(label: Messages.text("auth.backupCodeLabel"), hint: Messages.text("auth.backupCodeHint"),
                      error: error(.backupCode)) {
                    TextField("", text: $flow.code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(verifyCode)
                        .stokyInput()
                }
            }
            Button(Messages.text(kind == .totp ? "auth.useBackupCode" : "auth.useTotp")) {
                flow.useCode(kind == .totp ? .backup : .totp)
            }
            .buttonStyle(.stoky(.link))
        }
        .disabled(flow.isWorking)
        Button(Messages.text(flow.isWorking ? "auth.twoFactorVerifying" : "auth.twoFactorVerify"), action: verifyCode)
            .buttonStyle(.stoky(fullWidth: true))
            .disabled(flow.isWorking)
        Button(Messages.text("auth.twoFactorBack")) { flow.backToPassword() }
            .buttonStyle(.stoky(.outline, fullWidth: true))
            .disabled(flow.isWorking)
    }

    private func error(_ field: SignInFlow.Field) -> String? {
        flow.isMissing(field) ? field.missingMessage : nil
    }

    private func checkAddress() {
        Task { await flow.checkAddress() }
    }

    private func signIn() {
        Task { await flow.signIn() }
    }

    private func verifyCode() {
        Task { await flow.verifyCode() }
    }
}

private extension BearerSignIn.CodeKind {
    var title: String { Messages.text(self == .totp ? "auth.twoFactorTitle" : "auth.backupCodeTitle") }
}

private extension SignInFlow.Field {
    var missingMessage: String {
        switch self {
        case .address: Messages.app("setup.addressInvalid")
        case .email: Messages.app("signIn.emailRequired")
        case .password: Messages.app("signIn.passwordRequired")
        case .code: Messages.text("twoFactorSettings.codeMissing")
        case .backupCode: Messages.app("signIn.backupCodeRequired")
        }
    }
}

private extension SignInFlow.Refusal {
    /// The web's sentence wherever it has one
    /// (`src/lib/auth/error-messages.ts`).
    var messages: [String] {
        switch self {
        case .missing(let fields):
            [SignInFlow.Field.address, .email, .password, .code, .backupCode].filter(fields.contains).map(\.missingMessage)
        case .notStoky(let status):
            [Messages.app("setup.notStoky", ["status": status])]
        case .untrusted:
            [Messages.app("setup.untrusted"), Messages.app("setup.untrustedHint")]
        case .unreachable(let reason, let isLocal):
            [Messages.app("setup.unreachable", ["reason": reason])] + (isLocal ? [Messages.app("setup.localNetworkHint")] : [])
        case .wrongCredentials:
            [Messages.text("auth.invalidCredentials")]
        case .twoStepRequired:
            [Messages.app("signIn.webOnly")]
        case .wrongCode(let kind):
            [Messages.text(kind == .totp ? "auth.twoFactorInvalidCode" : "auth.backupCodeInvalid")]
        case .codeExpired:
            [Messages.text("auth.twoFactorExpired")]
        case .codeLocked:
            [Messages.text("auth.twoFactorLocked")]
        case .codesSpent:
            [Messages.text("auth.twoFactorCodesSpent")]
        case .codeUnreadable:
            [Messages.text("auth.twoFactorUnreadable")]
        case .rateLimited(let account, let minutes):
            [Messages.text(account ? "auth.accountTooManyAttempts" : "auth.tooManyAttempts")]
                + (minutes.map { [Messages.app("signIn.wait", ["minutes": $0])] } ?? [])
        case .unavailable:
            [Messages.text("auth.authUnavailable")]
        case .failed:
            [Messages.text("auth.loginError")]
        }
    }
}
