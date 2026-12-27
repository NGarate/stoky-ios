import Accessibility
import SwiftUI

/// What a list says when it is empty (`src/components/ui/empty-state.tsx`):
/// what is missing, how things get here, and the button that does it.
struct EmptyState<Actions: View>: View {
    private let title: String
    private let message: String?
    private let density: Density
    private let actions: Actions

    init(
        title: String,
        message: String? = nil,
        density: Density = .default,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.message = message
        self.density = density
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(density.emptyTitle).foregroundStyle(Color.stokyHeading)
            if let message {
                Text(message)
                    .font(density.emptyBody)
                    .foregroundStyle(Color.stokyMutedForeground)
                    .padding(.top, Spacing.s)
            }
            if Actions.self != EmptyView.self {
                FlowLayout { actions }.padding(.top, Spacing.l)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyBorder, lineWidth: 1)
        }
    }
}

/// Why a submit was refused (`src/components/ui/form-error-summary.tsx`), at
/// the top of the form and read out at once. Draws nothing without messages.
struct FormErrorSummary: View {
    let title: String
    let messages: [String]
    /// Add one on every refusal, an identical one included. Give the same
    /// number to `PageScaffold`.
    let refusals: Int

    @State private var announced = 0
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(title).font(.body.weight(.semibold))
                ForEach(messages, id: \.self) { message in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Text("•").accessibilityHidden(true)
                        Text(message)
                    }
                }
            }
            .font(.stokyBody)
            .foregroundStyle(Color.stokyDangerForeground)
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.stokyDanger, in: RoundedRectangle(cornerRadius: Metrics.badgeRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.badgeRadius).strokeBorder(Color.stokyDangerForeground, lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityFocused($focused)
            .onAppear { takeFocus() }
            .onChange(of: refusals) { takeFocus() }
        }
    }

    private func takeFocus() {
        // Coming back to the screen is not a new refusal.
        guard refusals != announced else { return }
        announced = refusals
        Task {
            // VoiceOver ignores focus on a view it has not been told about yet.
            try? await Task.sleep(for: .milliseconds(200))
            focused = true
        }
    }
}

/// What a query without data is doing. A screen draws its `PageHeader` first
/// and one of these under it, so loading does not move the header.
nonisolated enum LoadPhase {
    case loading
    /// No signal, and nothing cached for this screen.
    case nothingSaved
    case failed
}

/// A whole screen without its data (`RouteState`).
struct PageState: View {
    let phase: LoadPhase
    let onRetry: () -> Void

    var body: some View {
        content.announcing(phase)
    }

    @ViewBuilder private var content: some View {
        if let title = phase.title {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(title)
                    .font(.stokySectionTitle)
                    .foregroundStyle(Color.stokyHeading)
                    .accessibilityAddTraits(.isHeader)
                Text(Messages.text(phase == .failed ? "household.loadFailedBody" : "offline.nothingSavedBody"))
                    .font(.stokySmall)
                    .foregroundStyle(Color.stokyMutedForeground)
                Button(phase.retryLabel, action: onRetry)
                    .buttonStyle(.stoky())
                    .padding(.top, Spacing.s)
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(Color.stokyInput, lineWidth: 1)
            }
        } else {
            Skeletons(count: 5, height: 64, spacing: Spacing.l)
        }
    }
}

/// One section without its data (`SectionState`); the rest of the screen stands.
struct SectionState: View {
    let phase: LoadPhase
    let onRetry: () -> Void

    var body: some View {
        content.announcing(phase)
    }

    @ViewBuilder private var content: some View {
        if let title = phase.title {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(title).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
                Button(phase.retryLabel, action: onRetry)
                    .buttonStyle(.stoky(.outline, size: .small))
            }
        } else {
            Skeletons(count: 2, height: 48, spacing: Spacing.s)
        }
    }
}

private extension LoadPhase {
    /// Nil while loading.
    var title: String? {
        switch self {
        case .loading: nil
        case .nothingSaved: Messages.text("offline.nothingSavedTitle")
        case .failed: Messages.text("household.loadFailedTitle")
        }
    }

    var retryLabel: String {
        Messages.text(self == .failed ? "household.retry" : "offline.refresh")
    }
}

private extension View {
    /// Says when a load has given up; it happens where nobody is reading.
    func announcing(_ phase: LoadPhase) -> some View {
        onChange(of: phase) {
            if let title = phase.title { AccessibilityNotification.Announcement(title).post() }
        }
    }
}

private struct Skeletons: View {
    let count: Int
    let height: CGFloat
    let spacing: CGFloat

    @State private var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Metrics.badgeRadius).fill(Color.stokyMuted).frame(height: height)
            }
        }
        .opacity(dimmed ? 0.5 : 1)
        .animation(reduceMotion ? nil : Animation.easeInOut(duration: 1).repeatForever(autoreverses: true), value: dimmed)
        .onAppear { dimmed = !reduceMotion }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Messages.text("household.loading")))
    }
}

/// The box of the sync status (`src/components/offline/SyncStatus.tsx`): calm
/// for what is on its way, `urgent` for what needs a person. Whoever owns the
/// state announces its changes: a banner is drawn once per screen.
struct Banner<Content: View>: View {
    private let text: String
    private let urgent: Bool
    private let content: Content

    /// - Parameter content: a line per change with its buttons, and the
    ///   banner's own buttons.
    init(_ text: String, urgent: Bool = false, @ViewBuilder content: () -> Content = { EmptyView() }) {
        self.text = text
        self.urgent = urgent
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(text)
            content
        }
        .font(.stokySmall)
        .foregroundStyle(urgent ? Color.stokyWarnForeground : Color.stokyForeground)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(urgent ? Color.stokyWarn : Color.stokyCard, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.cardRadius)
                .strokeBorder(urgent ? Color.stokyWarnForeground : Color.stokyInput, lineWidth: 1)
        }
    }
}

/// How the snackbar looks (`src/components/ui/snackbar.tsx`); what queues and
/// times it is elsewhere. Announced when it appears, without taking focus.
struct SnackbarView: View {
    let message: String
    /// Something the person asked for did not happen.
    var isFailure = false
    /// Present while the change can still be taken back.
    var onUndo: (() -> Void)?
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
            : AnyLayout(HStackLayout(spacing: Spacing.l))
        HStack(spacing: Spacing.s) {
            if isFailure {
                GlyphImage(.alertTriangle).foregroundStyle(Color.stokySnackbarDanger)
            }
            layout {
                Text(message)
                    .foregroundStyle(isFailure ? Color.stokySnackbarDanger : Color.stokySnackbarForeground)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onUndo {
                    Button(action: onUndo) {
                        Text(Messages.text("snackbar.undo"))
                            .fontWeight(.medium)
                            .underline()
                            .foregroundStyle(Color.stokySnackbarAction)
                            .padding(.horizontal, Spacing.m)
                            .frame(minHeight: Metrics.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Button(action: onClose) {
                GlyphImage(.x)
                    .foregroundStyle(Color.stokySnackbarForeground)
                    .frame(minWidth: Metrics.minimumTarget, minHeight: Metrics.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(Messages.text("snackbar.dismiss")))
        }
        .font(.stokyBody)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .frame(maxWidth: 576)
        .background(Color.stokySnackbar, in: RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
        .onAppear {
            AccessibilityNotification.Announcement("\(Messages.text("snackbar.announcePrefix")). \(message)").post()
        }
    }
}
