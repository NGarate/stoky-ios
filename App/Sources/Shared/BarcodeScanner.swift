import Accessibility
import StokyCore
import SwiftUI

/// The camera, and under it the field for a code it cannot read
/// (`src/components/barcode/Scanner.tsx`). Codes arrive valid, and once each.
struct BarcodeScanner: View {
    /// What is written in the field. Put a refused code here to have it sent again.
    @Binding var typed: String
    /// What came of the last code, when it was nothing good.
    var error: String?
    /// False reads one code and no more until the view appears again.
    var continuous = false
    /// Looking one up: nothing is read or sent meanwhile.
    var isBusy = false
    /// A code dealt with just before the view came back, which may still be in front of the camera.
    var justRead: String?
    let onCode: (String) -> Void

    @State private var isOpen = false
    @State private var isVisible = false
    @State private var problem: CameraProblem?
    @State private var isTorchOn = false
    @State private var torchFailed = false
    @State private var isTypedWrong = false
    @State private var reads = 0
    @FocusState private var isTyping: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private var isRunning: Bool { isVisible && scenePhase == .active }
    private var complaint: String? { isTypedWrong ? Messages.app("scan.codeInvalid") : error }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if let problem { panel(problem) } else { camera }
            field
        }
        .task { await open() }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        // The lamp goes out with the camera.
        .onChange(of: isRunning) {
            guard !isRunning, isTorchOn else { return }
            _ = Camera.setTorch(false)
            isTorchOn = false
        }
        .sensoryFeedback(.success, trigger: reads)
        .onChange(of: complaint) { say(complaint) }
        // A refused lookup hands the code back to the typed field, ready to correct.
        .onChange(of: error) { if error != nil { isTyping = true } }
    }

    // MARK: The camera

    @ViewBuilder private var camera: some View {
        ZStack {
            // On live video, not on a surface of the theme: fixed colours, as the web's.
            Color.black
            if isOpen {
                CameraView(isRunning: isRunning, isBusy: isBusy, continuous: continuous, justRead: justRead) { code in
                    reads += 1
                    onCode(code)
                } onUnavailable: { stopped($0) }
                RoundedRectangle(cornerRadius: Metrics.cardRadius)
                    .strokeBorder(Color.white, lineWidth: 2)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .padding(Spacing.xl)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(4 / 3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .accessibilityHidden(true)
        Text(Messages.text("products.scan.framingHint"))
            .font(.stokySmall)
            .foregroundStyle(Color.stokyMutedForeground)
        if isOpen, Camera.hasTorch {
            Button(Messages.text(isTorchOn ? "products.scan.torchOff" : "products.scan.torchOn")) {
                let isDone = Camera.setTorch(!isTorchOn)
                if isDone { isTorchOn.toggle() }
                torchFailed = !isDone
            }
            .buttonStyle(.stoky(.secondary))
        }
        if torchFailed { Banner(Messages.text("products.scan.torchFailed"), urgent: true) }
    }

    private func open() async {
        let found = await Camera.problem()
        if let found { await stopped(found).value } else {
            problem = nil
            isOpen = true
        }
    }

    @discardableResult
    private func stopped(_ why: CameraProblem) -> Task<Void, Never> {
        problem = why
        isOpen = false
        say(Messages.text(why.words))
        return Task {
            // A field in a sheet that is still opening does not take the focus.
            try? await Task.sleep(for: .milliseconds(350))
            isTyping = true
        }
    }

    private func panel(_ problem: CameraProblem) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("products.scan.cameraErrorTitle")).font(.stokyBodyMedium)
            Text(Messages.text(problem.words)).font(.stokySmall)
            switch problem {
            case .denied:
                Button(Messages.app("permission.openSettings")) {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                .buttonStyle(.stoky(.outline))
            case .busy:
                Button(Messages.text("household.retry")) { Task { await open() } }
                    .buttonStyle(.stoky(.outline))
            case .missing: EmptyView()
            }
        }
        .foregroundStyle(Color.stokyDangerForeground)
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyDanger, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(Color.stokyDangerForeground, lineWidth: 1)
        }
    }

    // MARK: The field

    private var field: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            FieldRow {
                Field(label: Messages.text(problem == nil ? "products.scanPick.typedLabel" : "products.scan.manualLabel")) {
                    TextField("", text: $typed)
                        .keyboardType(.numberPad)
                        .stokyInput()
                        .focused($isTyping)
                        .onSubmit(submit)
                }
                Button(Messages.text("products.scanPick.typedSubmit"), action: submit)
                    .buttonStyle(.stoky(.outline))
                    .disabled(isBusy)
            }
            if let complaint {
                Text(complaint).font(.stokySmallMedium).foregroundStyle(Color.stokyDangerForeground)
            }
        }
        .onChange(of: typed) { isTypedWrong = false }
    }

    private func submit() {
        guard !isBusy else { return }
        guard let code = ScanGate.typed(typed) else {
            isTypedWrong = true
            return
        }
        isTyping = false
        onCode(code)
    }

    private func say(_ text: String?) {
        if let text { AccessibilityNotification.Announcement(text).post() }
    }
}

/// The camera beside a barcode field (`src/components/barcode/ScanCodeButton.tsx`):
/// the code comes back as if it had been typed.
struct ScanCodeButton: View {
    let onScan: (String) -> Void
    @State private var isScanning = false
    @State private var typed = ""

    var body: some View {
        ScanButton {
            typed = ""
            isScanning = true
        }
        .sheet(isPresented: $isScanning) {
            BarcodeScanner(typed: $typed) { code in
                onScan(code)
                isScanning = false
            }
            .stokySheet(title: Messages.text("products.scan.title"))
        }
    }
}

/// "Escanear", beside a field.
struct ScanButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(Messages.text("products.scanPick.open"), glyph: .scanLine) }
            .buttonStyle(.stoky(.outline))
    }
}

/// A field and its button side by side, or one under the other when the text is large.
struct FieldRow<Content: View>: View {
    private let alignment: VerticalAlignment
    private let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(alignment: VerticalAlignment = .bottom, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: Spacing.s))
        layout { content }
    }
}
