import Accessibility
import StokyAPI
import StokyCore
import SwiftUI
import UIKit

/// `src/app/(dashboard)/receipts/[id]/review/page.tsx`
struct ReviewReceiptScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @Environment(\.scenePhase) private var scenePhase
    @State private var review: ReceiptsReview
    @State private var photo: UIImage?
    @State private var attempt = 0

    init(id: String) { _review = State(initialValue: ReceiptsReview(receiptId: id)) }

    private var title: String { Messages.text("receipts.review") }
    private var receipt: ReceiptWithItems? { review.receipt.value }
    /// Said when it changes: for who is not looking, it is the only answer to a
    /// decision.
    private var progress: String? {
        receipt.flatMap { $0.status.isSettled && $0.status != .applied ? $0.progress(Messages.text) : nil }
    }
    private var following: ReceiptFollowing {
        ReceiptFollowing(isWanted: review.isBeingRead && scenePhase != .background, needsSignIn: session.needsSignIn, attempt: attempt)
    }

    var body: some View {
        PageScaffold(title: title, width: .detail, onRefresh: { await review.receipt.refresh() }) {
            SyncBanner()
            PageHeader(title: title, intro: receipt?.intro(Messages.text))
            if let receipt {
                ReceiptsUpdatedLine(loader: review.receipt)
                ReceiptSteps(status: receipt.status)
                if let photo { ReceiptPhotoPanel(photo) }
                if !receipt.status.isSettled {
                    beingRead(receipt.status)
                } else if receipt.status == .applied {
                    applied
                } else {
                    open(receipt)
                }
            } else if review.receipt.isNotFound {
                EmptyState(title: Messages.text("receipts.notFoundTitle"), message: Messages.text("receipts.notFoundBody"))
            } else {
                PageState(phase: review.receipt.phase) { Task { await review.receipt.refresh() } }
            }
        }
        .task(id: review.receipt.trigger(reads)) { await review.receipt.load(from: reads) }
        .task(id: following) {
            if following.isWanted { await review.followReading(in: session) }
        }
        .task(id: session.permission(.write) == .allowed) {
            guard session.permission(.write) == .allowed, photo == nil else { return }
            photo = await session.receiptPhoto(review.receiptId)
        }
        .onChange(of: progress) { old, new in
            // Not on opening, where it is read in its turn.
            if old != nil, let new { AccessibilityNotification.Announcement(new).post() }
        }
    }

    /// Nothing to change meanwhile: the server refuses it, and the lines would
    /// be about to be replaced.
    private func beingRead(_ status: ReceiptStatus) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ReceiptStatusBadge(status: status)
            Text(Messages.text("receipts.readingNow")).font(.stokyBody).foregroundStyle(Color.stokyForeground)
            if let problem = review.reading.problem { SectionState(phase: problem) { attempt += 1 } }
        }
        .receiptPanel()
    }

    private var applied: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label(Messages.text("receipts.alreadyApplied"), glyph: .package)
                .font(.stokyBodyMedium)
                .foregroundStyle(Tone.ok.ink)
            FlowLayout {
                Button(Messages.text("receipts.viewApplied")) { navigator.push(.appliedReceipt(id: review.receiptId)) }
                    .buttonStyle(.stoky())
                Button(Messages.text("receipts.viewInventory")) { navigator.push(.inventory()) }
                    .buttonStyle(.stoky(.outline))
            }
        }
        .receiptPanel(.ok)
    }

    @ViewBuilder private func open(_ receipt: ReceiptWithItems) -> some View {
        if review.details != nil {
            ReceiptDetailsForm(review: review, storeName: receipt.store?.name ?? "")
        } else {
            Button { review.editDetails() } label: { Label(Messages.text("receipts.details.edit"), glyph: .pencil) }
                .buttonStyle(.stoky(.outline))
        }
        if let warning = receipt.countWarning(Messages.text) {
            Text(warning).font(.stokySmall).foregroundStyle(Tone.warn.ink).receiptPanel(.warn)
        }
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(receipt.progress(Messages.text)).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
            if receipt.canFinish {
                Button(action: finish) {
                    Label(Messages.text(review.isBusy(.finish) ? "receipts.applying" : "receipts.applyToInventory"), glyph: .package)
                }
                .buttonStyle(.stoky(fullWidth: true))
                .disabled(!review.sending.isEmpty)
            }
        }
        ForEach(receipt.items) { item in ReceiptLineCard(review: review, item: item) }
        if let line = review.newLine {
            ReceiptLineForm(draft: $review.newLine.whileOpen(line), submitLabel: Messages.text("receipts.line.add"),
                            isBusy: review.isBusy(.newLine), onCancel: { review.newLine = nil },
                            onSubmit: { Task { await review.addLine(in: session) } })
                .receiptPanel()
        } else {
            Button { review.newLine = ReceiptsLineDraft() } label: { Label(Messages.text("receipts.line.add"), glyph: .plus) }
                .buttonStyle(.stoky(.outline))
                .disabled(review.isBusy(.newLine))
        }
    }

    private func finish() {
        Task {
            if await review.finish(in: session) {
                navigator.replace(.reviewReceipt(id: review.receiptId), with: .appliedReceipt(id: review.receiptId))
            }
        }
    }
}

/// `ReceiptStatusStep`: the six of them where they fit, and on a phone the one
/// it is on, by number and by name.
private struct ReceiptSteps: View {
    let status: ReceiptStatus

    var body: some View {
        if let step = status.step {
            ViewThatFits(in: .horizontal) {
                ladder(step)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(Messages.text("receipts.stepsLabel")))
                    .accessibilityValue(Text(summary(step)))
                HStack(spacing: Spacing.m) {
                    circle(step, isCurrent: true, isDone: true).accessibilityHidden(true)
                    Text(summary(step)).font(.stokySmallMedium).foregroundStyle(Color.stokyForeground)
                }
            }
        } else {
            Text(Messages.text("receipts.stepFailed")).font(.stokySmallMedium).foregroundStyle(Tone.danger.ink)
        }
    }

    private func summary(_ step: Int) -> String {
        Messages.text("receipts.stepSummary", ["current": step, "total": ReceiptStatus.steps.count, "label": Messages.text(status.stepKey)])
    }

    private func ladder(_ current: Int) -> some View {
        HStack(spacing: Spacing.s) {
            ForEach(1...ReceiptStatus.steps.count, id: \.self) { step in
                if step > 1 {
                    (step <= current ? Color.stokyPrimary : Color.stokyBorder).frame(width: 24, height: 2)
                }
                VStack(spacing: Spacing.xs) {
                    circle(step, isCurrent: step == current, isDone: step <= current)
                    Text(Messages.text(ReceiptStatus.steps[step - 1].stepKey))
                        .font(.stokySmall)
                        .foregroundStyle(step <= current ? Color.stokyPrimary : Color.stokyMutedForeground)
                        .lineLimit(1)
                }
            }
        }
    }

    private func circle(_ step: Int, isCurrent: Bool, isDone: Bool) -> some View {
        Text(String(step))
            .font(.stokySmallMedium)
            .foregroundStyle(isCurrent ? Color.stokyPrimaryForeground : isDone ? Color.stokyPrimary : Color.stokyMutedForeground)
            .padding(.horizontal, Spacing.s)
            .frame(minWidth: 32, minHeight: 32)
            // Around the taller side: a large digit is taller than it is wide.
            .background {
                Circle().fill(isCurrent ? Color.stokyPrimary : isDone ? Color.stokyAccent : Color.stokyMuted).scaledToFill()
            }
    }
}

/// The shop, the day and the total it prints (`ReceiptDetailsForm.tsx`). The
/// shop most: without one no price is kept.
private struct ReceiptDetailsForm: View {
    @Bindable var review: ReceiptsReview
    @Environment(AccountSession.self) private var session
    @State private var store: StoreEntry

    init(review: ReceiptsReview, storeName: String) {
        self.review = review
        _store = State(initialValue: StoreEntry(text: storeName))
    }

    var body: some View {
        if let draft = review.details {
            let binding = $review.details.whileOpen(draft)
            VStack(alignment: .leading, spacing: Spacing.m) {
                StoreCombobox(entry: $store, newStoreKey: "receipts.details.storeNew")
                Field(label: Messages.text("receipts.purchaseDate")) { date(binding.date) }
                Field(label: Messages.text("receipts.totalAmount")) {
                    TextField("", text: binding.total).keyboardType(.decimalPad).stokyInput()
                }
                FlowLayout(stretch: true) {
                    Button(Messages.text("common.cancel")) { review.details = nil }
                        .buttonStyle(.stoky(.outline, fullWidth: true))
                    Button(Messages.text("receipts.details.save"), action: save)
                        .buttonStyle(.stoky(fullWidth: true))
                        .disabled(!draft.isValid)
                }
            }
            .disabled(review.isBusy(.details))
            .receiptPanel()
        }
    }

    /// The system's picker has no "none".
    @ViewBuilder private func date(_ date: Binding<Date?>) -> some View {
        if let day = date.wrappedValue {
            HStack(spacing: Spacing.s) {
                DatePicker(Messages.text("receipts.purchaseDate"), selection: date.whileOpen(day), displayedComponents: .date)
                    .labelsHidden()
                    .tint(Color.stokyPrimary)
                    // The day on the paper is kept as its UTC midnight.
                    .environment(\.timeZone, .gmt)
                    .frame(minHeight: Metrics.minimumTarget)
                Button { date.wrappedValue = nil } label: { GlyphImage(.x) }
                    .buttonStyle(.stoky(.ghost, size: .icon))
                    .accessibilityLabel(Text(Messages.app("receipts.dateClear")))
            }
        } else {
            Button(Messages.app("receipts.dateChoose")) { date.wrappedValue = ReceiptsDetailsDraft.today() }
                .buttonStyle(.stoky(.outline))
        }
    }

    private func save() {
        let (storeId, storeName) = (store.storeId, store.newName)
        Task { await review.saveDetails(storeId: storeId, storeName: storeName, in: session) }
    }
}
