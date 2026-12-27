import StokyAPI
import StokyCore
import SwiftUI

/// `src/app/(dashboard)/products/new/page.tsx`.
struct NewProductScreen: View {
    let barcode: String?
    /// The queued scan that asked for this product's name.
    let pendingScan: UUID?
    @Environment(AccountSession.self) private var session

    var body: some View { NewProductPage(barcode: barcode, pendingScan: pendingScan, in: session) }
}

private struct NewProductPage: View {
    private let route: Route
    private let scanned: String
    @State private var editor: ProductEditor
    @State private var showsScanned: Bool
    /// Where to go once the dialog has closed: nothing can be pushed under it.
    @State private var next: Route?
    @State private var suggestions = Loader(Procedures.Product.suggestions)
    @Environment(ReadCache.self) private var reads
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    init(barcode: String?, pendingScan: UUID?, in session: AccountSession) {
        route = .newProduct(barcode: barcode, pendingScan: pendingScan)
        scanned = barcode ?? ""
        _showsScanned = State(initialValue: barcode?.isEmpty == false)
        _editor = State(initialValue: ProductEditor(barcode: barcode ?? "", pendingScan: pendingScan, in: session))
    }

    private var title: String { Messages.text("products.new.title") }

    var body: some View {
        PageScaffold(title: title, width: .form, refusals: editor.refusals) {
            SyncBanner()
            PageHeader(title: title, intro: Messages.text("products.new.intro"))
            if showsScanned { scanContext }
            FormErrorSummary(title: Messages.text("products.new.errorTitle"),
                             messages: editor.messages.map { Messages.text($0) }, refusals: editor.refusals)
            Field(label: Messages.text("products.new.nameLabel"), hint: Messages.text("products.new.nameHint"), error: error(.name)) {
                TextField("", text: $editor.form.name).stokyInput()
            }
            ProductsBarcodeField(editor: editor, page: "products.new", hint: Messages.text("products.new.barcodeHint"))
            lookup
            Combobox(label: Messages.text("products.new.brandLabel"), hint: Messages.text("products.new.brandHint"),
                     text: $editor.form.brand, options: suggestions.value?.brands ?? [],
                     listLabel: Messages.text("products.suggestions.brands"))
            Combobox(label: Messages.text("products.new.categoryLabel"), hint: Messages.text("products.new.categoryHint"),
                     text: $editor.form.category, options: suggestions.value?.categories ?? [],
                     listLabel: Messages.text("products.suggestions.categories"))
            Combobox(label: Messages.text("products.new.unitLabel"), hint: Messages.text("products.new.unitHint"),
                     error: error(.unit), text: $editor.form.unit, options: suggestions.value?.units ?? [],
                     listLabel: Messages.text("products.suggestions.units"))
            Field(label: Messages.text("products.new.minStockLabel"), hint: Messages.text("products.new.minStockHint"),
                  error: error(.minStock)) {
                TextField("", text: $editor.form.minStock).keyboardType(.decimalPad).stokyInput()
            }
            FlowLayout {
                Button(Messages.text(editor.isSaving ? "products.new.submitting" : "products.new.submit")) {
                    Task { await editor.save() }
                }
                .buttonStyle(.stoky())
                Button(Messages.text("products.new.cancel")) { dismiss() }
                    .buttonStyle(.stoky(.outline))
            }
            .disabled(editor.isBusy)
        }
        .task(id: suggestions.trigger(reads)) { await suggestions.load(from: reads) }
        .sheet(item: $editor.created, onDismiss: goOn) { created in success(created) }
    }

    private func error(_ field: ProductForm.Field) -> String? {
        editor.problems[field].map { Messages.text($0) }
    }

    private var scanContext: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(Messages.text("products.new.scanContextTitle")).font(.stokySmallMedium).foregroundStyle(Color.stokyForeground)
            Text(scanned).font(.stokySectionTitle).foregroundStyle(Color.stokyForeground)
            Text(Messages.text("products.new.scanContextIntro")).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
        }
        .productsPanel(.stokyMuted)
    }

    private var lookup: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("products.new.lookupTitle"))
                .font(.stokySmallMedium)
                .foregroundStyle(Color.stokyForeground)
                .accessibilityAddTraits(.isHeader)
            Text(Messages.text("products.new.lookupHint")).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
            // Not a second primary, which the web draws here.
            Button(Messages.text("products.new.lookupButton")) { Task { await editor.lookUp() } }
                .buttonStyle(.stoky(.outline))
                .disabled(editor.isBusy || editor.form.code.isEmpty)
            ProductsStatusLine(text: lookupMessage, ink: .stokyMutedForeground)
        }
        .productsPanel(.stokyMuted)
    }

    private var lookupMessage: String? {
        switch editor.lookup {
        case nil: nil
        case .working: Messages.text("products.new.lookupPending")
        case .notFound: Messages.text("products.new.lookupNotFound")
        case .failed: Messages.text("products.new.lookupFailed")
        }
    }

    // MARK: Once it exists

    private func success(_ created: ProductEditor.Created) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(Messages.text(created.sentence)).font(.stokyBody).foregroundStyle(Color.stokyForeground)
            Button(Messages.text("products.new.successViewProducts")) { close(then: .products) }
                .buttonStyle(.stoky(.outline, fullWidth: true))
            Button(Messages.text("products.new.successAddStock")) { close(then: .moveStock(.add)) }
                .buttonStyle(.stoky(.outline, fullWidth: true))
            Button(Messages.text("products.new.successCreateAnother")) { close(then: nil) }
                .buttonStyle(.stoky(fullWidth: true))
        }
        .stokySheet(title: Messages.text("products.new.successTitle"))
    }

    private func close(then route: Route?) {
        next = route
        editor.created = nil
    }

    private func goOn() {
        guard let next else {
            editor.startAgain()
            showsScanned = false
            return
        }
        // Most came from the catalogue, and it is still there behind this.
        let behind = navigator.path.dropLast().last ?? navigator.root
        if next == behind { dismiss() } else { navigator.replace(route, with: next) }
    }
}
