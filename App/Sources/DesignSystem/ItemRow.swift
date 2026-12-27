import SwiftUI
import StokyCore

/// A detail of a row: its label above its value.
struct RowMeta {
    let label: String
    let value: String
    /// Set for a stock amount: `state.tone`.
    var tone: Tone?
}

enum RowVariant {
    case card
    /// No surface: a line under it, and its text aligned with the heading.
    case plain
}

/// One thing in a list, everywhere (`src/components/ui/item-row.tsx`): a
/// title that links to it, a status opposite, its details, its actions.
///
/// VoiceOver has one link, the title, so the row is not announced as one long
/// sentence. A tap on the details opens it too; a near miss in the actions
/// strip does not, because that would leave the screen by accident.
struct ItemRow<Status: View, Actions: View>: View {
    private let title: String
    private let density: Density
    private let variant: RowVariant
    private let tone: Tone
    private let description: String?
    private let meta: [RowMeta]
    private let isLast: Bool
    private let onOpen: (() -> Void)?
    private let status: Status
    private let actions: Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameters:
    ///   - tone: tints the row for a state of its own. `neutral` and `ok` do not.
    ///   - isLast: a `plain` row without the line under it.
    ///   - onOpen: absent for a thing with no screen of its own.
    init(
        title: String,
        density: Density = .default,
        variant: RowVariant = .card,
        tone: Tone = .neutral,
        description: String? = nil,
        meta: [RowMeta] = [],
        isLast: Bool = false,
        @ViewBuilder status: () -> Status = { EmptyView() },
        @ViewBuilder actions: () -> Actions = { EmptyView() },
        onOpen: (() -> Void)? = nil
    ) {
        self.title = title
        self.density = density
        self.variant = variant
        self.tone = tone
        self.description = description
        self.meta = meta
        self.isLast = isLast
        self.status = status()
        self.actions = actions()
        self.onOpen = onOpen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            details
                .padding(.top, inset)
                .padding(.horizontal, sideInset)
                .padding(.bottom, hasActions ? Spacing.m : inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { onOpen?() }
            if hasActions {
                FlowLayout { actions }
                    .padding(.horizontal, sideInset)
                    .padding(.bottom, inset)
            }
        }
        .frame(maxWidth: .infinity, minHeight: density == .touch ? Metrics.touchRow : nil, alignment: .leading)
        .background { surface }
        .accessibilityElement(children: .contain)
    }

    private var hasActions: Bool { Actions.self != EmptyView.self }
    private var inset: CGFloat { density == .compact ? Spacing.m : Spacing.l }
    private var sideInset: CGFloat { variant == .plain ? 0 : inset }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The badge drops below when the title needs the line to itself.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Spacing.s) {
                    titleView
                    Spacer(minLength: 0)
                    status
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    titleView
                    status
                }
            }
            if let description {
                Text(description)
                    .font(.stokyBody)
                    .foregroundStyle(Color.stokyMutedForeground)
                    .padding(.top, Spacing.xs)
            }
            if !meta.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.s) {
                    ForEach(meta, id: \.label) { entry in
                        metaView(entry)
                    }
                }
                .font(density.rowDetail)
                .padding(.top, Spacing.m)
            }
        }
    }

    private var columns: [GridItem] {
        let column = GridItem(.flexible(), spacing: Spacing.l, alignment: .topLeading)
        return dynamicTypeSize.isAccessibilitySize ? [column] : [column, column]
    }

    private func metaView(_ entry: RowMeta) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(entry.label).foregroundStyle(Color.stokyMutedForeground)
            Text(entry.value)
                .fontWeight(entry.tone == nil ? .regular : .medium)
                .foregroundStyle(entry.tone?.ink ?? Color.stokyForeground)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var titleView: some View {
        if let onOpen {
            Button(action: onOpen) {
                titleText.underline().foregroundStyle(Color.stokyPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
        } else {
            titleText.foregroundStyle(Color.stokyForeground)
        }
    }

    private var titleText: some View {
        Text(title)
            .font(density.rowTitle)
            .multilineTextAlignment(.leading)
            .frame(minWidth: Metrics.minimumTarget, minHeight: Metrics.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var surface: some View {
        let tinted = tone == .warn || tone == .danger
        switch variant {
        case .card:
            RoundedRectangle(cornerRadius: Metrics.cardRadius)
                .fill(tinted ? tone.fill : Color.stokyCard)
                .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
                }
        case .plain:
            VStack(spacing: 0) {
                tinted ? tone.fill : Color.clear
                if !isLast { Color.stokyBorder.frame(height: 1) }
            }
        }
    }
}
