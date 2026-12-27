import StokyAPI
import StokyCore
import SwiftUI

/// Compra (`src/app/(dashboard)/shopping/page.tsx`): what there is to buy, for
/// somebody standing in a shop with one hand free.
struct ShoppingScreen: View {
    @Environment(AccountSession.self) private var session
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @State private var rows = Loader(Procedures.Shopping.getBuyList)
    @State private var lists = Loader(Procedures.Shopping.list, ShoppingListQuery())
    @State private var isTrolleyOpen = false

    private var title: String { Messages.text("shopping.shopTitle") }

    var body: some View {
        PageScaffold(title: title, width: .form, primaryAction: add, onRefresh: { await rows.refresh() }) {
            SyncBanner()
            PageHeader(title: title) { SectionViews(current: .shopping) }
            if let value = rows.value {
                content(ShoppingBuy(value, pending: session.queue.state.pending))
            } else {
                PageState(phase: rows.phase) { Task { await rows.refresh() } }
            }
        }
        .task(id: rows.trigger(reads)) { await rows.load(from: reads) }
        .task(id: lists.trigger(reads)) { await lists.load(from: reads) }
    }

    private var add: PrimaryAction {
        PrimaryAction(title: Messages.text("shopping.addToList")) {
            if let id = ShoppingBuy.onlyList(of: lists.value) {
                navigator.push(.shoppingList(id: id))
            } else {
                navigator.push(.shoppingLists)
            }
        }
    }

    @ViewBuilder private func content(_ shown: ShoppingBuy) -> some View {
        ShoppingAge(loader: rows)
        Button {
            navigator.push(.scan)
        } label: {
            HStack(spacing: Spacing.m) {
                GlyphImage(.scanLine)
                Text(Messages.text("shopping.scan"))
            }
        }
        .buttonStyle(ScanButtonStyle())

        PageSection(title: Messages.text("shopping.toBuy")) {
            if shown.toBuy.isEmpty {
                nothingToBuy
            } else {
                list(shown.toBuy)
            }
        } aside: {
            Text(Messages.text("shopping.itemsCount", ["count": shown.toBuy.count]))
                .font(.stokyBody)
                .foregroundStyle(Color.stokyMutedForeground)
        }
        .padding(.top, Spacing.l)

        VStack(alignment: .leading, spacing: Spacing.xs) {
            trolleyToggle(count: shown.trolley.count)
            if isTrolleyOpen { list(shown.trolley) }
        }
        .padding(.top, Spacing.l)

        manageLists
    }

    private func list(_ items: [Projected<BuyListRow>]) -> some View {
        let last = items.last?.id
        let mayTick = session.mayWrite(Procedures.Shopping.updateItem)
        return LazyVStack(spacing: 0) {
            ForEach(items) { item in
                TickRow(
                    name: item.row.name,
                    detail: ShoppingBuy.detail(item, Messages.text),
                    isTicked: item.row.isChecked,
                    stock: item.row.stock,
                    minStock: item.row.minStock,
                    isWaiting: item.addition != nil,
                    isLast: item.id == last,
                    onToggle: mayTick ? { session.toggle(item) } : nil)
            }
        }
    }

    private var nothingToBuy: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("shopping.nothingToBuy"))
                .font(.stokyBody)
                .foregroundStyle(Color.stokyForeground)
            Text(Messages.text("shopping.nothingToBuyHint"))
                .font(.stokySmall)
                .foregroundStyle(Color.stokyMutedForeground)
            manageLists
        }
    }

    private var manageLists: some View {
        Button(Messages.text("shopping.manageLists")) { navigator.push(.shoppingLists) }
            .buttonStyle(.stoky(.link))
    }

    /// In the type of "Para comprar" above it; the arrow and the count in
    /// words are what say that it opens.
    private func trolleyToggle(count: Int) -> some View {
        let title = Messages.text("shopping.inTrolley")
        let marked = Messages.text("shopping.trolleyCount", ["count": count])
        return Button {
            isTrolleyOpen.toggle()
        } label: {
            HStack(spacing: Spacing.s) {
                Text(title).font(.stokySectionTitle).foregroundStyle(Color.stokyHeading)
                Spacer(minLength: 0)
                Text(marked).font(.stokyBody)
                GlyphImage(.chevronDown).rotationEffect(.degrees(isTrolleyOpen ? 180 : 0))
            }
            .foregroundStyle(Color.stokyMutedForeground)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The system's own control, for its "expanded" and "collapsed".
        .accessibilityRepresentation {
            DisclosureGroup("\(title), \(marked)", isExpanded: $isTrolleyOpen) { EmptyView() }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// "Escanear": an outline button at the size this one screen gives it.
private struct ScanButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.touchCardRadius)
        configuration.label
            .font(.stokySectionTitle)
            .foregroundStyle(Color.stokyForeground)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.l)
            .frame(maxWidth: .infinity, minHeight: Metrics.touchRow)
            .background(configuration.isPressed ? Color.stokyAccent : Color.stokyBackground, in: shape)
            .overlay { shape.strokeBorder(Color.stokyInput, lineWidth: 1) }
            .contentShape(Rectangle())
    }
}
