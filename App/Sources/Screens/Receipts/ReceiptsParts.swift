import StokyAPI
import StokyCore
import SwiftUI
import UIKit

/// `ReceiptStatusBadge` in `src/components/receipt/ReceiptStatus.tsx`.
struct ReceiptStatusBadge: View {
    let status: ReceiptStatus
    var progress: ReceiptStatusReport.Progress?

    var body: some View {
        Badge(text: status.label(progress, Messages.text), tone: status.tone, glyph: glyph, isBusy: !status.isSettled)
    }

    private var glyph: Glyph? {
        switch status {
        case .uploading, .processing, .parsed: nil
        case .needsReview, .failed: .alertCircle
        case .confirmed: .checkCircle
        case .applied: .check
        }
    }
}

extension View {
    /// The web's `rounded-lg border bg-card p-4`, and the same tinted for a state.
    func receiptPanel(_ tone: Tone = .neutral) -> some View {
        padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone == .neutral ? Color.stokyCard : tone.fill, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius)
                    .strokeBorder(tone == .neutral ? Color.stokyBorder : tone.ink, lineWidth: 1)
            }
    }
}

/// The paper the lines were read from (`src/components/receipt/ReceiptPhoto.tsx`).
/// Nothing is drawn until it is here, so a missing one breaks nothing.
struct ReceiptPhotoPanel: View {
    private let photo: UIImage
    @State private var isExpanded: Bool

    init(_ photo: UIImage, isExpanded: Bool = false) {
        self.photo = photo
        _isExpanded = State(initialValue: isExpanded)
    }

    var body: some View {
        Disclosure(summary: Messages.text("receipts.photo"), isExpanded: $isExpanded) {
            Image(uiImage: photo)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(Messages.text("receipts.photoAlt")))
        }
    }
}

/// What starts and stops following a reading: in the background nobody is
/// waiting, and after signing in again it is worth asking.
struct ReceiptFollowing: Equatable {
    let isWanted: Bool
    let needsSignIn: Bool
    let attempt: Int
}

/// When what is on screen is from, once a refresh has failed.
struct ReceiptsUpdatedLine<Input: TRPCInput, Output: Decodable & Sendable>: View {
    let loader: Loader<Input, Output>

    var body: some View {
        if loader.couldNotRefresh, let at = loader.fetchedAt {
            Text(Messages.text("kitchen.updated", ["time": Dates.time(at)]))
                .font(.stokySmall)
                .foregroundStyle(Color.stokyMutedForeground)
        }
    }
}

extension Binding {
    /// `Binding(optional)` traps if a field reads it while its form closes, and
    /// a field that commits then would open the form again.
    func whileOpen<Wrapped: Sendable>(_ last: Wrapped) -> Binding<Wrapped> where Value == Wrapped? {
        Binding<Wrapped>(get: { wrappedValue ?? last }, set: { if wrappedValue != nil { wrappedValue = $0 } })
    }
}
