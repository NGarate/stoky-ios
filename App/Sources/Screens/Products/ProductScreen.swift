import StokyAPI
import StokyCore
import SwiftUI

/// One product, in one long column
/// (`src/app/(dashboard)/products/[id]/page.tsx`).
struct ProductScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @State private var product: Loader<ByID, Product>
    /// The details being corrected. Kept here: the column is lazy, and what is
    /// typed must outlive being scrolled away.
    @State private var editor: ProductEditor?

    init(id: String) {
        _product = State(initialValue: Loader(Procedures.Product.getById, ByID(id: id)))
    }

    private var title: String { product.value?.name ?? Messages.text("products.detail.loadingTitle") }
    private var canWrite: Bool { session.permission(.write) == .allowed }

    var body: some View {
        PageScaffold(title: title, width: .detail, onRefresh: { await product.refresh() }) {
            SyncBanner()
            PageHeader(title: title)
            if let value = product.value {
                ProductsUpdatedLine(loader: product)
                content(value, ProductDetail(value, pending: session.queue.state.pending))
            } else if product.isNotFound {
                EmptyState(title: Messages.text("products.detail.notFoundTitle"),
                           message: Messages.text("products.detail.errorNotFound"))
            } else {
                PageState(phase: product.phase) { Task { await product.refresh() } }
            }
        }
        .task(id: product.trigger(reads)) { await product.load(from: reads) }
    }

    @ViewBuilder private func content(_ product: Product, _ detail: ProductDetail) -> some View {
        if let image = product.imageUrl.flatMap({ URL(string: $0) }) { picture(image) }
        stock(product, detail)
        ProductRating(product: product)
        shelves(product, detail)
        batches(detail)
        prices(product)
        details(product)
        actions(product)
        if session.permission(.admin) == .allowed {
            ProductDeletion(product: product, hasStockHistory: detail.hasStockHistory)
        }
    }

    /// Decoration: the name it illustrates is right above it.
    private func picture(_ url: URL) -> some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Color.clear
        }
        .frame(width: 160, height: 160)
        .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }

    private func stock(_ product: Product, _ detail: ProductDetail) -> some View {
        PageSection(title: Messages.text("products.detail.stockTitle")) {
            if canWrite {
                let one: [String: String] = [
                    "unit": Quantity.unit(product.defaultUnit, count: 1, Messages.text), "name": product.name,
                ]
                QuantityStepper(
                    value: Quantity.number(detail.total),
                    unit: Quantity.unit(product.defaultUnit, count: detail.total, Messages.text),
                    addLabel: Messages.text("products.detail.stepperAdd", one),
                    removeLabel: Messages.text("products.detail.stepperRemove", one),
                    removeDisabled: detail.total <= 0,
                    onAdd: { session.step(product, by: .add) },
                    onRemove: { session.step(product, by: .remove) })
            } else {
                Text(Quantity.text(detail.total, product.defaultUnit, Messages.text))
                    .font(.stokyPageTitle)
                    .foregroundStyle(Color.stokyHeading)
            }
            if let warning = warning(product, detail) {
                Text(warning).font(.stokyBodyMedium).foregroundStyle(Color.stokyDangerForeground)
            }
        }
    }

    private func warning(_ product: Product, _ detail: ProductDetail) -> String? {
        switch detail.state {
        case .ok: nil
        case .empty: Messages.text("products.detail.stockEmpty")
        case .low: Messages.text("products.detail.stockLow", [
            "minimum": product.minStock ?? 0,
            "unit": Quantity.unit(product.defaultUnit, count: product.minStock ?? 0, Messages.text),
        ])
        }
    }

    private func shelves(_ product: Product, _ detail: ProductDetail) -> some View {
        PageSection(title: Messages.text("products.detail.locationsTitle")) {
            if detail.shelves.isEmpty {
                note("products.detail.locationsEmpty")
            } else {
                VStack(spacing: 0) {
                    ForEach(detail.shelves) { shelf in
                        ItemRow(title: shelf.name ?? Messages.text("products.detail.locationNone"),
                                density: .compact, variant: .plain, isLast: shelf.id == detail.shelves.last?.id) {
                            Text(Quantity.text(shelf.quantity, product.defaultUnit, Messages.text))
                                .font(.stokyBodyMedium)
                                .foregroundStyle(Color.stokyForeground)
                                .frame(minHeight: Metrics.minimumTarget)
                        }
                    }
                }
                note("products.detail.locationsNote", small: true)
            }
        }
    }

    private func batches(_ detail: ProductDetail) -> some View {
        PageSection(title: Messages.text("products.detail.expiryTitle")) {
            if detail.batches.isEmpty {
                note("products.detail.expiryEmpty")
            } else {
                VStack(spacing: 0) {
                    ForEach(detail.batches) { batch in
                        // Every one of them has a date: that is what puts it here.
                        let expiry = batch.expirationDate ?? .distantFuture
                        ItemRow(title: Dates.day(expiry, .long, isCalendarDay: true), density: .compact, variant: .plain,
                                description: Messages.text("products.detail.expiryBatch", [
                                    "amount": Quantity.text(batch.remaining ?? 0, batch.unit, Messages.text),
                                    "location": batch.location?.name ?? Messages.text("products.detail.locationNone"),
                                ]),
                                isLast: batch.id == detail.batches.last?.id) {
                            ExpiryStatusBadge(days: Expiry.daysUntil(expiry))
                        }
                    }
                }
                note("products.detail.expiryNote", small: true)
            }
        }
    }

    private func prices(_ product: Product) -> some View {
        PageSection(title: Messages.text("products.detail.pricesTitle")) {
            let records = product.priceRecords ?? []
            if records.isEmpty { note("products.detail.pricesEmpty") }
            ForEach(records) { record in
                ItemRow(title: record.store.name, meta: [
                    RowMeta(label: Messages.text("products.detail.priceAmountHeader"),
                            value: Money.text(record.price, record.currency)),
                    RowMeta(label: Messages.text("products.detail.priceDateHeader"), value: Dates.day(record.recordedAt, .long)),
                    RowMeta(label: Messages.text("products.detail.priceQuantityHeader"),
                            value: Quantity.text(record.quantity, record.unit, Messages.text)),
                ])
            }
            link("products.detail.pricesHistoryLink", .priceHistory(productId: product.id))
        }
    }

    private func details(_ product: Product) -> some View {
        PageSection(title: Messages.text("products.detail.detailsTitle")) {
            if let editor {
                ProductDetailsForm(editor: editor) { self.editor = nil }
            } else {
                let notSet = Messages.text("products.detail.notSet")
                fact("products.detail.brandLabel", product.brand ?? notSet)
                fact("products.detail.categoryLabel", product.category ?? notSet)
                fact("products.detail.barcodeLabel", product.barcode ?? notSet)
                fact("products.detail.unitLabel", Quantity.unit(product.defaultUnit, count: 1, Messages.text))
                fact("products.detail.minStockLabel", product.minStock.map {
                    Quantity.text($0, product.defaultUnit, Messages.text)
                } ?? Messages.text("products.detail.minStockNone"))
                fact("products.detail.addedLabel", Dates.day(product.createdAt, .long))
            }
        } aside: {
            if canWrite, editor == nil {
                Button(Messages.text("products.detail.editFields")) { editor = ProductEditor(product, in: session) }
                    .buttonStyle(.stoky(.outline, size: .small))
            }
        }
    }

    private func actions(_ product: Product) -> some View {
        PageSection(title: Messages.text("products.detail.actionsTitle")) {
            note("products.detail.actionsHint", ["name": product.name], small: true)
            VStack(alignment: .leading, spacing: 0) {
                link("products.detail.addStock", .moveStock(.add))
                link("products.detail.consumeStock", .moveStock(.consume))
                link("products.detail.adjustStock", .adjustStock(productId: product.id))
                link("products.detail.stockHistoryLink", .stockHistory(productId: product.id))
            }
        }
    }

    private func link(_ key: String, _ route: Route) -> some View {
        Button(Messages.text(key)) { navigator.push(route) }
            .buttonStyle(.stoky(.link))
    }

    private func note(_ key: String, _ values: Messages.Arguments = [:], small: Bool = false) -> some View {
        Text(Messages.text(key, values))
            .font(small ? .stokySmall : .stokyBody)
            .foregroundStyle(Color.stokyMutedForeground)
    }

    private func fact(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Messages.text(key)).font(.stokySmallMedium).foregroundStyle(Color.stokyMutedForeground)
            Text(value).font(.stokyBody).foregroundStyle(Color.stokyForeground)
        }
        .accessibilityElement(children: .combine)
    }
}

/// `src/components/products/ProductRating.tsx`. The word leads and the colour
/// follows; without data it says so instead of scoring.
private struct ProductRating: View {
    let product: Product
    @State private var showsWhy = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(Messages.text("products.rating.title"))
                .font(.stokySectionTitle)
                .foregroundStyle(Color.stokyHeading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading(.h2)
            switch Rating.compute(from: product.openFoodFactsData) {
            case .noData:
                sentence("products.rating.noData")
                source("products.rating.noDataContribute")
            case .notApplicable:
                sentence("products.rating.notApplicable")
            case .rated(let score, let word, let breakdown):
                badge(word, score)
                Disclosure(summary: Messages.text("products.rating.showWhy"), isExpanded: $showsWhy, variant: .inline) {
                    why(breakdown)
                }
            }
            source("products.rating.attribution")
        }
        .productsPanel()
    }

    private func badge(_ word: Rating.Word, _ score: Int) -> some View {
        let ink = word.tone == .neutral ? Color.stokyForeground : word.tone.ink
        let name = Text(Messages.text(word.key)).font(.stokyPageTitle)
        let points = Text(Messages.text("products.rating.scoreOutOf", ["score": score])).font(.stokySmall)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) { name; points }
            VStack(alignment: .leading, spacing: 0) { name; points }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .background(word.tone.fill, in: RoundedRectangle(cornerRadius: Metrics.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.controlRadius)
                .strokeBorder(word.tone == .neutral ? Color.stokyBorder : ink, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func why(_ breakdown: Rating.Breakdown) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(line(Messages.text("products.rating.nutritional", ["grade": breakdown.grade.uppercased()]),
                      breakdown.nutritionalPoints, of: 60))
            Text(line(Messages.text("products.rating.additives"), breakdown.additivePoints, of: 30))
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if breakdown.additives.isEmpty {
                    // Full marks are only for a product that states it has none.
                    Text(Messages.text(breakdown.additivePoints == 30 ? "products.rating.additivesNone" : "products.rating.additivesUnknown"))
                }
                ForEach(breakdown.additives, id: \.tag) { additive in
                    Text("\(additive.tag.uppercased()) · \(Messages.text(additive.risk.key))")
                }
            }
            .foregroundStyle(Color.stokyMutedForeground)
            Text(line(Messages.text(breakdown.isOrganic ? "products.rating.organicYes" : "products.rating.organicNo"),
                      breakdown.organicPoints, of: 10))
        }
        .font(.stokySmall)
        .foregroundStyle(Color.stokyForeground)
    }

    private func line(_ part: String, _ points: Int, of most: Int) -> String {
        "\(part) — \(Messages.text("products.rating.points", ["points": points, "max": most]))"
    }

    private func sentence(_ key: String) -> some View {
        Text(Messages.text(key)).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
    }

    private func source(_ key: String) -> some View {
        Button(Messages.text(key)) { openURL(Rating.source(barcode: product.barcode)) }
            .buttonStyle(.stoky(.link))
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
    }
}

/// `src/components/products/ProductDetailsForm.tsx`, in the place of what it
/// corrects.
private struct ProductDetailsForm: View {
    @Bindable var editor: ProductEditor
    let onDone: () -> Void

    @Environment(ReadCache.self) private var reads
    @Environment(\.revealInPage) private var reveal
    @State private var suggestions = Loader(Procedures.Product.suggestions)
    @State private var identity = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            FormErrorSummary(title: Messages.text("products.edit.errorTitle"),
                             messages: editor.messages.map { Messages.text($0) }, refusals: editor.refusals)
            Field(label: Messages.text("products.edit.nameLabel"), error: error(.name)) {
                TextField("", text: $editor.form.name).stokyInput()
            }
            Combobox(label: Messages.text("products.edit.brandLabel"), text: $editor.form.brand,
                     options: suggestions.value?.brands ?? [], listLabel: Messages.text("products.suggestions.brands"))
            Combobox(label: Messages.text("products.edit.categoryLabel"), text: $editor.form.category,
                     options: suggestions.value?.categories ?? [], listLabel: Messages.text("products.suggestions.categories"))
            ProductsBarcodeField(editor: editor, page: "products.edit")
            Combobox(label: Messages.text("products.edit.unitLabel"), error: error(.unit), text: $editor.form.unit,
                     options: suggestions.value?.units ?? [], listLabel: Messages.text("products.suggestions.units"))
            Field(label: Messages.text("products.edit.minStockLabel"), error: error(.minStock)) {
                TextField("", text: $editor.form.minStock).keyboardType(.decimalPad).stokyInput()
            }
            FlowLayout {
                Button(Messages.text("products.edit.submit")) {
                    Task { if await editor.save() { onDone() } }
                }
                .buttonStyle(.stoky())
                .disabled(editor.isBusy)
                Button(Messages.text("products.detail.discardChanges"), action: onDone)
                    .buttonStyle(.stoky(.outline))
                    .disabled(editor.isBusy)
            }
        }
        .id(identity)
        // The top of the page is not where its errors are.
        .onChange(of: editor.refusals) { reveal?(identity) }
        .task(id: suggestions.trigger(reads)) { await suggestions.load(from: reads) }
    }

    private func error(_ field: ProductForm.Field) -> String? {
        editor.problems[field].map { Messages.text($0) }
    }
}

/// For good, so it is asked twice, in the page: the second time by name.
private struct ProductDeletion: View {
    let product: Product
    let hasStockHistory: Bool

    @Environment(AccountSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false
    @State private var isDeleting = false
    @State private var refusal: Phrase?
    @AccessibilityFocusState private var asksFocused: Bool

    var body: some View {
        PageSection(title: Messages.text("products.detail.deleteTitle")) {
            if hasStockHistory {
                hint("products.detail.deleteBlockedHistory")
            } else if isConfirming {
                confirmation
            } else {
                hint("products.detail.deleteHint")
                Button(Messages.text("products.detail.deleteButton")) { isConfirming = true }
                    .buttonStyle(.stoky(.destructiveGhost))
            }
            ProductsStatusLine(text: refusal.map { Messages.text($0) })
        }
        .productsPanel(.stokyMuted)
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(Messages.text("products.detail.deleteConfirmTitle", ["name": product.name])).font(.stokyBodyMedium)
                Text(Messages.text("products.detail.deleteConfirmBody")).font(.stokySmall)
            }
            .foregroundStyle(Color.stokyDangerForeground)
            .accessibilityElement(children: .combine)
            .accessibilityFocused($asksFocused)
            FlowLayout {
                Button(Messages.text("products.detail.deleteConfirm"), action: delete)
                    .buttonStyle(.stoky(.destructive))
                Button(Messages.text("products.detail.deleteCancel")) {
                    isConfirming = false
                    refusal = nil
                }
                .buttonStyle(.stoky(.outline))
            }
            .disabled(isDeleting)
        }
        .productsPanel(.stokyDanger, border: .stokyDangerForeground)
        .task {
            // As in `FormErrorSummary`: VoiceOver has to hear of it first.
            try? await Task.sleep(for: .milliseconds(200))
            asksFocused = true
        }
    }

    private func hint(_ key: String) -> some View {
        Text(Messages.text(key)).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
    }

    private func delete() {
        isDeleting = true
        refusal = nil
        Task {
            refusal = await session.delete(product)
            isDeleting = false
            if refusal == nil { dismiss() }
        }
    }
}
