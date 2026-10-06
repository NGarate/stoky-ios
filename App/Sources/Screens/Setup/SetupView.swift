import SwiftUI
import StokyAPI

/// The first screen: which server. One field, `https://` assumed, a probe of
/// `/api/health` before any password is asked for, and a plain-words
/// explanation when the certificate is the problem (PLAN §2.5).
struct SetupView: View {
    @Environment(AccountStore.self) private var accounts
    @State private var urlText = ""
    @State private var probing = false
    @State private var outcome: ServerProbe.Outcome?
    @State private var probedURL: URL?

    var body: some View {
        Form {
            Section {
                TextField("https://stoky.midominio.es", text: $urlText)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: Metrics.minimumTarget)
                    .onSubmit { Task { await probe() } }
            } header: {
                Text("Tu servidor")
            } footer: {
                Text("La dirección donde abres Stoky en el navegador. Si está en tu red local, también vale http://192.168.x.x:3000.")
            }

            if let outcome {
                Section {
                    outcomeView(outcome)
                }
            }

            Section {
                Button {
                    Task { await probe() }
                } label: {
                    HStack {
                        Text("Comprobar")
                        if probing { Spacer(); ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget)
                }
                .disabled(probing || ServerProbe.normalize(urlText) == nil)
            }
        }
        .navigationTitle("Stoky")
        .navigationDestination(isPresented: canSignIn) {
            if let probedURL, case .stoky(_, let version, let capabilities)? = outcome {
                SignInView(serverURL: probedURL, serverVersion: version,
                           supportsDeviceTokens: capabilities.contains("deviceTokens"))
            }
        }
    }

    private var canSignIn: Binding<Bool> {
        Binding(
            get: { if case .stoky(let status, _, _)? = outcome { return status == "ok" || status == "degraded" } else { return false } },
            set: { if !$0 { outcome = nil } })
    }

    @ViewBuilder private func outcomeView(_ outcome: ServerProbe.Outcome) -> some View {
        switch outcome {
        case .stoky(let status, let version, _):
            Label {
                Text(version.map { "Stoky \($0)" } ?? "Stoky")
                Text(status == "ok" ? "El servidor responde." : "El servidor responde, pero avisa de un problema.")
                    .font(.footnote).foregroundStyle(Color.stokyMutedForeground)
            } icon: {
                Image(systemName: "checkmark.circle").foregroundStyle(Color.stokyOkForeground)
            }
        case .notStoky(let code):
            Label("Ahí hay algo, pero no es Stoky (respuesta \(code)).", systemImage: "questionmark.circle")
        case .untrusted:
            VStack(alignment: .leading, spacing: 4) {
                Label("El certificado del servidor no es de confianza para este iPhone.", systemImage: "lock.slash")
                Text("Si usas una autoridad propia, instala su certificado raíz en el dispositivo. La guía explica cómo.")
                    .font(.footnote).foregroundStyle(Color.stokyMutedForeground)
            }
        case .unreachable(let reason):
            Label(reason, systemImage: "wifi.exclamationmark")
        }
    }

    private func probe() async {
        guard let url = ServerProbe.normalize(urlText) else { return }
        probing = true
        defer { probing = false }
        probedURL = url
        outcome = await ServerProbe(transport: URLSession.shared).probe(url)
    }
}

/// Email and password. With the `deviceTokens` capability the server mints a
/// token for this device (Phase 0); without it, the cookie flow signs in and
/// the screen says the server would be better upgraded.
struct SignInView: View {
    @Environment(AccountStore.self) private var accounts
    let serverURL: URL
    let serverVersion: String?
    let supportsDeviceTokens: Bool

    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField(Messages.text("auth.email"), text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: Metrics.minimumTarget)
                SecureField(Messages.text("auth.password"), text: $password)
                    .textContentType(.password)
                    .frame(minHeight: Metrics.minimumTarget)
            } footer: {
                if !supportsDeviceTokens {
                    Text("Este servidor aún no emite claves de dispositivo: la sesión caduca como en el navegador y la app volverá a entrar por ti cuando haga falta. Actualizar Stoky lo evita.")
                }
            }
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.stokyDangerForeground) }
            }
            Section {
                Button {
                    Task { await signIn() }
                } label: {
                    HStack {
                        Text(working ? Messages.text("auth.loggingIn") : Messages.text("auth.login"))
                        if working { Spacer(); ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget)
                }
                .disabled(working || email.isEmpty || password.isEmpty)
            }
        }
        .navigationTitle(serverURL.host ?? Messages.text("auth.login"))
    }

    private func signIn() async {
        working = true
        defer { working = false }
        error = nil
        let server = ServerConfiguration(baseURL: serverURL)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .always
        let session = URLSession(configuration: configuration)
        do {
            // Phase 0 adds the device-token branch here; until then every
            // server is signed into the way the browser does it.
            let (userId, secret) = try await AccountSession.signInWithCookie(
                server: server, email: email, password: password, session: session)
            let client = TRPCClient(server: server, transport: session)
            let me = try await client.call(Procedures.Auth.me)
            let account = Account(
                id: UUID(), serverURL: serverURL, email: me.email, userId: userId,
                householdId: me.household?.id, role: me.role, authMethod: .sessionCookie,
                displayName: me.name, serverVersion: serverVersion)
            try accounts.add(account, secret: secret)
        } catch AccountSession.SignInError.invalidCredentials {
            error = Messages.text("auth.invalidCredentials")
        } catch AccountSession.SignInError.rateLimited {
            error = Messages.text("auth.tooManyAttempts")
        } catch AccountSession.SignInError.serverUnavailable {
            error = Messages.text("auth.authUnavailable")
        } catch {
            self.error = Messages.text("auth.loginError")
        }
    }
}
