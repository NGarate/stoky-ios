import StokyAPI
import StokyCore
import SwiftUI

/// Where something is kept (`src/components/inventory/LocationPicker.tsx`): the
/// household's locations as the tree they are, and "none". The list opens in the
/// page, as `Combobox`'s does: a system menu cannot indent.
struct LocationPicker: View {
    let label: String
    var hint: String?
    @Binding var locationId: String?

    @Environment(ReadCache.self) private var reads
    @State private var locations = Loader(Procedures.Location.getTree)
    @State private var isOpen = false
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 48

    var body: some View {
        let options = LocationOption.flatten(locations.value ?? [])
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Field(label: label, hint: hint) { box(options) }
            if isOpen { list(options) }
            if locations.value == nil, locations.phase != .loading {
                SectionState(phase: locations.phase) { Task { await locations.refresh() } }
            }
        }
        .task(id: locations.trigger(reads)) { await locations.load(from: reads) }
    }

    private func box(_ options: [LocationOption]) -> some View {
        let isLoading = locations.value == nil && locations.phase == .loading
        let current = isLoading ? Messages.text("inventory.locationLoading")
            : options.first { $0.id == locationId }?.path ?? Messages.text("inventory.locationNone")
        return Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: Spacing.s) {
                Text(current).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                GlyphImage(.chevronDown, size: 16).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .modifier(BoxChrome(fill: .stokyBackground, focused: isOpen))
        }
        .buttonStyle(.plain)
        .disabled(locations.value == nil)
        .opacity(locations.value == nil ? 0.5 : 1)
        .accessibilityValue(Text(current))
    }

    private func list(_ options: [LocationOption]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                row(nil, title: Messages.text("inventory.locationNone"), spoken: Messages.text("inventory.locationNone"), depth: 0)
                ForEach(options) { option in
                    row(option.id, title: option.title, spoken: option.path, depth: option.ancestors.count)
                }
            }
        }
        // A scroll view inside a scroll view has no height of its own.
        .frame(height: min(CGFloat(options.count + 1) * max(rowHeight, Metrics.minimumTarget), 256))
        .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }

    private func row(_ id: String?, title: String, spoken: String, depth: Int) -> some View {
        let isSelected = id == locationId
        return Button {
            locationId = id
            isOpen = false
        } label: {
            Text(title)
                .font(isSelected ? .stokySmallMedium : .stokySmall)
                .foregroundStyle(isSelected ? Color.stokyAccentForeground : Color.stokyForeground)
                .multilineTextAlignment(.leading)
                .padding(.vertical, Spacing.s)
                .padding(.trailing, Spacing.m)
                .padding(.leading, Spacing.m + CGFloat(depth) * 20)
                .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, alignment: .leading)
                .background(isSelected ? Color.stokyAccent : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(spoken))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
