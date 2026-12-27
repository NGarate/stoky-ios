import StokyAPI
import StokyCore
import SwiftUI

/// The end of a list that is read by pages, while there are more.
struct LoadMoreButton<Input: TRPCInput, Output: Decodable & Sendable>: View {
    let loader: Loader<Input, Output>
    /// Whose `loadMore` and `loadingMore`.
    let page: String

    var body: some View {
        if loader.hasMore {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Button(Messages.text(loader.isLoadingMore ? "\(page).loadingMore" : "\(page).loadMore")) {
                    Task { await loader.loadMore() }
                }
                .buttonStyle(.stoky())
                .disabled(loader.isLoadingMore)
                // Beside the button too: the line at the top is a page of rows away.
                ProductsStatusLine(text: loader.couldNotRefresh ? Messages.text("household.loadFailedTitle") : nil)
            }
        }
    }
}
