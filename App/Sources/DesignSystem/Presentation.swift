import SwiftUI

extension View {
    /// Dresses what a `.sheet` presents: its title, a close button that is
    /// always there, scrolling, and an opaque `card` behind it, which is what
    /// the text's contrast is audited on.
    ///
    ///     .sheet(item: $op) { op in ReconcileForm(op: op).stokySheet(title: …) }
    func stokySheet(title: String) -> some View {
        modifier(SheetPanel(title: title))
    }

    /// Asks before something that has no undo. `confirmLabel` names what it
    /// destroys ("Eliminar la lista"), never "Aceptar".
    func stokyConfirm(
        _ title: String,
        message: String,
        confirmLabel: String,
        isPresented: Binding<Bool>,
        onConfirm: @escaping () -> Void
    ) -> some View {
        alert(title, isPresented: isPresented) {
            Button(confirmLabel, role: .destructive, action: onConfirm)
            Button(Messages.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}

private struct SheetPanel: ViewModifier {
    let title: String
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    HStack(alignment: .top, spacing: Spacing.s) {
                        Text(title)
                            .font(.stokyDialogTitle)
                            .foregroundStyle(Color.stokyHeading)
                            .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                        Button {
                            dismiss()
                        } label: {
                            GlyphImage(.x)
                        }
                        .buttonStyle(.stoky(.ghost, size: .icon))
                        .accessibilityLabel(Text(Messages.text("common.close")))
                    }
                    content
                }
                .padding(Spacing.l)
            }
            .environment(\.revealInPage, { id in proxy.scrollTo(id, anchor: .top) })
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationBackground(Color.stokyCard)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
