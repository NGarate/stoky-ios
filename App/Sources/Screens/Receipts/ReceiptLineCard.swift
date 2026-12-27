import StokyAPI
import StokyCore
import SwiftUI

/// One line to decide on (`src/components/receipt/ReviewCard.tsx`).
struct ReceiptLineCard: View {
    @Bindable var review: ReceiptsReview
    let item: ReceiptItem
    @Environment(AccountSession.self) private var session
    @State private var isScanning = false

    private var card: ReceiptsCard { review[card: item.id] }
    private var isConfirmed: Bool { item.matchStatus.isReviewed && item.matchStatus != .skipped }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Spacing.s) {
                    heading
                    Spacer(minLength: 0)
                    badge
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    heading
                    badge
                }
            }
            step.disabled(review.isBusy(.line(item.id)))
        }
        // Only a confirmed line is tinted: only that is a state.
        .receiptPanel(isConfirmed ? .ok : .neutral)
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $isScanning) {
            ScanProductSheet(onFound: { review[card: item.id].found($0.id, named: $0.name) })
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(item.lineName).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground)
            if let price = item.priceText() {
                Text(price).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var badge: some View {
        switch item.matchStatus {
        case .pending: EmptyView()
        case .autoMatched: Badge(text: Messages.text("receipts.itemAutoMatched"))
        case .userConfirmed, .userCreated: Badge(text: Messages.text("receipts.itemConfirmed"), tone: .ok, variant: .outline)
        case .skipped: Badge(text: Messages.text("receipts.itemSkipped"))
        }
    }

    @ViewBuilder private var step: some View {
        switch card.step {
        case .correcting: correcting
        // Decided meanwhile, here or on another device.
        case .deciding where item.matchStatus.isReviewed, .creating where item.matchStatus.isReviewed: correctButton
        case .creating:
            CreateProductInline(defaultName: item.parsedName ?? "", isBusy: review.isBusy(.line(item.id)),
                                onCreate: { decide(.create(customName: $0)) }, onCancel: { review[card: item.id].stop() })
        case .deciding: deciding
        }
    }

    @ViewBuilder private var correcting: some View {
        ReceiptLineForm(draft: $review[card: item.id].draft, submitLabel: Messages.text("receipts.line.save"),
                        isBusy: review.isBusy(.line(item.id)), onCancel: { review[card: item.id].stop() },
                        onSubmit: { Task { await review.correct(item, in: session) } })
        Button { Task { await review.remove(item, in: session) } } label: { Label(Messages.text("receipts.line.remove"), glyph: .trash) }
            .buttonStyle(.stoky(.destructive))
            .accessibilityLabel(Text(Messages.text("receipts.line.removeOf", ["name": item.lineName])))
    }

    @ViewBuilder private var deciding: some View {
        let choices = card.choices(for: item)
        let selected = card.selected(for: item)
        if !choices.isEmpty { suggestions(choices, selected) }
        FlowLayout {
            Button { isScanning = true } label: { Label(Messages.text("products.scanPick.open"), glyph: .scanLine) }
                .buttonStyle(.stoky(.outline, size: .small))
                .accessibilityLabel(Text(Messages.text("products.scanPick.scanLineOf", ["name": item.lineName])))
            Button { review[card: item.id].create() } label: { Label(Messages.text("receipts.createProduct"), glyph: .plus) }
                .buttonStyle(.stoky(.outline, size: .small))
            if let selected {
                Button { decide(.match(productId: selected)) } label: { Label(Messages.text("receipts.confirmItem"), glyph: .check) }
                    .buttonStyle(.stoky(size: .small))
            }
            Button(Messages.text("receipts.skipLine")) { decide(.skip) }
                .buttonStyle(.stoky(.outline, size: .small))
                .accessibilityLabel(Text(Messages.text("receipts.skipLineOf", ["name": item.lineName])))
            correctButton
        }
    }

    /// `MatchSelector.tsx`. The likeliest first; how likely is not said.
    private func suggestions(_ choices: [ReceiptsCard.Choice], _ selected: String?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("receipts.matchesFound")).font(.stokySmallMedium).foregroundStyle(Color.stokyMutedForeground)
            if let name = item.recognised {
                Text("\(Messages.text("receipts.bestAutoMatch")) \(name)").font(.stokySmall).foregroundStyle(Color.stokyForeground)
            }
            ForEach(choices) { choice in
                let isSelected = choice.id == selected
                Button { review[card: item.id].choose(choice.id) } label: {
                    HStack(spacing: Spacing.s) {
                        if isSelected { GlyphImage(.check, size: 16) }
                        Text(choice.name).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.stoky(isSelected ? .secondary : .outline, fullWidth: true))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var correctButton: some View {
        Button { review[card: item.id].correct(item) } label: { Label(Messages.text("receipts.line.correct"), glyph: .pencil) }
            .buttonStyle(.stoky(.outline, size: .small))
            .accessibilityLabel(Text(Messages.text("receipts.line.correctOf", ["name": item.lineName])))
    }

    private func decide(_ action: ReceiptItemMatch.Action) {
        Task { await review.decide(item, action, in: session) }
    }
}

/// A line as it reads on the paper (`ReceiptLineForm.tsx`): one corrected, or
/// one that was missed.
struct ReceiptLineForm: View {
    @Binding var draft: ReceiptsLineDraft
    let submitLabel: String
    let isBusy: Bool
    let onCancel: () -> Void
    let onSubmit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Field(label: Messages.text("receipts.line.nameLabel")) {
                TextField("", text: $draft.name).stokyInput()
            }
            FieldRow {
                Field(label: Messages.text("receipts.line.priceLabel")) {
                    TextField("", text: $draft.price).keyboardType(.decimalPad).stokyInput()
                }
                Field(label: Messages.text("receipts.line.quantityLabel")) {
                    TextField("", text: $draft.quantity).keyboardType(.decimalPad).stokyInput()
                }
            }
            Text(Messages.text("receipts.line.priceHint")).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            FlowLayout(stretch: true) {
                Button(Messages.text("common.cancel"), action: onCancel)
                    .buttonStyle(.stoky(.outline, fullWidth: true))
                Button(submitLabel, action: onSubmit)
                    .buttonStyle(.stoky(fullWidth: true))
                    .disabled(!draft.isValid)
            }
        }
        .disabled(isBusy)
    }
}
