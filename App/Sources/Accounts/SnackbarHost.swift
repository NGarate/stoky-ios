import StokyCore
import SwiftUI

/// Where the notices of `session.notices` are drawn: over the foot of the
/// screen, clear of its primary action, as on the web.
struct SnackbarHost: View {
    /// `PrimaryAction`'s height with the room around it.
    // shortcut: at the largest type sizes that button is taller than this and
    // the notice covers its top; measure it if it is ever in the way.
    private static let primaryAction = Metrics.largeTarget + 2 * Spacing.m

    @Environment(AccountSession.self) private var session
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var notices: Notices { session.notices }

    var body: some View {
        VStack(spacing: Spacing.s) {
            ForEach(notices.visible) { notice in
                SnackbarView(
                    message: Messages.text(notice.phrase),
                    isFailure: notice.isFailure,
                    onUndo: notice.canUndo ? { notices.undo(notice.id) } : nil,
                    onClose: { notices.dismiss(notice.id) })
                .gesture(DragGesture(minimumDistance: 20).onEnded { drag in
                    if drag.translation.height > 20 { notices.dismiss(notice.id) }
                })
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, Self.primaryAction)
        .onChange(of: voiceOver, initial: true) { notices.isVoiceOverRunning = voiceOver }
    }
}
