import StokyAPI
import StokyCore
import SwiftUI

/// What a receipt changed (`src/app/(dashboard)/receipts/[id]/applied/page.tsx`).
struct AppliedReceiptScreen: View {
    let id: String
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var summary: Loader<ReceiptIDInput, AppliedSummary>

    init(id: String) {
        self.id = id
        _summary = State(initialValue: Loader(Procedures.Receipt.getAppliedSummary, ReceiptIDInput(receiptId: id)))
    }

    private var isApplied: Bool? { summary.value.map { $0.receipt.status == .applied } }

    private var title: String {
        switch isApplied {
        case nil: Messages.text("receipts.applied.loadingTitle")
        case true?: Messages.text("receipts.applied.title")
        // Never "applied" over one that is not.
        case false?: Messages.text("receipts.applied.pendingTitle")
        }
    }

    var body: some View {
        PageScaffold(title: title, width: .detail, onRefresh: { await summary.refresh() }) {
            SyncBanner()
            PageHeader(title: title, intro: isApplied == true ? Messages.text("receipts.applied.intro") : nil)
            if let value = summary.value {
                ReceiptsUpdatedLine(loader: summary)
                if isApplied == true { applied(value) } else { pending(value.receipt.status) }
            } else if summary.isNotFound {
                EmptyState(title: Messages.text("receipts.notFoundTitle"), message: Messages.text("receipts.notFoundBody"))
            } else {
                PageState(phase: summary.phase) { Task { await summary.refresh() } }
            }
        }
        .task(id: summary.trigger(reads)) { await summary.load(from: reads) }
    }

    @ViewBuilder private func pending(_ status: ReceiptStatus) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("receipts.applied.pendingStatus", ["status": Messages.text(status.labelKey)]))
            Text(Messages.text(status == .failed ? "receipts.applied.pendingFailed" : "receipts.applied.pendingIntro"))
        }
        .font(.stokyBody)
        .foregroundStyle(Tone.warn.ink)
        .receiptPanel(.warn)
        VStack(alignment: .leading, spacing: Spacing.s) {
            if status != .failed { link("receipts.applied.pendingReviewLink", .reviewReceipt(id: id)) }
            link("receipts.applied.nextUpload", .uploadReceipt())
        }
    }

    @ViewBuilder private func applied(_ value: AppliedSummary) -> some View {
        PageSection(title: Messages.text("receipts.applied.summaryTitle")) {
            // Three numbers side by side leave a phone no room for what they mean.
            let layout = sizeClass == .regular
                ? AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.m))
                : AnyLayout(VStackLayout(spacing: Spacing.m))
            layout {
                figure(value.itemsAdded, "receipts.applied.summaryItemsAdded")
                figure(value.pricesRecorded, "receipts.applied.summaryPricesRecorded")
                figure(value.linesNotApplied, "receipts.applied.summaryLinesNotApplied",
                       hint: value.linesNotApplied > 0 ? "receipts.applied.summaryLinesNotAppliedHint" : nil)
            }
        }
        PageSection(title: Messages.text("receipts.applied.detailsTitle")) {
            detail("receipts.applied.storeLabel", value.receipt.store?.name ?? Messages.text("receipts.applied.storeUnknown"))
            detail("receipts.applied.dateLabel", value.dateText(Messages.text))
            detail("receipts.applied.totalLabel", value.totalText(Messages.text))
        }
        PageSection(title: Messages.text("receipts.applied.itemsTitle")) {
            if value.items.isEmpty { note("receipts.applied.itemsEmpty") }
            LazyVStack(spacing: Spacing.m) {
                ForEach(value.items) { item in
                    ItemRow(title: item.appliedName(Messages.text), description: item.appliedPrice(Messages.text), status: {
                        if let amount = item.appliedAmount(Messages.text) {
                            Text(amount).font(.stokySectionTitle).foregroundStyle(Color.stokyHeading)
                        }
                    })
                }
            }
            note("receipts.applied.noteLocation")
            // A zero among the prices has a cause worth naming.
            if value.receipt.storeId == nil { note("receipts.applied.noteNoStore") }
        }
        PageSection(title: Messages.text("receipts.applied.nextTitle")) {
            link("receipts.applied.nextInventory", .inventory())
            link("receipts.applied.nextPrices", .prices)
            link("receipts.applied.nextReview", .reviewReceipt(id: id))
            link("receipts.applied.nextUpload", .uploadReceipt())
        }
    }

    private func figure(_ value: Int, _ label: String, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(String(value)).font(.stokyPageTitle).foregroundStyle(Color.stokyHeading)
            Text(Messages.text(label)).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            if let hint { Text(Messages.text(hint)).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground) }
        }
        .receiptPanel()
        // The label first: a bare number says nothing.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Messages.text(label)))
        .accessibilityValue(Text([String(value), hint.map { Messages.text($0) }].compactMap(\.self).joined(separator: ". ")))
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(Messages.text(label)).font(.stokySmallMedium).foregroundStyle(Color.stokyMutedForeground)
            Text(value).font(.stokyBody).foregroundStyle(Color.stokyForeground)
        }
        .accessibilityElement(children: .combine)
    }

    private func note(_ key: String) -> some View {
        Text(Messages.text(key)).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
    }

    private func link(_ key: String, _ route: Route) -> some View {
        Button(Messages.text(key)) { navigator.push(route) }.buttonStyle(.stoky(.link))
    }
}
