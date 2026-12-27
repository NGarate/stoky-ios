import StokyAPI
import StokyCore
import SwiftUI

/// The web's `rounded-lg border bg-card p-4`: a form in the page, the
/// automatic list, how much of a list is bought.
struct ShoppingPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) { content }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
            }
    }
}

/// How old what is on screen is, once asking again has failed.
struct ShoppingAge<Input: TRPCInput, Output: Decodable & Sendable>: View {
    let loader: Loader<Input, Output>

    var body: some View {
        if loader.couldNotRefresh, let at = loader.fetchedAt {
            Text(Messages.text("kitchen.updated", ["time": Dates.time(at)]))
                .font(.stokySmall)
                .foregroundStyle(Color.stokyMutedForeground)
        }
    }
}
