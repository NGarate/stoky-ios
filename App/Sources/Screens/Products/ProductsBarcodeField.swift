import StokyCore
import SwiftUI

/// The barcode of a product being created or corrected: typed or scanned, and
/// at once whose it is already.
struct ProductsBarcodeField: View {
    @Bindable var editor: ProductEditor
    /// Whose sentences: `products.new` or `products.edit`.
    let page: String
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            FieldRow {
                Field(label: Messages.text("\(page).barcodeLabel")) {
                    TextField("", text: $editor.form.barcode)
                        .keyboardType(.numberPad)
                        .stokyInput()
                }
                ScanCodeButton(onScan: { editor.form.barcode = $0 })
            }
            if let hint {
                Text(hint).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            }
            ProductsStatusLine(text: editor.form.takenBy.map { Messages.text("\(page).barcodeTakenBy", ["name": $0.name]) })
            if let problem = editor.problems[.barcode] {
                Text(Messages.text(problem)).font(.stokySmallMedium).foregroundStyle(Color.stokyDangerForeground)
            }
        }
        .task(id: editor.form.code) { await editor.checkBarcode() }
    }
}
