import Accessibility
import StokyAPI
import StokyCore
import SwiftUI

extension View {
    /// The web's `rounded border bg-muted p-4`, and with `bg-card`: a boxed
    /// part of a page that is neither a row nor a banner.
    func productsPanel(_ fill: Color = .stokyCard, border: Color = .stokyBorder) -> some View {
        padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(border, lineWidth: 1)
            }
    }
}

/// When what is on screen is from, once a refresh has failed.
struct ProductsUpdatedLine<Input: TRPCInput, Output: Decodable & Sendable>: View {
    let loader: Loader<Input, Output>

    var body: some View {
        if loader.couldNotRefresh, let at = loader.fetchedAt {
            Text(Messages.text("kitchen.updated", ["time": Dates.time(at)]))
                .font(.stokySmall)
                .foregroundStyle(Color.stokyMutedForeground)
        }
    }
}

/// The web's `role="status"`: a sentence that arrives after the tap that asked
/// for it, read out when it does.
struct ProductsStatusLine: View {
    let text: String?
    var ink = Color.stokyDangerForeground

    var body: some View {
        // A stack, because a modifier on nothing never runs.
        VStack(alignment: .leading, spacing: 0) {
            if let text {
                Text(text).font(.stokySmallMedium).foregroundStyle(ink)
            }
        }
        .onChange(of: text) {
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }
}
