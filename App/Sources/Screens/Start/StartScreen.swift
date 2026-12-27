import Accessibility
import StokyCore
import SwiftUI

/// `/start`: asked once for each person on this device, before there is a
/// screen to move from.
struct StartScreenQuestion: View {
    @Environment(AccountSession.self) private var session

    var body: some View {
        PageScaffold(title: Messages.text("start.title"), width: .form) {
            SyncBanner()
            PageHeader(title: Messages.text("start.title"), intro: Messages.text("start.intro"))
            StartScreenOptions(current: nil) { session.landingChoice = $0 }
            Text(Messages.text("start.changeLater")).font(.stokySmall).foregroundStyle(Color.stokyMutedForeground)
        }
    }
}

/// `/settings/screen`: the same question, changeable. It moves nobody.
struct StartScreenSettings: View {
    @Environment(AccountSession.self) private var session

    var body: some View {
        PageScaffold(title: Messages.text("start.settingsTitle"), width: .form) {
            SyncBanner()
            PageHeader(title: Messages.text("start.settingsTitle"), intro: Messages.text("start.settingsDescription"))
            Banner(status)
            StartScreenOptions(current: session.landingChoice) { screen in
                session.landingChoice = screen
                AccessibilityNotification.Announcement(status).post()
            }
        }
    }

    private var status: String {
        guard let choice = session.landingChoice else { return Messages.text("start.notChosenYet") }
        return Messages.text("start.currentlyStartingAt", ["screen": Messages.text(choice.nameKey)])
    }
}

/// `src/components/settings/ScreenChoiceForm.tsx`: three buttons, because the
/// answer is the action.
private struct StartScreenOptions: View {
    let current: LandingScreen?
    let onChoose: (LandingScreen) -> Void

    var body: some View {
        ForEach([LandingScreen.shopping, .kitchen, .dashboard], id: \.self) { screen in
            let isCurrent = screen == current
            Button {
                onChoose(screen)
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(isCurrent ? "\(Messages.text(screen.nameKey)) \(Messages.text("start.currentSuffix"))" : Messages.text(screen.nameKey))
                        .font(.stokySectionTitle)
                    Text(Messages.text(screen.nameKey + "What")).font(.stokySmall)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, Spacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.stoky(isCurrent ? .primary : .outline, fullWidth: true))
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
        }
    }
}

private extension LandingScreen {
    /// `…What` is the sentence under it.
    var nameKey: String {
        switch self {
        case .shopping: "start.shopping"
        case .kitchen: "start.kitchen"
        case .dashboard: "start.dashboard"
        }
    }
}
