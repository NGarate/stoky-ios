import StokyCore
import SwiftUI

nonisolated extension Messages {
    static func text(_ phrase: Phrase) -> String {
        let arguments = phrase.arguments { text($0, $1) }
        return phrase.isAppOnly ? app(phrase.key, arguments) : text(phrase.key, arguments)
    }
}

/// What this device has not sent, in words and with what can be done about it
/// (`src/components/offline/SyncStatus.tsx`). First in the content of every
/// signed-in screen, above its `PageHeader`; draws nothing when all is saved.
/// `MainTabs` says it aloud, once for all the screens that draw it.
struct SyncBanner: View {
    private enum Sheet: Identifiable {
        case signIn
        case reconcile(FailedOperation)

        var id: String {
            switch self {
            case .signIn: "signIn"
            case .reconcile(let change): change.id.uuidString
            }
        }
    }

    @Environment(Accounts.self) private var accounts
    @Environment(AccountSession.self) private var session
    /// Nil before the tabs exist, where there is nowhere to go.
    @Environment(Navigator.self) private var navigator: Navigator?
    @State private var sheet: Sheet?

    var body: some View {
        // Kept under an open sheet: going away would close it.
        if session.syncPhrase != nil || sheet != nil {
            VStack(spacing: 0) {
                if let phrase = session.syncPhrase { banner(phrase) }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .signIn:
                    SignInSheet(accounts.signIn(again: session))
                        .task { await accounts.reachedSignIn(session) }
                case .reconcile(let change): ReconcileSheet(change, in: session)
                }
            }
        }
    }

    private func banner(_ phrase: Phrase) -> some View {
        Banner(Messages.text(phrase), urgent: session.sync.state.isUrgent) {
            if session.sync.state.isUrgent {
                ForEach(changes) { change in
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text(Messages.text(change.operation.label))
                        FlowLayout {
                            FailedChangeActions(change: change, isBrief: true) { sheet = .reconcile(change) }
                        }
                    }
                }
                FlowLayout {
                    if hasMoreToSee, let navigator {
                        Button(Messages.text("offline.seeUnsaved")) { navigator.push(.unsavedChanges) }
                    }
                    if session.sync.state == .needsSignIn {
                        Button(Messages.text("offline.signInAgain")) { sheet = .signIn }
                    } else {
                        Button(Messages.text("offline.sendNow")) { session.sendNow() }
                    }
                }
                .buttonStyle(.stoky(.outline, size: .small))
            }
        }
    }

    /// A count is corrected by asking the server, which first wants a session.
    private var changes: [FailedOperation] {
        session.queue.state.failed.filter { session.sync.state != .needsSignIn || $0.reason != .needsReconciliation }
    }

    private var hasMoreToSee: Bool {
        !session.queue.state.failed.isEmpty || (session.sync.state == .needsSignIn && session.sync.count > 0)
    }
}

/// What can be done with a change that was not saved: the buttons, for the
/// banner and for the screen that lists them.
struct FailedChangeActions: View {
    let change: FailedOperation
    /// The banner offers what settles it, and the screen everything.
    var isBrief = false
    let onReconcile: () -> Void

    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator: Navigator?

    var body: some View {
        switch change.reason {
        case .needsReconciliation:
            Button(Messages.text("offline.review"), action: onReconcile)
                .buttonStyle(.stoky(size: .small))
        case .needsReview:
            if let navigator {
                Button(Messages.text("offline.nameIt")) {
                    navigator.push(.newProduct(barcode: change.operation.input["barcode"]?.stringValue, pendingScan: change.id))
                }
                .buttonStyle(.stoky(size: .small))
            }
            if !isBrief { retry(Messages.text("offline.retry"), .outline) }
        case .mayBeSaved:
            retry(Messages.app("sync.sendAgain"), .primary)
        case .wrongHousehold, .refused, .exhausted:
            retry(Messages.text("offline.retry"), .primary)
        }
        if !isBrief || change.reason != .needsReconciliation {
            Button(Messages.text("offline.discard")) { session.discard(change, named: label) }
                .buttonStyle(.stoky(.destructive, size: .small))
                .accessibilityLabel(Text(Messages.text("offline.discardNamed", ["label": label])))
        }
    }

    private var label: String { Messages.text(change.operation.label) }

    private func retry(_ title: String, _ variant: StokyButtonStyle.Variant) -> some View {
        Button(title) { session.retry(change) }
            .buttonStyle(.stoky(variant, size: .small))
    }
}
