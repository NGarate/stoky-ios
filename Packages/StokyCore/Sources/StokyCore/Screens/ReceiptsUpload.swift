import Foundation
import Observation
import StokyAPI

/// A photograph as it will be sent.
public struct ReceiptsPicture: Equatable, Sendable {
    public let data: Data
    let type: UploadReceiptInput.MIMEType

    public init(_ data: Data, _ type: UploadReceiptInput.MIMEType) {
        self.data = data
        self.type = type
    }
}

/// A receipt's photograph, short of the pixels.
public enum ReceiptsPhoto {
    /// `MAX_RECEIPT_BYTES` in `src/lib/validations/receipt.ts`.
    public static let maxBytes = 10 * 1024 * 1024
    /// `MAX_LONG_EDGE` in `src/server/services/image.ts`: what the server keeps.
    /// Less would cost a long ticket its lines, which are what gets smaller.
    static let longEdge = 4000.0
    /// Of one that has to be drawn again.
    public static let quality = 0.8

    /// The type to send these bytes with, untouched. Nil when they have to be
    /// drawn again: larger than the server keeps or takes, or a format it does
    /// not (`RECEIPT_IMAGE_TYPES`).
    public static func typeToSendAsItIs(_ data: Data, width: Double, height: Double) -> UploadReceiptInput.MIMEType? {
        max(width, height) <= longEdge && data.count <= maxBytes ? type(of: data) : nil
    }

    /// By its first bytes, which the server checks (`validateImageMagicBytes`).
    static func type(of data: Data) -> UploadReceiptInput.MIMEType? {
        let head = Array(data.prefix(12))
        func text(_ range: Range<Int>) -> String {
            range.upperBound <= head.count ? String(decoding: head[range], as: UTF8.self) : ""
        }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return .png }
        if text(0..<4) == "RIFF", text(8..<12) == "WEBP" { return .webp }
        let brands = ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"]
        return text(4..<8) == "ftyp" && brands.contains(text(8..<12)) ? .heic : nil
    }

    /// What to draw it at, in pixels: never larger than it is.
    public static func size(width: Double, height: Double) -> CGSize {
        let scale = min(1, longEdge / max(width, height, 1))
        return CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    }

    /// As a person counts them, to one decimal (`inMegabytes`).
    public static func megabytes(_ bytes: Int) -> Double {
        (Double(bytes) / (1024 * 1024) * 10).rounded() / 10
    }

    /// What `receipt.getImage` answers, `data:image/jpeg;base64,…`, as bytes.
    public static func data(from dataURL: String) -> Data? {
        dataURL.firstIndex(of: ",").flatMap { Data(base64Encoded: String(dataURL[dataURL.index(after: $0)...])) }
    }
}

/// "Subir un ticket" before it is sent
/// (`src/app/(dashboard)/receipts/upload/page.tsx`, `UploadZone.tsx`).
@MainActor
@Observable
public final class ReceiptsUpload {
    public enum Sent: Equatable, Sendable {
        case receipt(String)
        /// It is there, but which one it is could not be read.
        case unnamed
    }

    public private(set) var photo: ReceiptsPicture?
    /// The bytes of one that was refused here, before it was sent.
    public private(set) var tooLarge: Int?
    public private(set) var isSending = false
    /// Set once, when the server has it.
    public private(set) var sent: Sent?

    public init() {}

    /// Refused here because the server cannot: a body over its limit is cut off
    /// before anything of Stoky's reads it.
    public func accept(_ picture: ReceiptsPicture) {
        let bytes = picture.data.count
        tooLarge = bytes > ReceiptsPhoto.maxBytes ? bytes : nil
        photo = tooLarge == nil ? picture : nil
    }

    public func clear() {
        photo = nil
        tooLarge = nil
    }

    /// The photo stays when it fails, to be sent again by the person.
    public func send(storeId: String?, storeName: String?, in session: AccountSession) async {
        guard let photo, !isSending, sent == nil else { return }
        isSending = true
        defer { isSending = false }
        do {
            let input = await Self.input(photo, storeId, storeName)
            sent = .receipt(try await session.client.call(Procedures.Receipt.upload, input).id)
        } catch {
            let outcome = session.outcome(of: error)
            guard case .applied = outcome else {
                session.notices.failed(Self.phrase(outcome))
                if case .unknown = outcome { session.reads.serverChanged() }
                return
            }
            sent = .unnamed
        }
        // A new receipt, and perhaps a new shop.
        session.reads.serverChanged()
    }

    static func phrase(_ outcome: WriteOutcome) -> Phrase {
        switch outcome {
        case .refused(let no):
            guard no.httpStatus == 429, let seconds = no.retryAfter else { return .web("receipts.uploadError") }
            return .app("receipts.uploadWait", ["minutes": .number(Double(max(1, (seconds + 59) / 60)))])
        case .notSent: return .writeNotSent
        case .unknown, .applied: return .writeUnknown
        }
    }

    /// Away from the main actor: megabytes become base64.
    @concurrent
    private nonisolated static func input(_ photo: ReceiptsPicture, _ storeId: String?, _ storeName: String?) async -> UploadReceiptInput {
        UploadReceiptInput(imageData: photo.data, mimeType: photo.type, storeId: storeId, storeName: storeName)
    }
}

/// Follows a receipt while the server reads it. There is no push: it is asked
/// once a second.
@MainActor
@Observable
public final class ReceiptsReading {
    public enum Step: Equatable, Sendable {
        case ask(after: TimeInterval)
        case open(ReceiptStatus.Destination)
        /// It could not be read: another photo, or its lines by hand.
        case offerAnother
        case notFound
        /// Asking again changes nothing until a person does something.
        case stop
    }

    public let receiptId: String
    public private(set) var report: ReceiptStatusReport?
    /// Why nothing is known, or nothing new. Not at the first miss: the next
    /// second usually answers.
    public private(set) var problem: LoadPhase?
    public private(set) var isNotFound = false
    @ObservationIgnored private let pause: @MainActor (TimeInterval) async throws -> Void

    public init(receiptId: String,
                pause: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.receiptId = receiptId
        self.pause = pause
    }

    /// Until the reading ends, or the task that runs this is cancelled.
    /// - Returns: where to go on to, if anywhere.
    public func follow(in session: AccountSession) async -> ReceiptStatus.Destination? {
        var misses = 0
        problem = nil
        while true {
            let step: Step
            do {
                let report = try await session.client.call(Procedures.Receipt.getStatus, ReceiptIDInput(receiptId: receiptId))
                self.report = report
                (misses, problem) = (0, nil)
                step = Self.step(after: report.status)
            } catch {
                guard !Task.isCancelled else { return nil }
                session.report(error)
                misses += 1
                step = Self.step(after: error, misses: misses)
                if step == .stop || misses >= 3 {
                    problem = WriteOutcome(error).isNoAnswer ? .nothingSaved : .failed
                }
            }
            switch step {
            case .ask(let seconds):
                do { try await pause(seconds) } catch { return nil }
            case .open(let destination):
                // Tickets still says that it is being read.
                session.reads.serverChanged()
                return destination
            case .offerAnother:
                session.reads.serverChanged()
                return nil
            case .notFound:
                isNotFound = true
                return nil
            case .stop: return nil
            }
        }
    }

    static func step(after status: ReceiptStatus) -> Step {
        switch status {
        case .uploading, .processing, .parsed: .ask(after: 1)
        case .needsReview, .confirmed, .applied: .open(status.destination)
        case .failed: .offerAnother
        }
    }

    /// - Parameter misses: in a row, this one included.
    static func step(after error: any Error, misses: Int) -> Step {
        let later = min(30, pow(2, Double(misses)))
        switch error {
        case TRPCClientError.server(let no):
            if no.httpStatus == 429 { return .ask(after: max(later, Double(no.retryAfter ?? 0))) }
            if no.code == "NOT_FOUND" { return .notFound }
            return no.httpStatus >= 500 ? .ask(after: later) : .stop
        case TRPCClientError.decoding: return .stop
        default: return .ask(after: later)
        }
    }
}

private extension WriteOutcome {
    var isNoAnswer: Bool {
        switch self {
        case .notSent, .unknown: true
        case .applied, .refused: false
        }
    }
}
