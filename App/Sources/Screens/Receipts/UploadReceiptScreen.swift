import Accessibility
import PhotosUI
import StokyAPI
import StokyCore
import SwiftUI
import UIKit

/// `src/app/(dashboard)/receipts/upload/page.tsx`. As there, which receipt it
/// follows is in the address, so that coming back finds the wait and not an
/// empty form.
struct UploadReceiptScreen: View {
    let receiptId: String?

    var body: some View {
        if let receiptId { ReceiptWait(receiptId: receiptId) } else { ReceiptUploadForm() }
    }
}

/// The shop, the photo and "send" (`UploadZone.tsx`), without the corners: the
/// document camera has found them.
private struct ReceiptUploadForm: View {
    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @State private var upload = ReceiptsUpload()
    @State private var store = StoreEntry(text: "")
    @State private var preview: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var isPicking = false
    @State private var isScanning = false
    @State private var isPreparing = false
    /// Why there is no photo after asking for one.
    @State private var problem: String?

    private var title: String { Messages.text("receipts.upload") }
    private var isBusy: Bool { isPreparing || upload.isSending }

    var body: some View {
        PageScaffold(title: title, width: .form) {
            SyncBanner()
            PageHeader(title: title)
            if session.permission(.write) == .refused {
                EmptyState(title: Messages.app("receipts.uploadRefusedTitle"), message: Messages.app("receipts.uploadRefusedBody"))
            } else {
                form
            }
        }
        .fullScreenCover(isPresented: $isScanning) {
            ReceiptsCamera(onEnd: scanned).ignoresSafeArea()
        }
        // As it is kept: transcoding it would cost quality the server can use.
        .photosPicker(isPresented: $isPicking, selection: $picked, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) {
            guard let item = picked else { return }
            // Or the same one could not be chosen again.
            picked = nil
            prepare {
                guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
                return await ReceiptsImaging.prepare(data)
            }
        }
        .onChange(of: upload.sent) {
            switch upload.sent {
            case .receipt(let id): navigator.replace(.uploadReceipt(), with: .uploadReceipt(receiptId: id))
            case .unnamed: navigator.replace(.uploadReceipt(), with: .receipts)
            case nil: break
            }
        }
        .onChange(of: refusal) {
            if let refusal { AccessibilityNotification.Announcement(refusal).post() }
        }
    }

    private var refusal: String? {
        guard let bytes = upload.tooLarge else { return problem }
        return Messages.text("receipts.uploadTooLarge", ["size": ReceiptsPhoto.megabytes(bytes),
                                                         "max": ReceiptsPhoto.megabytes(ReceiptsPhoto.maxBytes)])
    }

    @ViewBuilder private var form: some View {
        StoreCombobox(entry: $store, hint: Messages.text("receipts.uploadStoreHint"), newStoreKey: "receipts.uploadStoreNew")
            .disabled(upload.isSending)
        if let refusal {
            Text(refusal).font(.stokySmall).foregroundStyle(Tone.danger.ink).receiptPanel(.danger)
        }
        if let preview {
            Image(uiImage: preview)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(Messages.text("receipts.previewAlt")))
            FlowLayout(stretch: true) {
                Button(action: clear) { Label(Messages.text("receipts.clearPreview"), glyph: .x) }
                    .buttonStyle(.stoky(.destructiveGhost, fullWidth: true))
                Button(action: send) { Label(Messages.text("receipts.frame.send"), glyph: .send) }
                    .buttonStyle(.stoky(fullWidth: true))
            }
            .disabled(isBusy)
        } else {
            photoButtons.disabled(isBusy)
        }
        if upload.isSending || isPreparing {
            HStack(spacing: Spacing.s) {
                ProgressView().accessibilityHidden(true)
                Text(upload.isSending ? Messages.text("receipts.uploadingHint") : Messages.app("receipts.preparingPhoto"))
                    .font(.stokyBody)
                    .foregroundStyle(Color.stokyMutedForeground)
            }
        }
    }

    private var photoButtons: some View {
        VStack(spacing: Spacing.m) {
            if ReceiptsCamera.isSupported {
                Button { isScanning = true } label: { Label(Messages.text("receipts.cameraCapture"), glyph: .camera) }
                    .buttonStyle(.stoky(size: .large, fullWidth: true))
            }
            Button { isPicking = true } label: { Label(Messages.text("receipts.dropzoneLabel"), glyph: .upload) }
                .buttonStyle(.stoky(.outline, fullWidth: true))
        }
    }

    private func scanned(_ end: ReceiptsCamera.End) {
        isScanning = false
        switch end {
        case .page(let page): prepare { await ReceiptsImaging.prepare(page) }
        case .cancelled: break
        case .failed:
            upload.clear()
            problem = Messages.app("receipts.cameraFailed")
        }
    }

    private func prepare(_ photo: @escaping () async -> ReceiptsImaging.Prepared?) {
        isPreparing = true
        problem = nil
        upload.clear()
        Task {
            defer { isPreparing = false }
            guard let ready = await photo() else {
                problem = Messages.app("receipts.photoUnreadable")
                return
            }
            upload.accept(ready.picture)
            preview = upload.photo == nil ? nil : ready.preview
        }
    }

    private func clear() {
        upload.clear()
        preview = nil
    }

    private func send() {
        let (storeId, storeName) = (store.storeId, store.newName)
        Task { await upload.send(storeId: storeId, storeName: storeName, in: session) }
    }
}

/// While the server reads it.
private struct ReceiptWait: View {
    let receiptId: String
    @Environment(AccountSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.scenePhase) private var scenePhase
    @State private var reading: ReceiptsReading
    @State private var photo: UIImage?
    @State private var attempt = 0

    init(receiptId: String) {
        self.receiptId = receiptId
        _reading = State(initialValue: ReceiptsReading(receiptId: receiptId))
    }

    private var title: String { Messages.text("receipts.upload") }
    private var following: ReceiptFollowing {
        ReceiptFollowing(isWanted: scenePhase != .background, needsSignIn: session.needsSignIn, attempt: attempt)
    }

    var body: some View {
        PageScaffold(title: title, width: .form) {
            SyncBanner()
            PageHeader(title: title)
            if reading.isNotFound {
                EmptyState(title: Messages.text("receipts.notFoundTitle"), message: Messages.text("receipts.notFoundBody"))
            } else {
                if let report = reading.report {
                    ReceiptStatusBadge(status: report.status, progress: report.progress)
                    if let problem = reading.problem { SectionState(phase: problem) { attempt += 1 } }
                    if let photo { ReceiptPhotoPanel(photo, isExpanded: true) }
                    if report.status == .failed { failed }
                } else {
                    PageState(phase: reading.problem ?? .loading) { attempt += 1 }
                }
            }
        }
        .task(id: following) {
            guard following.isWanted, let destination = await reading.follow(in: session) else { return }
            goOn(to: destination)
        }
        .task(id: session.permission(.write) == .allowed) {
            guard session.permission(.write) == .allowed, photo == nil else { return }
            photo = await session.receiptPhoto(receiptId)
        }
        .onChange(of: reading.report?.status) {
            if reading.report?.status == .failed {
                AccessibilityNotification.Announcement(Messages.text("receipts.processingFailed")).post()
            }
        }
    }

    private var failed: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(Messages.text("receipts.processingFailed")).font(.stokyBody).foregroundStyle(Tone.danger.ink)
            FlowLayout {
                Button(Messages.text("receipts.retry")) { replace(with: .uploadReceipt()) }
                Button(Messages.text("receipts.line.byHand")) { replace(with: .reviewReceipt(id: receiptId)) }
            }
            .buttonStyle(.stoky(.outline))
        }
        .receiptPanel(.danger)
    }

    private func goOn(to destination: ReceiptStatus.Destination) {
        switch destination {
        case .review:
            let count = reading.report?.progress.processed ?? 0
            AccessibilityNotification.Announcement(Messages.text("receipts.processed", ["count": count])).post()
            replace(with: .reviewReceipt(id: receiptId))
        case .applied: replace(with: .appliedReceipt(id: receiptId))
        case .wait: break
        }
    }

    /// Going back skips the wait.
    private func replace(with next: Route) {
        navigator.replace(.uploadReceipt(receiptId: receiptId), with: next)
    }
}
