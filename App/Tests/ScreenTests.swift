import StokyAPI
import StokyCore
import SwiftUI
import Testing
import UIKit
@testable import Stoky

/// Draws every screen as a person finds it, in the tabs and with what the
/// server answered (`contracts/`), and keeps a picture of each in `SCREENS_DIR`
/// when there is one. There is no baseline: a person looks at them.
@Suite(.serialized)
struct ScreenTests {
    nonisolated struct Screen: CustomTestStringConvertible {
        enum Place {
            /// Nobody is signed in: which server, or which person.
            case signIn(addressed: Bool)
            /// The password was right: the code, and a backup one refused for being empty.
            case signInCode(BearerSignIn.CodeKind)
            /// The first time, before the tabs.
            case startQuestion
            case tab(AppTab, [Route])
            case accountSheet
        }

        let name: String
        let place: Place
        /// Captures other than each procedure's own.
        let captures: [String: String]
        var testDescription: String { name }

        init(_ name: String, _ place: Place, captures: [String: String] = [:]) {
            self.name = name
            self.place = place
            self.captures = captures
        }

        private static let milk = "cfixture00000000000000007"

        static let all = [
            Screen("sign-in", .signIn(addressed: false)),
            Screen("sign-in-password", .signIn(addressed: true)),
            Screen("sign-in-code", .signInCode(.totp)),
            Screen("sign-in-backup-code", .signInCode(.backup)),
            Screen("start-question", .startQuestion),
            Screen("account", .accountSheet),

            Screen("dashboard", .tab(.dashboard, [])),
            Screen("kitchen", .tab(.dashboard, [.kitchen])),

            Screen("shopping", .tab(.shopping, [])),
            Screen("shopping-lists", .tab(.shopping, [.shoppingLists])),
            Screen("shopping-list", .tab(.shopping, [.shoppingList(id: "cfixture00000000000000033")])),
            Screen("prices", .tab(.shopping, [.prices])),
            Screen("price-history", .tab(.shopping, [.priceHistory(productId: milk)])),

            Screen("inventory", .tab(.inventory, [])),
            Screen("products", .tab(.inventory, [.products])),
            Screen("product", .tab(.inventory, [.product(id: milk)])),
            Screen("new-product", .tab(.inventory, [.newProduct()])),
            Screen("adjust-stock", .tab(.inventory, [.adjustStock(productId: milk)])),
            Screen("stock-history", .tab(.inventory, [.stockHistory(productId: milk)])),
            Screen("scan", .tab(.inventory, [.scan])),
            Screen("move-add", .tab(.inventory, [.moveStock(.add)])),
            Screen("move-consume", .tab(.inventory, [.moveStock(.consume)])),

            Screen("receipts", .tab(.receipts, [])),
            Screen("receipts-more", .tab(.receipts, []), captures: ["receipt.list": "receipt.list.page"]),
            Screen("upload-receipt", .tab(.receipts, [.uploadReceipt()])),
            Screen("review-receipt", .tab(.receipts, [.reviewReceipt(id: "cfixture00000000000000022")])),
            Screen("applied-receipt", .tab(.receipts, [.appliedReceipt(id: "cfixture00000000000000020")])),

            Screen("settings", .tab(.dashboard, [.settings])),
            Screen("people", .tab(.dashboard, [.people])),
            Screen("locations", .tab(.dashboard, [.locations])),
            Screen("stores", .tab(.dashboard, [.stores])),
            Screen("security", .tab(.dashboard, [.security])),
            Screen("unsaved-changes", .tab(.dashboard, [.unsavedChanges])),
            Screen("start-screen", .tab(.dashboard, [.startScreen])),
        ]
    }

    @Test(arguments: Screen.all)
    func draws(_ screen: Screen) async throws {
        let phone = TestPhone()
        phone.server.captures = screen.captures
        defer { phone.wipe() }
        let accounts = phone.launch()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: try await view(screen.place, phone, accounts))
        // Over the app itself, which is running behind.
        window.windowLevel = .alert
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        window.overrideUserInterfaceStyle = .light
        // Reading the answers and drawing them comes after the last question.
        try await settle(phone.server, quiet: .seconds(1))
        try keep(window, "\(screen.name)-light")
        window.overrideUserInterfaceStyle = .dark
        try await settle(phone.server)
        try keep(window, "\(screen.name)-dark")
        window.overrideUserInterfaceStyle = .light
        try await unroll(window, phone.server)
        try await keepWhole(window, "\(screen.name)-whole", phone.server)
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        try await unroll(window, phone.server)
        try await keepWhole(window, "\(screen.name)-largest", phone.server)

        #expect(phone.server.unanswered == [])
    }

    private func view(_ place: Screen.Place, _ phone: TestPhone, _ accounts: Accounts) async throws -> AnyView {
        switch place {
        case .signIn(addressed: false):
            return AnyView(RootView().environment(accounts).tint(Color.stokyPrimary))
        case .signIn(addressed: true):
            return AnyView(SignInScreen(await phone.addressed(accounts)).tint(Color.stokyPrimary))
        case .signInCode(let kind):
            phone.server.asksForCode = true
            let flow = await phone.addressed(accounts)
            flow.email = "paula@example.com"
            flow.password = "secret"
            await flow.signIn()
            flow.useCode(kind)
            #expect(flow.codeKind == kind)
            if kind == .backup { await flow.verifyCode() }
            return AnyView(SignInScreen(flow).tint(Color.stokyPrimary))
        case .startQuestion:
            _ = try await phone.signIn(accounts)
            return AnyView(RootView().environment(accounts).tint(Color.stokyPrimary))
        case .tab(let tab, let path):
            let session = try await phone.signIn(accounts)
            return AnyView(MainTabs(opensAt: tab, path: path)
                .environment(accounts).environment(session).environment(session.reads).tint(Color.stokyPrimary))
        case .accountSheet:
            let session = try await phone.signIn(accounts)
            return AnyView(Color.stokyBackground.ignoresSafeArea()
                .sheet(isPresented: .constant(true)) { AccountSheet { _ in } }
                .environment(accounts).environment(session).environment(session.reads).tint(Color.stokyPrimary))
        }
    }

    /// Until nothing has been asked of the server for a while: a screen asks
    /// again for what its first answers led to.
    private func settle(_ server: CapturedServer, quiet: Duration = .milliseconds(300)) async throws {
        try await Task.sleep(for: .milliseconds(100))
        let patience = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now - server.lastAsked < quiet, ContinuousClock.now < patience {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The window as tall as what it holds, to see below the fold.
    private func unroll(_ window: UIWindow, _ server: CapturedServer) async throws {
        try await settle(server)
        let screen = window.windowScene!.screen.bounds.height
        // Twice: a lazy column only guesses its length until it is drawn.
        for _ in 0..<2 {
            let hidden = scrollViews(in: window).map {
                $0.contentSize.height + $0.adjustedContentInset.top + $0.adjustedContentInset.bottom - $0.bounds.height
            }.max() ?? 0
            window.frame.size.height = min(max(screen, window.frame.height + hidden), Self.tallest)
            try await settle(server)
        }
        for scroll in scrollViews(in: window) { scroll.contentOffset.y = -scroll.adjustedContentInset.top }
        try await settle(server)
    }

    /// A texture is 8192 pixels at most, three to a point; past it nothing is drawn.
    private static let tallest: CGFloat = 2700

    /// What does not fit in the tallest window goes on in `name-2`, `name-3`.
    private func keepWhole(_ window: UIWindow, _ name: String, _ server: CapturedServer) async throws {
        try keep(window, name)
        guard let page = scrollViews(in: window).max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
        for part in 2...6 {
            let insets = page.adjustedContentInset
            let end = page.contentSize.height + insets.bottom - page.bounds.height
            guard page.contentOffset.y < end - 1 else { return }
            page.contentOffset.y = min(end, page.contentOffset.y + page.bounds.height - insets.top - insets.bottom)
            try await settle(server)
            try keep(window, "\(name)-\(part)")
        }
    }

    private func scrollViews(in view: UIView) -> [UIScrollView] {
        (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    private func keep(_ window: UIWindow, _ name: String) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        var drawn = false
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        #expect(drawn)
        #expect(try tones(image) > 8, "\(name) is blank")

        guard let directory = ProcessInfo.processInfo.environment["SCREENS_DIR"] else { return }
        let folder = URL(filePath: directory, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(image.pngData()).write(to: folder.appending(path: "\(name).png"))
    }

    /// How many greys there are between the bars, where the content is.
    private func tones(_ image: UIImage) throws -> Int {
        let side = 100
        var pixels = [UInt8](repeating: 0, count: side * side)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(try #require(image.cgImage), in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return Set(pixels[(side * side / 5)..<(side * side * 4 / 5)]).count
    }
}
