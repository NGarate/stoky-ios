import StokyAPI
import StokyCore
import SwiftUI
import UIKit

/// The pixels of a receipt's photograph, away from the main actor.
nonisolated enum ReceiptsImaging {
    struct Prepared: Sendable {
        let picture: ReceiptsPicture
        /// Decoded already, so that drawing it does not stop the screen.
        let preview: UIImage
    }

    /// One already taken, sent whole. Nil when it cannot be opened.
    @concurrent static func prepare(_ data: Data) async -> Prepared? {
        guard let image = UIImage(data: data) else { return nil }
        let size = pixels(of: image)
        guard let type = ReceiptsPhoto.typeToSendAsItIs(data, width: size.width, height: size.height) else { return drawn(image) }
        return image.preparingForDisplay().map { Prepared(picture: ReceiptsPicture(data, type), preview: $0) }
    }

    /// A page of the document camera, which has no file of its own.
    @concurrent static func prepare(_ page: UIImage) async -> Prepared? { drawn(page) }

    /// `receipt.getImage`, once: it is megabytes, so no cache holds it.
    @concurrent static func photo(of receiptId: String, _ client: TRPCClient) async throws -> UIImage? {
        let answer = try await client.call(Procedures.Receipt.getImage, ReceiptIDInput(receiptId: receiptId))
        return ReceiptsPhoto.data(from: answer).flatMap { UIImage(data: $0) }?.preparingForDisplay()
    }

    private static func pixels(of image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    // shortcut: decodes the original whole, about 200 MB for 48 megapixels;
    // use ImageIO's thumbnail if a phone ever runs out.
    private static func drawn(_ image: UIImage) -> Prepared? {
        let size = pixels(of: image)
        let frame = CGRect(origin: .zero, size: ReceiptsPhoto.size(width: size.width, height: size.height))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let jpeg = UIGraphicsImageRenderer(size: frame.size, format: format)
            .jpegData(withCompressionQuality: ReceiptsPhoto.quality) { context in
                // Under a picture that is see-through, which would come out black.
                UIColor.white.setFill()
                context.fill(frame)
                image.draw(in: frame)
            }
        return UIImage(data: jpeg)?.preparingForDisplay().map { Prepared(picture: ReceiptsPicture(jpeg, .jpeg), preview: $0) }
    }
}

extension AccountSession {
    /// Nil also when it did not come: the lines can be reviewed without it.
    func receiptPhoto(_ receiptId: String) async -> UIImage? {
        do {
            return try await ReceiptsImaging.photo(of: receiptId, client)
        } catch {
            report(error)
            return nil
        }
    }
}
