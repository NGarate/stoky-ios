import StokyAPI
import StokyCore
import SwiftUI

/// Tickets (`src/app/(dashboard)/receipts/page.tsx`).
struct ReceiptsScreen: View {
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @State private var receipts = Loader(Procedures.Receipt.list, ReceiptListInput(limit: 50), paging: .receipts)

    private var title: String { Messages.text("receipts.title") }

    var body: some View {
        PageScaffold(title: title, primaryAction: PrimaryAction(title: Messages.text("receipts.uploadAction"), action: upload),
                     onRefresh: { await receipts.refresh() }) {
            SyncBanner()
            PageHeader(title: title)
            if let rows = receipts.value?.items {
                ReceiptsUpdatedLine(loader: receipts)
                if rows.isEmpty {
                    EmptyState(title: Messages.text("receipts.noReceipts"), message: Messages.text("receipts.uploadFirst")) {
                        Button(Messages.text("receipts.upload"), action: upload).buttonStyle(.stoky(.outline))
                    }
                }
                ForEach(rows) { receipt in row(receipt) }
                LoadMoreButton(loader: receipts, page: "receipts")
            } else {
                PageState(phase: receipts.phase) { Task { await receipts.refresh() } }
            }
        }
        .task(id: receipts.trigger(reads)) { await receipts.load(from: reads) }
    }

    private func row(_ receipt: Receipt) -> some View {
        let shown = ReceiptsRow(receipt, Messages.text)
        return ItemRow(title: shown.title, meta: shown.details.map { RowMeta(label: $0.label, value: $0.value) }) {
            ReceiptStatusBadge(status: receipt.status)
        } onOpen: {
            open(receipt)
        }
    }

    private func open(_ receipt: Receipt) {
        switch receipt.status.destination {
        case .review: navigator.push(.reviewReceipt(id: receipt.id))
        case .applied: navigator.push(.appliedReceipt(id: receipt.id))
        case .wait: navigator.push(.uploadReceipt(receiptId: receipt.id))
        }
    }

    private func upload() { navigator.push(.uploadReceipt()) }
}
