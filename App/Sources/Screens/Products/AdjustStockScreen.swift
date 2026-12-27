import StokyAPI
import StokyCore
import SwiftUI

/// "What is really there" (`src/app/(dashboard)/products/[id]/adjust/page.tsx`).
struct AdjustStockScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(\.dismiss) private var dismiss
    @State private var product: Loader<ByID, Product>
    @State private var adjustment = StockAdjustment()

    init(productId: String) {
        _product = State(initialValue: Loader(Procedures.Product.getById, ByID(id: productId)))
    }

    private var title: String {
        product.value.map { Messages.text("products.adjust.titleOf", ["name": $0.name]) } ?? Messages.text("products.adjust.title")
    }

    var body: some View {
        PageScaffold(title: title, width: .form, refusals: adjustment.refusals) {
            SyncBanner()
            PageHeader(title: title, intro: product.value == nil ? nil : Messages.text("products.adjust.intro"))
            if let value = product.value {
                ProductsUpdatedLine(loader: product)
                form(value)
            } else if product.isNotFound {
                EmptyState(title: Messages.text("products.detail.notFoundTitle"),
                           message: Messages.text("products.adjust.errorNotFound"))
            } else {
                PageState(phase: product.phase) { Task { await product.refresh() } }
            }
        }
        .task(id: product.trigger(reads)) { await product.load(from: reads) }
    }

    @ViewBuilder private func form(_ product: Product) -> some View {
        let stock = product.totalStock ?? 0
        Text(Messages.text("products.adjust.currentLabel", [
            "stock": stock, "unit": Quantity.unit(product.defaultUnit, count: stock, Messages.text),
        ]))
        .font(.stokyBody)
        .foregroundStyle(Color.stokyForeground)
        .productsPanel(.stokyMuted)
        FormErrorSummary(title: Messages.text("products.adjust.errorTitle"),
                         messages: adjustment.messages.map { Messages.text($0) }, refusals: adjustment.refusals)
        Field(
            label: Messages.text("products.adjust.actualLabel"),
            hint: Messages.text("products.adjust.actualHint", ["unit": Quantity.unit(product.defaultUnit, count: 2, Messages.text)]),
            error: error(.actual)
        ) {
            TextField("", text: $adjustment.actual).keyboardType(.decimalPad).stokyInput()
        }
        Field(label: Messages.text("products.adjust.reasonLabel"), hint: Messages.text("products.adjust.reasonHint"),
              error: error(.reason)) {
            TextField("", text: $adjustment.reason, axis: .vertical).lineLimit(3...).stokyInput(multiline: true)
        }
        FlowLayout {
            Button(Messages.text(adjustment.isSaving ? "products.adjust.submitting" : "products.adjust.submit")) {
                Task { if await adjustment.save(product, in: session) { dismiss() } }
            }
            .buttonStyle(.stoky())
            Button(Messages.text("common.cancel")) { dismiss() }
                .buttonStyle(.stoky(.outline))
        }
        .disabled(adjustment.isSaving)
    }

    private func error(_ field: StockAdjustment.Field) -> String? {
        adjustment.problems[field].map { Messages.text($0) }
    }
}
