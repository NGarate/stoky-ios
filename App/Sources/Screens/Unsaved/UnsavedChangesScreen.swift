import StokyCore
import SwiftUI

/// `src/app/(dashboard)/settings/unsaved/page.tsx`: everything that was not
/// saved, with when and why. What only waits is under it, so that nothing a
/// person did is out of sight while the session is over.
struct UnsavedChangesScreen: View {
    @Environment(AccountSession.self) private var session
    @State private var reconciling: FailedOperation?

    private var failed: [FailedOperation] { session.queue.state.failed }
    private var pending: [QueuedOperation] { session.queue.state.pending }

    var body: some View {
        PageScaffold(title: Messages.text("offline.unsavedTitle"), width: .form) {
            SyncBanner()
            PageHeader(
                title: Messages.text("offline.unsavedTitle"),
                intro: failed.isEmpty ? nil : Messages.text("offline.unsavedIntro"))
            // Not merely two empty lists: they may be so for not having been read.
            if session.queue.state.loaded, !session.queue.state.damaged, failed.isEmpty, pending.isEmpty {
                EmptyState(title: Messages.text("offline.unsavedEmpty"), message: Messages.text("offline.unsavedEmptyHint"))
            }
            ForEach(failed) { change in
                ItemRow(title: Messages.text(change.operation.label), meta: [
                    when(change.operation),
                    RowMeta(label: Messages.text("offline.unsavedWhyLabel"), value: Messages.text(change.reason.why)),
                ]) {
                    Badge(text: Messages.text(change.reason.status), tone: change.reason.tone)
                } actions: {
                    FailedChangeActions(change: change) { reconciling = change }
                }
            }
            if !pending.isEmpty {
                PageSection(title: Messages.text("offline.pending", ["count": pending.count])) {
                    ForEach(pending) { change in
                        ItemRow(title: Messages.text(change.label), meta: [when(change)])
                    }
                }
            }
        }
        .sheet(item: $reconciling) { change in ReconcileSheet(change, in: session) }
    }

    private func when(_ change: QueuedOperation) -> RowMeta {
        RowMeta(label: Messages.text("offline.unsavedWhenLabel"), value: Dates.moment(change.createdAt))
    }
}
