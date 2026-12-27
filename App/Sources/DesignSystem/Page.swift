import Combine
import SwiftUI

/// How wide a screen's column may get on a tablet, by kind (`PageShell`).
enum PageWidth: CGFloat {
    case form = 672
    case detail = 768
    /// Inicio, the kitchen.
    case screen = 1024
    case index = 1152
}

private let pageTop = "page-top"

/// What every screen puts its content in: a scrolling column on `background`
/// with the web's paddings, under an empty navigation bar. The content starts
/// with the sync banner and a `PageHeader`, whatever state the data is in.
struct PageScaffold<Content: View>: View {
    private let title: String
    private let width: PageWidth
    private let refusals: Int?
    private let primaryAction: PrimaryAction?
    private let onRefresh: (@MainActor () async -> Void)?
    private let content: Content

    @State private var keyboardUp = false

    /// - Parameters:
    ///   - title: names the screen for the system (the back menu); it is not drawn.
    ///   - refusals: for a form, the count its `FormErrorSummary` also takes.
    ///     Each new refusal brings the top of the page back into view.
    init(
        title: String,
        width: PageWidth = .index,
        refusals: Int? = nil,
        primaryAction: PrimaryAction? = nil,
        onRefresh: (@MainActor () async -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.width = width
        self.refusals = refusals
        self.primaryAction = primaryAction
        self.onRefresh = onRefresh
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onChange(of: refusals) { proxy.scrollTo(pageTop, anchor: .top) }
                .environment(\.revealInPage, { id in proxy.scrollTo(id, anchor: .top) })
        }
        .scrollDismissesKeyboard(.interactively)
        // Hard is a white band at rest, and there is nothing in the top bar to read.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        // Under the keyboard too: its corners show what is behind.
        .background { Color.stokyBackground.ignoresSafeArea() }
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
            if let primaryAction, !keyboardUp { primaryAction }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
    }

    @ViewBuilder private var page: some View {
        if let onRefresh {
            scroll.refreshable { await onRefresh() }
        } else {
            scroll
        }
    }

    private var scroll: some View {
        ScrollView {
            column
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.l)
                .padding(.bottom, Spacing.xl)
                .frame(maxWidth: width.rawValue, alignment: .leading)
                .frame(maxWidth: .infinity)
                .id(pageTop)
        }
    }

    /// A form is not lazy: its error summary has to exist to take the focus
    /// while the submit button at the foot is what is on screen.
    @ViewBuilder private var column: some View {
        if refusals == nil {
            LazyVStack(alignment: .leading, spacing: Spacing.l) { content }
        } else {
            VStack(alignment: .leading, spacing: Spacing.l) { content }
        }
    }
}

/// The top of every screen (`src/components/ui/page-header.tsx`): the only
/// H1, a sentence, the section's two views, the secondary buttons. The way
/// back is the navigation bar's and the primary action is `PageScaffold`'s.
struct PageHeader<Views: View, Actions: View>: View {
    private let title: String
    private let intro: String?
    private let density: Density
    private let views: Views
    private let actions: Actions

    /// - Parameter actions: buttons styled with `fullWidth: true`; they share
    ///   the row, or take one each when they do not fit.
    init(
        title: String,
        intro: String? = nil,
        density: Density = .default,
        @ViewBuilder views: () -> Views = { EmptyView() },
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.intro = intro
        self.density = density
        self.views = views()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(title)
                    .font(density.pageTitle)
                    .foregroundStyle(Color.stokyHeading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHeading(.h1)
                if let intro {
                    Text(intro).font(.stokyBody).foregroundStyle(Color.stokyMutedForeground)
                }
            }
            if Views.self != EmptyView.self { views }
            if Actions.self != EmptyView.self { FlowLayout(stretch: true) { actions } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, Spacing.s)
    }
}

/// One option of a `ViewSwitch`, `RadioGroup` or `MenuPicker`.
nonisolated struct Choice<Value: Hashable> {
    let value: Value
    let title: String
    /// What it means, for the cards of a `RadioGroup`.
    let detail: String?

    init(_ value: Value, _ title: String, detail: String? = nil) {
        self.value = value
        self.title = title
        self.detail = detail
    }
}

/// The two views of a section, side by side under its title
/// (`src/components/ui/view-switch.tsx`).
struct ViewSwitch<Value: Hashable>: View {
    /// Which section these are views of: `navigation.viewsOf`.
    let label: String
    let choices: [Choice<Value>]
    @Binding var selection: Value

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(choices, id: \.value) { choice in
                half(choice)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .bottom) { Color.stokyBorder.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }

    private func half(_ choice: Choice<Value>) -> some View {
        let current = choice.value == selection
        return Button {
            selection = choice.value
        } label: {
            Text(choice.title)
                .font(current ? Font.body.bold() : Font.stokyBody)
                .foregroundStyle(current ? Color.stokyPrimary : Color.stokyMutedForeground)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
                .frame(maxWidth: .infinity, minHeight: Metrics.minimumTarget, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    (current ? Color.stokyPrimary : Color.clear).frame(height: 4)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// A titled part of a screen (`src/components/ui/section.tsx`), with what
/// sits opposite its heading: a count, a link to the rest.
struct PageSection<Content: View, Aside: View>: View {
    private let title: String
    private let content: Content
    private let aside: Aside

    init(
        title: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder aside: () -> Aside = { EmptyView() }
    ) {
        self.title = title
        self.content = content()
        self.aside = aside()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    heading
                    Spacer(minLength: 0)
                    aside
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    heading
                    aside
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        Text(title)
            .font(.stokySectionTitle)
            .foregroundStyle(Color.stokyHeading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHeading(.h2)
    }
}

/// A screen's one primary action (`src/components/ui/primary-action.tsx`),
/// given to `PageScaffold`, which pins it above the tab bar. Solid, not
/// glass: its contrast is audited on `primary`.
struct PrimaryAction: View {
    let title: String
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.s) {
                GlyphImage(.plus, size: 24)
                Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
            }
            .foregroundStyle(Color.stokyPrimaryForeground)
            .padding(.horizontal, 20)
            .padding(.vertical, Spacing.s)
            .frame(minHeight: Metrics.largeTarget)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? CGFloat.infinity : nil)
            .background(Color.stokyPrimary, in: RoundedRectangle(cornerRadius: Metrics.primaryActionRadius))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
    }
}

/// "Página 2 de 7" between its two steps (`src/components/ui/pagination.tsx`).
/// Draws nothing for a single page.
struct Pagination: View {
    let page: Int
    let pageCount: Int
    let onChange: (Int) -> Void

    var body: some View {
        if pageCount > 1 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    previous
                    Spacer(minLength: 0)
                    status
                    Spacer(minLength: 0)
                    next
                }
                VStack(spacing: Spacing.m) {
                    previous
                    status
                    next
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing.s)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(Messages.text("inventory.pagerLabel")))
        }
    }

    private var previous: some View { step(Messages.text("common.previous"), to: page - 1) }
    private var next: some View { step(Messages.text("common.next"), to: page + 1) }
    private var status: some View {
        Text(Messages.text("inventory.pageStatus", ["page": page, "pages": pageCount]))
            .font(.stokyBody)
            .foregroundStyle(Color.stokyMutedForeground)
    }

    /// Keeps its place when there is nowhere to go, so the other step does
    /// not slide under the thumb.
    private func step(_ title: String, to target: Int) -> some View {
        let exists = (1...pageCount).contains(target)
        return Button(title) { onChange(target) }
            .buttonStyle(.stoky(.outline, size: .small))
            .opacity(exists ? 1 : 0)
            .disabled(!exists)
            .accessibilityHidden(!exists)
    }
}

/// A person, as their initials (`src/components/ui/avatar.tsx`). Decoration:
/// the control around it says whose account it is.
struct Avatar: View {
    let name: String
    var email = ""

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 40

    var body: some View {
        Text(Self.initials(name: name, email: email))
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.stokyPrimaryForeground)
            .frame(width: side, height: side)
            .background(Color.stokyPrimary, in: Circle())
            .accessibilityHidden(true)
    }

    nonisolated static func initials(name: String, email: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace).prefix(2)
        let source = words.isEmpty ? [email.trimmingCharacters(in: .whitespaces)[...]] : Array(words)
        return source.compactMap(\.first).map { String($0) }.joined().localizedUppercase
    }
}
