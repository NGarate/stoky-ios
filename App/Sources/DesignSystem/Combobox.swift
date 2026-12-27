import StokyCore
import SwiftUI

/// A text field that suggests what the household already uses and accepts
/// anything else (`src/components/ui/combobox.tsx`): a brand, a category, a
/// unit, a shop. It draws its own `Field`. The list opens in the page, not
/// over it, and takes the hint's place while it is open.
struct Combobox: View {
    let label: String
    var hint: String?
    var error: String?
    @Binding var text: String
    /// Most used first.
    let options: [String]
    /// Names the list of suggestions, e.g. `products.suggestions.brands`.
    let listLabel: String

    @FocusState private var focused: Bool
    @State private var isOpen = false
    /// Not until the person types: a list opened on a prefilled "unidad"
    /// would offer "unidad" and nothing else.
    @State private var filtering = false
    @State private var chosen: String?
    @State private var identity = UUID()
    @ScaledMetric(relativeTo: .subheadline) private var optionHeight: CGFloat = 48
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.revealInPage) private var reveal

    var body: some View {
        let shown = isOpen ? Suggestions.matching(options, typed: filtering ? text : "") : []
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Field(label: label, hint: shown.isEmpty ? hint : nil, error: error) {
                HStack(spacing: Spacing.s) {
                    TextField("", text: $text)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .accessibilityLabel(Text(label))
                    GlyphImage(.chevronDown, size: 16)
                        .foregroundStyle(Color.stokyMutedForeground)
                }
                .modifier(BoxChrome(fill: .stokyBackground, focused: focused))
                .opacity(isEnabled ? 1 : 0.5)
                .onTapGesture { focused = true }
            }
            if !shown.isEmpty { list(shown) }
        }
        .id(identity)
        .onChange(of: focused) { focusChanged() }
        .onChange(of: text) {
            guard focused, text != chosen else { return }
            chosen = nil
            filtering = true
            isOpen = true
        }
    }

    private func focusChanged() {
        filtering = false
        isOpen = focused
        guard focused else { return }
        Task {
            // Once the keyboard is up, so the list is not under it.
            try? await Task.sleep(for: .milliseconds(350))
            if isOpen { reveal?(identity) }
        }
    }

    private func list(_ shown: [String]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shown, id: \.self) { option in
                    Button {
                        chosen = option
                        text = option
                        isOpen = false
                    } label: {
                        Text(option)
                            .font(.stokySmall)
                            .foregroundStyle(Color.stokyForeground)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, Spacing.m)
                            .padding(.vertical, Spacing.s)
                            .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(Suggestions.fold(option) == Suggestions.fold(text) ? .isSelected : [])
                }
            }
        }
        // Scrolling the list must not drop the keyboard, which would close it.
        .scrollDismissesKeyboard(.never)
        // A scroll view inside a scroll view has no height of its own.
        .frame(height: min(CGFloat(shown.count) * max(optionHeight, Metrics.minimumTarget), 256))
        .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(listLabel))
    }
}

/// How something inside a page asks to be scrolled to the top of what is
/// visible, by its `id`. Set by `PageScaffold` and `stokySheet`.
nonisolated private struct RevealInPageKey: EnvironmentKey {
    static let defaultValue: (@MainActor (UUID) -> Void)? = nil
}

nonisolated extension EnvironmentValues {
    var revealInPage: (@MainActor (UUID) -> Void)? {
        get { self[RevealInPageKey.self] }
        set { self[RevealInPageKey.self] = newValue }
    }
}
