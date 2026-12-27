import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

/// Existencias (`src/app/(dashboard)/inventory/page.tsx`): what goes off, then
/// every product with what is left of it.
struct InventoryScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator

    @State private var question: InventoryQuestion
    @State private var stock: Loader<StockOverviewInput, StockOverview>
    @State private var expired = Loader(Procedures.Inventory.getExpiredItems, ExpiredInput())
    @State private var expiring = Loader(Procedures.Inventory.getExpiringItems, ExpiringInput(days: InventoryExpiry.days))
    /// What is typed, until it is submitted: `question` holds what was asked.
    @State private var typed = ""

    init(restockOnly: Bool) {
        let question = InventoryQuestion(restockOnly: restockOnly)
        _question = State(initialValue: question)
        _stock = State(initialValue: Loader(Procedures.Inventory.getStockOverview, question.input))
    }

    private var title: String { Messages.text("inventory.title") }

    var body: some View {
        PageScaffold(title: title, primaryAction: addAction, onRefresh: { await refresh() }) {
            SyncBanner()
            PageHeader(title: title) {
                SectionViews(current: .inventory(restockOnly: question.restockOnly))
            } actions: {
                Button(Messages.text("inventory.consumeStock")) { navigator.push(.moveStock(.consume)) }
                    .buttonStyle(.stoky(.outline, fullWidth: true))
            }
            // Until the first answer there is one thing to say, not three.
            if stock.value == nil, question == InventoryQuestion(restockOnly: question.restockOnly) {
                PageState(phase: stock.phase) { Task { await refresh() } }
            } else {
                if question.restockOnly { restockNotice } else { expiry }
                controls
                InventoryResults(stock: stock, question: $question, onClearSearch: clearSearch)
            }
        }
        .onChange(of: question) { stock.input = question.input }
        .task(id: stock.trigger(reads)) { await stock.load(from: reads) }
        .task(id: expired.trigger(reads)) { if !question.restockOnly { await expired.load(from: reads) } }
        .task(id: expiring.trigger(reads)) { if !question.restockOnly { await expiring.load(from: reads) } }
    }

    private var addAction: PrimaryAction? {
        guard session.mayWrite(Procedures.Inventory.addStock) else { return nil }
        return PrimaryAction(title: Messages.text("inventory.addStockAction")) { navigator.push(.moveStock(.add)) }
    }

    private func refresh() async {
        async let rows: Void = stock.refresh()
        if !question.restockOnly {
            async let gone: Void = expired.refresh()
            async let going: Void = expiring.refresh()
            _ = await (gone, going)
        }
        await rows
    }

    private func clearSearch() {
        typed = ""
        question.search(for: "")
    }

    // MARK: Above the list

    private var restockNotice: some View {
        Banner(Messages.text("inventory.filterRestockActive"), urgent: true) {
            Button(Messages.text("inventory.filterClear")) {
                navigator.replace(.inventory(restockOnly: true), with: .inventory())
            }
            .buttonStyle(.stoky(.link))
        }
    }

    @ViewBuilder private var expiry: some View {
        if let gone = expired.value, let going = expiring.value {
            let shown = InventoryExpiry(expired: gone, expiring: going, pending: session.queue.state.pending)
            if shown.expired.count + shown.expiring.count == 0 {
                Text(Messages.text("inventory.expiring.allClear"))
                    .font(.stokyBody)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
            batches(shown.expired, titled: Messages.text("inventory.expiring.expiredHeading", ["count": shown.expired.count]))
            batches(shown.expiring, titled: Messages.text(
                "inventory.expiring.expiringHeading", ["days": InventoryExpiry.days, "count": shown.expiring.count]))
        } else if expiring.value == nil {
            SectionState(phase: expiring.phase) { Task { await expiring.refresh() } }
        } else {
            SectionState(phase: expired.phase) { Task { await expired.refresh() } }
        }
    }

    @ViewBuilder private func batches(_ group: InventoryExpiry.Group, titled heading: String) -> some View {
        if group.count > 0 {
            PageSection(title: heading) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(group.shown) { batch in
                        ItemRow(title: batch.product.name, density: .compact, variant: .plain, meta: [
                            RowMeta(label: Messages.text("inventory.expiring.quantityLabel"),
                                    value: Quantity.text(batch.quantity, batch.unit, Messages.text)),
                            RowMeta(label: Messages.text("inventory.expiring.locationLabel"),
                                    value: batch.location?.name ?? Messages.text("inventory.expiring.noLocation")),
                        ], isLast: batch.id == group.shown.last?.id) {
                            ExpiryStatusBadge(days: InventoryExpiry.days(of: batch))
                        } onOpen: {
                            navigator.push(.product(id: batch.productId))
                        }
                    }
                    if group.more > 0 {
                        Text(Messages.text("inventory.expiring.more", ["count": group.more]))
                            .font(.stokySmall)
                            .foregroundStyle(Color.stokyMutedForeground)
                            .padding(.top, Spacing.s)
                    }
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Field(label: Messages.text("inventory.searchLabel")) {
                TextField("", text: $typed, prompt: .placeholder(Messages.text("inventory.searchPlaceholder")))
                    .submitLabel(.search)
                    .onSubmit { search() }
                    .stokyInput()
            }
            FlowLayout {
                Button(Messages.text("common.search")) { search() }
                    .buttonStyle(.stoky(.outline))
                if !question.search.isEmpty {
                    Button(Messages.text("inventory.searchClear")) { clearSearch() }
                        .buttonStyle(.stoky(.ghost))
                }
            }
            Field(label: Messages.text("inventory.sortLabel")) {
                MenuPicker(choices: InventoryOrder.allCases.map { Choice($0, Messages.text($0.labelKey)) },
                           selection: $question.order)
            }
        }
    }

    private func search() {
        question.search(for: typed)
        typed = question.search
    }
}

/// How many products there are and one page of them. A view of its own because
/// only inside the scaffold can it ask to be scrolled to.
private struct InventoryResults: View {
    let stock: Loader<StockOverviewInput, StockOverview>
    @Binding var question: InventoryQuestion
    let onClearSearch: () -> Void

    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.revealInPage) private var reveal
    @State private var identity = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if let answer = stock.value {
                let page = InventoryPage(answer, to: question, pending: session.queue.state.pending)
                Text(count(answer.total)).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
                if stock.couldNotRefresh, let at = stock.fetchedAt {
                    Text(Messages.text("kitchen.updated", ["time": Dates.time(at)]))
                        .font(.stokySmall)
                        .foregroundStyle(Color.stokyMutedForeground)
                }
                if let empty = page.empty { nothing(empty) }
                LazyVStack(spacing: Spacing.m) {
                    ForEach(page.rows) { row($0) }
                }
                Pagination(page: answer.page, pageCount: answer.pageCount) { go(to: $0) }
            } else {
                PageState(phase: stock.phase) { Task { await stock.refresh() } }
            }
        }
        .id(identity)
        // A search is answered where VoiceOver is not reading.
        .onChange(of: stock.value?.total) {
            if let total = stock.value?.total { AccessibilityNotification.Announcement(count(total)).post() }
        }
    }

    private func count(_ total: Int) -> String { Messages.text("inventory.resultCount", ["count": total]) }

    private func go(to page: Int) {
        question.page = page
        reveal?(identity)
    }

    private func row(_ product: StockOverviewRow) -> some View {
        ItemRow(title: product.name, tone: product.state.tone, meta: [
            RowMeta(label: Messages.text("inventory.totalStockHeader"),
                    value: Quantity.text(product.totalStock, product.defaultUnit, Messages.text), tone: product.state.tone),
            RowMeta(label: Messages.text("inventory.categoryHeader"),
                    value: product.category.flatMap { $0.isEmpty ? nil : $0 } ?? Messages.text("inventory.noCategory")),
        ]) {
            StockStatusBadge(state: product.state, onTintedRow: true)
        } onOpen: {
            navigator.push(.product(id: product.id))
        }
    }

    @ViewBuilder private func nothing(_ empty: InventoryPage.Empty) -> some View {
        switch empty {
        case .noProducts:
            EmptyState(title: Messages.text("products.noProducts"), message: Messages.text("products.addFirst")) {
                Button(Messages.text("products.list.new")) { navigator.push(.newProduct()) }
                    .buttonStyle(.stoky())
                Button(Messages.text("products.list.scan")) { navigator.push(.scan) }
                    .buttonStyle(.stoky(.outline))
            }
        case .noMatch(let search):
            EmptyState(title: Messages.text("inventory.searchEmpty", ["search": search])) {
                Button(Messages.text("inventory.searchClear"), action: onClearSearch)
                    .buttonStyle(.stoky(.outline))
            }
        case .nothingToRestock:
            // The banner above already leads back to the whole list.
            EmptyState(title: Messages.text("inventory.filterRestockEmpty"))
        case .pastEnd(let pages):
            EmptyState(title: Messages.text("inventory.pagePastEnd", ["pages": pages])) {
                Button(Messages.text("inventory.goToLastPage")) { go(to: pages) }
                    .buttonStyle(.stoky(.outline))
            }
        }
    }
}
