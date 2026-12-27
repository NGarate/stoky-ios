import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// A control drawn in place, on the card a row wears (`itemRowVariants`).
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) { content }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
            }
    }
}

/// The web's box in the danger pair: why something was refused, beside what was
/// asked, or the question before a removal.
struct DangerBox<Content: View>: View {
    private let text: String
    private let content: Content

    init(_ text: String, @ViewBuilder content: () -> Content = { EmptyView() }) {
        self.text = text
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(text)
            content
        }
        .font(.stokySmall)
        .foregroundStyle(Tone.danger.ink)
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.danger.fill, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Tone.danger.ink, lineWidth: 1)
        }
        .onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// How old what is on screen is, when it could not be asked for again.
struct Staleness<Input: TRPCInput, Output: Decodable & Sendable>: View {
    let loader: Loader<Input, Output>

    var body: some View {
        if loader.couldNotRefresh, let at = loader.fetchedAt {
            Text(Messages.text("kitchen.updated", ["time": Dates.time(at)])).settingsNote()
        }
    }
}

extension View {
    /// The small grey sentence under or beside a control.
    func settingsNote() -> some View {
        font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
    }
}

extension DeviceOwner {
    /// - Parameter say: hears why not, when the system has not said it itself.
    static func isConfirmed(orSay say: (Phrase) -> Void) async -> Bool {
        switch await confirm() {
        case .confirmed: return true
        case .refused: return false
        case .noPasscode:
            say(.app("permission.noPasscode"))
            return false
        }
    }
}

extension DeviceSession {
    func meta(expiry: Bool) -> [RowMeta] {
        details(expiry: expiry) { Messages.text($0, $1) }.map { RowMeta(label: $0.label, value: $0.value) }
    }

    var title: String { name { Messages.text($0, $1) } }
}

/// `src/components/session/ReauthDialog.tsx`: the password again, before
/// something that a person holding somebody else's phone must not do.
struct ReauthSheet: View {
    let title: String
    let explanation: String
    /// What goes with it.
    var losses: [Phrase] = []
    var onSeeUnsaved: (() -> Void)?
    /// The keyboard's button does the first.
    let actions: [ReauthAction]
    /// Answers why not. When it is done the caller has closed this.
    let submit: (String, ReauthAction) async -> Phrase?

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var refusal: Phrase?
    @State private var refusals = 0
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(explanation).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
            if !losses.isEmpty {
                Banner(losses.map { Messages.text($0) }.joined(separator: " "), urgent: true) {
                    if let onSeeUnsaved {
                        Button(Messages.text("offline.seeUnsaved"), action: onSeeUnsaved)
                            .buttonStyle(.stoky(.outline, size: .small))
                    }
                }
            }
            FormErrorSummary(title: Messages.text("reauth.refusedTitle"),
                             messages: refusal.map { [Messages.text($0)] } ?? [], refusals: refusals)
            Field(label: Messages.text("reauth.password"), hint: Messages.text("reauth.passwordHint")) {
                SecureField("", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .onSubmit { attempt(actions[0]) }
                    .stokyInput()
            }
            FlowLayout {
                ForEach(actions) { action in
                    Button(isWorking ? Messages.text("reauth.working") : Messages.text(action.label)) { attempt(action) }
                        .buttonStyle(.stoky(action.isDestructive ? .destructive : .primary))
                }
                Button(Messages.text("common.cancel")) { dismiss() }
                    .buttonStyle(.stoky(.outline))
            }
            .disabled(isWorking)
        }
        .stokySheet(title: title)
    }

    private func attempt(_ action: ReauthAction) {
        guard !isWorking else { return }
        guard !password.isEmpty else { return refuse(.web("reauth.missing")) }
        refusal = nil
        isWorking = true
        Task {
            if let failure = await submit(password, action) { refuse(failure) }
            isWorking = false
        }
    }

    private func refuse(_ why: Phrase) {
        refusal = why
        refusals += 1
    }
}

/// Ends sessions of this account, or everybody's, after the password. When this
/// device's is among them the whole of what is on screen goes with it.
struct SessionEndingSheet: View {
    let ending: SessionEnding
    /// Nil once the person has closed it.
    @Binding var open: SessionEnding?
    /// How many other sessions the list had.
    var others = 0

    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let device = if case .one(let one) = ending { one.title } else { "" }
        let (pending, unsaved) = (session.queue.state.pending.count, session.queue.state.failed.count)
        ReauthSheet(
            title: Messages.text(ending.title(device: device)),
            explanation: Messages.text(ending.explanation),
            losses: ending.losses(pending: pending, unsaved: unsaved),
            onSeeUnsaved: unsaved > 0 ? {
                open = nil
                navigator.push(.unsavedChanges)
            } : nil,
            actions: ending.actions(pending: pending, unsaved: unsaved)
        ) { password, action in
            let failure = await end(password, action, device)
            // Closed meanwhile: there is no form left to say it in.
            if let failure, open == nil { session.notices.failed(failure) }
            return failure
        }
    }

    private func end(_ password: String, _ action: ReauthAction, _ device: String) async -> Phrase? {
        if ending.includesThisDevice {
            return await accounts.leave(session, by: ending, password: password, sendingFirst: action.sendsFirst)
        }
        let result = await session.end(ending, password: password, device: device, known: others)
        guard result.done else { return result.says }
        open = nil
        session.notices.done(result.says)
        return nil
    }
}
