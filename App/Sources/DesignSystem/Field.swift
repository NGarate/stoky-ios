import SwiftUI

/// A form field, the web's repeated pattern: the label above, one control,
/// the hint below, and the error in words. The box never turns red.
///
///     Field(label: …, hint: …, error: …) {
///         TextField("", text: $name).stokyInput()
///     }
///
/// The control takes the label as its accessible name, so a `Field` holds one.
struct Field<Control: View>: View {
    private let label: String
    private let hint: String?
    private let error: String?
    private let control: Control

    init(label: String, hint: String? = nil, error: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.hint = hint
        self.error = error
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .font(.stokySmallMedium)
                .foregroundStyle(Color.stokyForeground)
                .accessibilityHidden(true)
            control
                .accessibilityLabel(Text(label))
                .accessibilityHint(Text(error ?? ""))
            if let hint {
                Text(hint).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            }
            if let error {
                Text(error).font(.stokySmallMedium).foregroundStyle(Color.stokyDangerForeground)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The web's box around a `TextField` or `SecureField`. For several
    /// lines, `TextField("", text: $note, axis: .vertical).lineLimit(3...)`
    /// with `multiline: true`, whose fill is the web's `Textarea`'s.
    func stokyInput(multiline: Bool = false) -> some View {
        modifier(InputBox(fill: multiline ? .stokyCard : .stokyBackground))
    }
}

extension Text {
    /// `TextField("", text: $x, prompt: .placeholder("…"))`, in a grey that is
    /// audited; the system's own is too faint.
    static func placeholder(_ text: String) -> Text {
        Text(text).foregroundStyle(Color.stokyMutedForeground)
    }
}

private struct InputBox: ViewModifier {
    let fill: Color
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .focused($focused)
            .modifier(BoxChrome(fill: fill, focused: focused))
            .opacity(isEnabled ? 1 : 0.5)
            // The padding is part of the target, not only the line of text.
            .onTapGesture { focused = true }
    }
}

/// The box itself, for the controls of this directory that are not a plain text field.
struct BoxChrome: ViewModifier {
    let fill: Color
    let focused: Bool

    func body(content: Content) -> some View {
        content
            .font(.stokySmall)
            .foregroundStyle(Color.stokyForeground)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Metrics.controlRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.controlRadius)
                    .strokeBorder(focused ? Color.stokyRing : Color.stokyInput, lineWidth: focused ? 2 : 1)
            }
            .contentShape(Rectangle())
    }
}

/// The web's `Select`: the box of a text field over the system's menu.
/// Goes inside a `Field`.
struct MenuPicker<Value: Hashable>: View {
    let choices: [Choice<Value>]
    @Binding var selection: Value
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            Picker("", selection: $selection) {
                ForEach(choices, id: \.value) { choice in
                    Text(choice.title).tag(choice.value)
                }
            }
        } label: {
            HStack(spacing: Spacing.s) {
                Text(current).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                GlyphImage(.chevronDown, size: 16)
            }
            .modifier(BoxChrome(fill: .stokyBackground, focused: false))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityValue(Text(current))
    }

    private var current: String {
        choices.first { $0.value == selection }?.title ?? ""
    }
}

/// A yes or no with its words, all of it the target
/// (`src/components/ui/checkbox.tsx`). VoiceOver meets the system's toggle.
struct Checkbox: View {
    let label: String
    var hint: String?
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isOn.toggle()
            } label: {
                HStack(spacing: Spacing.m) {
                    box
                    Text(label)
                        .font(.stokySmall)
                        .foregroundStyle(Color.stokyForeground)
                        .multilineTextAlignment(.leading)
                }
                .padding(.vertical, Spacing.s)
                .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityRepresentation { Toggle(label, isOn: $isOn) }
            if let hint {
                Text(hint)
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyMutedForeground)
                    .padding(.leading, 32)
            }
        }
    }

    private var box: some View {
        GlyphImage(.check, size: 16)
            .fontWeight(.bold)
            .foregroundStyle(isOn ? Color.stokyPrimaryForeground : Color.clear)
            .padding(2)
            .background(isOn ? Color.stokyPrimary : Color.stokyBackground, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.badgeRadius)
                    .strokeBorder(isOn ? Color.stokyPrimary : Color.stokyInput, lineWidth: 1)
            }
    }
}

/// One choice among a few (`src/components/ui/radio-option.tsx`), inside a
/// `Field`: `segment` for short words in one bar, `card` for a stack of
/// options that each need a sentence (`Choice.detail`).
struct RadioGroup<Value: Hashable>: View {
    enum Variant { case segment, card }

    let choices: [Choice<Value>]
    @Binding var selection: Value
    var variant: Variant = .segment
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        group
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var group: some View {
        switch variant {
        case .segment:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xs) { segments }
                VStack(alignment: .leading, spacing: Spacing.xs) { segments }
            }
            .padding(Spacing.xs)
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(Color.stokyInput, lineWidth: 1)
            }
        case .card:
            VStack(spacing: Spacing.s) {
                ForEach(choices, id: \.value) { choice in
                    option(choice) { card(choice) }
                }
            }
        }
    }

    private var segments: some View {
        ForEach(choices, id: \.value) { choice in
            option(choice) { segment(choice) }
        }
    }

    private func option<Face: View>(_ choice: Choice<Value>, @ViewBuilder face: () -> Face) -> some View {
        Button {
            selection = choice.value
        } label: {
            face()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice.value == selection ? .isSelected : [])
    }

    private func segment(_ choice: Choice<Value>) -> some View {
        let selected = choice.value == selection
        return Text(choice.title)
            .font(selected ? Font.subheadline.weight(.semibold) : Font.stokySmall)
            .foregroundStyle(selected ? Color.stokyPrimaryForeground : Color.stokyMutedForeground)
            .padding(.horizontal, Spacing.m)
            .frame(minWidth: Metrics.minimumTarget, minHeight: Metrics.minimumTarget)
            .background(selected ? Color.stokyPrimary : Color.clear, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
            .contentShape(Rectangle())
    }

    private func card(_ choice: Choice<Value>) -> some View {
        let selected = choice.value == selection
        return HStack(alignment: .top, spacing: Spacing.m) {
            Circle()
                .fill(selected ? Color.stokyPrimary : Color.stokyCard)
                .overlay { Circle().strokeBorder(selected ? Color.stokyPrimary : Color.stokyInput, lineWidth: 2) }
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(choice.title).font(.stokyBodyMedium).foregroundStyle(Color.stokyForeground)
                if let detail = choice.detail {
                    Text(detail).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.controlRadius).strokeBorder(Color.stokyInput, lineWidth: 1)
        }
        .contentShape(Rectangle())
    }
}

/// Something folded away until asked for (`src/components/ui/disclosure.tsx`):
/// `panel` for the folded half of a form, `inline` for a "por qué". A binding,
/// so a form can open it when an error points inside.
struct Disclosure<Content: View>: View {
    enum Variant { case panel, inline }

    private let summary: String
    private let variant: Variant
    @Binding private var isExpanded: Bool
    private let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        summary: String,
        isExpanded: Binding<Bool>,
        variant: Variant = .panel,
        @ViewBuilder content: () -> Content
    ) {
        self.summary = summary
        _isExpanded = isExpanded
        self.variant = variant
        self.content = content()
    }

    var body: some View {
        switch variant {
        case .panel:
            VStack(alignment: .leading, spacing: 0) {
                toggle
                if isExpanded {
                    content.padding(.horizontal, Spacing.l).padding(.bottom, Spacing.l)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.stokyMuted, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
            }
        case .inline:
            VStack(alignment: .leading, spacing: 0) {
                toggle
                if isExpanded { content }
            }
        }
    }

    private var toggle: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: Spacing.s) {
                Text(summary)
                    .font(variant == .panel ? .stokyBodyMedium : .stokyBody)
                    .underline(variant == .inline)
                    .multilineTextAlignment(.leading)
                if variant == .panel { Spacer(minLength: 0) }
                GlyphImage(.chevronDown)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .animation(reduceMotion ? nil : Animation.default, value: isExpanded)
            }
            .foregroundStyle(variant == .panel ? Color.stokyForeground : Color.stokyPrimary)
            .padding(.horizontal, variant == .panel ? Spacing.l : 0)
            .frame(minWidth: Metrics.minimumTarget, minHeight: Metrics.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The system's own control, for its "expanded" and "collapsed" in the person's language.
        .accessibilityRepresentation {
            DisclosureGroup(summary, isExpanded: $isExpanded) { EmptyView() }
        }
    }
}

/// − value + (`src/components/inventory/QuantityStepper.tsx`). It keeps no
/// count: `value` is the projected total, formatted, and each press is a write.
struct QuantityStepper: View {
    let value: String
    let unit: String
    /// `products.detail.stepperAdd` and `.stepperRemove`: they name the product.
    let addLabel: String
    let removeLabel: String
    /// True at a projected zero.
    var removeDisabled = false
    let onAdd: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Button(action: onRemove) { GlyphImage(.minus) }
                .buttonStyle(.stoky(.outline, size: .icon))
                .disabled(removeDisabled)
                .accessibilityLabel(Text(removeLabel))
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(value)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(Color.stokyHeading)
                Text(unit).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            }
            .frame(minWidth: 64)
            .accessibilityElement(children: .combine)
            Button(action: onAdd) { GlyphImage(.plus) }
                .buttonStyle(.stoky(.outline, size: .icon))
                .accessibilityLabel(Text(addLabel))
        }
        .padding(Spacing.s)
        .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
    }
}
