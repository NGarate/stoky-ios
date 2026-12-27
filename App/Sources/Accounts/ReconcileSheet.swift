import Accessibility
import StokyCore
import SwiftUI

/// `src/components/offline/ReconcileDialog.tsx`: how much is there now.
struct ReconcileSheet: View {
    private let change: FailedOperation
    @State private var question: Reconciliation
    @Environment(AccountSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    init(_ change: FailedOperation, in session: AccountSession) {
        self.change = change
        question = Reconciliation(change, in: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(Messages.text(question.refused))
                .font(.stokySmall)
                .foregroundStyle(Color.stokyMutedForeground)
            if session.permission(.write) == .refused {
                Text(Messages.text("offline.reconcileKitchen"))
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyForeground)
                Button(Messages.text("common.close")) { dismiss() }
                    .buttonStyle(.stoky(.outline))
            } else if let product = question.product {
                form(unit: Quantity.unit(product.defaultUnit, count: 2) { Messages.text($0, $1) })
            } else {
                SectionState(phase: question.failure == .notLoaded ? .failed : .loading) {
                    Task { await question.load() }
                }
            }
        }
        .stokySheet(title: Messages.text("offline.reconcileTitle"))
        .task { await question.load() }
        .onChange(of: question.isDone) { dismiss() }
        .onChange(of: question.failure) {
            if question.failure == .notSaved {
                AccessibilityNotification.Announcement(Messages.text("offline.reconcileFailed")).post()
            }
        }
    }

    @ViewBuilder private func form(unit: String) -> some View {
        Field(
            label: Messages.text("offline.reconcileQuestion", ["unit": unit]),
            hint: Messages.text("offline.reconcileHint"),
            error: question.failure == .notSaved ? Messages.text("offline.reconcileFailed") : nil
        ) {
            TextField("", text: $question.counted)
                .keyboardType(.decimalPad)
                .stokyInput()
        }
        FlowLayout {
            Button(Messages.text(question.isSaving ? "offline.reconcileSaving" : "offline.reconcileSubmit")) {
                Task { await question.save(reason: Messages.text("offline.reconcileReason")) }
            }
            .buttonStyle(.stoky())
            .disabled(!question.canSave)
            Button(Messages.text("offline.reconcileDiscard")) {
                session.discard(change, named: Messages.text(change.operation.label))
                dismiss()
            }
            .buttonStyle(.stoky(.destructive))
            .disabled(question.isSaving)
        }
    }
}
