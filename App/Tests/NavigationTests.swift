import Testing
@testable import Stoky

@MainActor
struct NavigationTests {
    @Test func aDoubleTapOpensOnce() {
        let navigator = Navigator(root: .inventory())
        navigator.push(.product(id: "a"))
        navigator.push(.product(id: "a"))
        #expect(navigator.path == [.product(id: "a")])
        navigator.push(.product(id: "b"))
        #expect(navigator.path == [.product(id: "a"), .product(id: "b")])
    }

    @Test func replacingSkipsTheOneReplacedOnTheWayBack() {
        let navigator = Navigator(root: .receipts, path: [.uploadReceipt()])
        navigator.replace(.uploadReceipt(), with: .reviewReceipt(id: "r"))
        #expect(navigator.path == [.reviewReceipt(id: "r")])
        #expect(navigator.root == .receipts)
    }

    /// The receipt finished being sent when the person was already elsewhere.
    @Test func replacingAScreenThatWasLeftDoesNothing() {
        let navigator = Navigator(root: .receipts, path: [.uploadReceipt(), .products])
        navigator.replace(.uploadReceipt(), with: .reviewReceipt(id: "r"))
        navigator.replace(.receipts, with: .prices)
        #expect(navigator.path == [.uploadReceipt(), .products])
        #expect(navigator.root == .receipts)
    }

    @Test func aViewOfASectionReplacesItsRoot() {
        let navigator = Navigator(root: .inventory())
        navigator.replace(.inventory(), with: .products)
        #expect(navigator.root == .products)
        #expect(navigator.path.isEmpty)
    }
}
