import StokyCore
import SwiftUI

/// A product by its name alone (`src/components/receipt/CreateProductInline.tsx`),
/// in the middle of something else. The screen writes it.
struct CreateProductInline: View {
    var isBusy = false
    /// Trimmed, never empty.
    let onCreate: (String) -> Void
    let onCancel: () -> Void
    @State private var name: String
    @FocusState private var isFocused: Bool

    init(defaultName: String = "", isBusy: Bool = false, onCreate: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        _name = State(initialValue: defaultName)
        self.isBusy = isBusy
        self.onCreate = onCreate
        self.onCancel = onCancel
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Field(label: Messages.text("receipts.productNameLabel"), hint: Messages.text("receipts.productNameHint")) {
                TextField("", text: $name, prompt: .placeholder(Messages.text("receipts.productNamePlaceholder")))
                    .stokyInput()
                    .focused($isFocused)
                    .submitLabel(.done)
                    .onSubmit(create)
            }
            FlowLayout(stretch: true) {
                Button(Messages.text("common.cancel"), action: onCancel)
                    .buttonStyle(.stoky(.outline, fullWidth: true))
                Button(Messages.text("receipts.createProduct"), action: create)
                    .buttonStyle(.stoky(fullWidth: true))
                    .disabled(isBusy || trimmed.isEmpty)
            }
        }
        .onAppear { isFocused = true }
    }

    private func create() {
        guard !isBusy, !trimmed.isEmpty else { return }
        onCreate(trimmed)
    }
}
