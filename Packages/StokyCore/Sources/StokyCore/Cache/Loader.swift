import Foundation
import Observation
import StokyAPI
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a screen, or a section of one, has nothing to show yet (`RouteState.tsx`).
public enum LoadPhase: Sendable {
    case loading
    /// No signal, and nothing kept for this screen.
    case nothingSaved
    case failed
}

/// How a read with a cursor goes on.
public struct Paging<Input: Sendable, Output: Sendable>: Sendable {
    /// The question that follows this answer. Nil when it was the last page.
    var next: @Sendable (Input, Output) -> Input?
    var append: @Sendable (inout Output, Output) -> Void
}

public extension Paging where Input == StockHistoryInput, Output == StockHistoryPage {
    static var stockHistory: Self {
        Paging { input, page in
            page.nextCursor.map { StockHistoryInput(productId: input.productId, cursor: $0, limit: input.limit) }
        } append: { shown, next in
            shown.entries += next.entries
            shown.nextCursor = next.nextCursor
        }
    }
}

public extension Paging where Input == ReceiptListInput, Output == ReceiptPage {
    static var receipts: Self {
        Paging { input, page in
            page.nextCursor.map { ReceiptListInput(limit: input.limit, cursor: $0) }
        } append: { shown, next in
            shown.items += next.items
            shown.nextCursor = next.nextCursor
        }
    }
}

/// One read of one screen, created by it and gone with it: what the device last
/// saw at once, then what the server says.
///
/// The screen says `.task(id: loader.trigger(cache)) { await loader.load(from: cache) }`
/// and nothing else: that runs on appearing, on coming back, when `input`
/// changes, and when the cache hears that the server changed or the app woke.
@MainActor
@Observable
public final class Loader<Input: TRPCInput, Output: Decodable & Sendable> {
    public private(set) var value: Output?
    /// When the server said so, for "Actualizado a las…".
    public private(set) var fetchedAt: Date?
    /// Set it to ask another question: a page, a search, an order.
    public var input: Input { didSet { inputChanged() } }

    private struct Fetch {
        let id: UUID
        /// False for one more page.
        let isWhole: Bool
        let mark: Int
        /// Not the screen's own task: pulling to refresh cancels that as soon as
        /// the screen redraws.
        let task: Task<Void, Never>
    }
    private var fetch: Fetch?
    private var error: (any Error)?
    private var key: String
    /// `value` answers the input before this one.
    private var isPrevious = false

    @ObservationIgnored private var cache: ReadCache?
    @ObservationIgnored private var pages = 1
    @ObservationIgnored private let procedure: Procedure<Input, Output>
    @ObservationIgnored private let paging: Paging<Input, Output>?
    @ObservationIgnored private let keepsPrevious: Bool

    /// - Parameter keepsPrevious: the web's `keepPreviousData`, for a search that
    ///   asks as it is typed: the last answer stays until the next arrives.
    public init(_ procedure: Procedure<Input, Output>, _ input: Input,
                paging: Paging<Input, Output>? = nil, keepsPrevious: Bool = false) {
        self.procedure = procedure
        self.input = input
        self.paging = paging
        self.keepsPrevious = keepsPrevious
        key = Self.key(procedure, input)
    }

    public convenience init(_ procedure: Procedure<NoInput, Output>) where Input == NoInput {
        self.init(procedure, NoInput())
    }

    // MARK: What the screen draws

    /// What to draw while `value` is nil.
    public var phase: LoadPhase {
        guard fetch == nil, let error else { return .loading }
        return Classify.outcome(of: error, path: procedure.path) == .noAnswer ? .nothingSaved : .failed
    }

    /// `value` stands and is older than it should be: the last try failed.
    public var couldNotRefresh: Bool { value != nil && error != nil }

    /// The server says there is no such thing, or it is another household's.
    public var isNotFound: Bool {
        if case TRPCClientError.server(let verdict)? = error { return verdict.code == "NOT_FOUND" }
        return false
    }

    public var isFetching: Bool { fetch != nil }
    public var isLoadingMore: Bool { fetch?.isWhole == false }
    public var hasMore: Bool { nextInput != nil }

    // MARK: Asking

    public struct Trigger: Hashable, Sendable {
        var key: String
        var revision: Int
    }

    public func trigger(_ cache: ReadCache) -> Trigger { Trigger(key: key, revision: cache.revision) }

    /// Asks the server unless what the cache holds is fresh.
    public func load(from cache: ReadCache) async {
        self.cache = cache
        showNewer()
        if error == nil, cache.isFresh(key) { return }
        await refresh()
    }

    /// Asks the server: pulled down, or the button of `PageState`.
    public func refresh() async {
        // One asked before the server changed cannot answer for it.
        if let fetch, fetch.isWhole, fetch.mark == cache?.mark { return await fetch.task.value }
        await run(after: nil)
    }

    public func loadMore() async {
        if let fetch {
            await fetch.task.value
            if !fetch.isWhole { return }
        }
        guard fetch == nil, nextInput != nil, let value else { return }
        pages += 1
        await run(after: value)
    }

    private var nextInput: Input? {
        guard let value, !isPrevious else { return nil }
        return paging?.next(input, value)
    }

    private func inputChanged() {
        let key = Self.key(procedure, input)
        guard key != self.key else { return }
        self.key = key
        fetch?.task.cancel()
        fetch = nil
        error = nil
        pages = 1
        isPrevious = keepsPrevious && value != nil
        if !isPrevious {
            value = nil
            fetchedAt = nil
        }
        showNewer()
    }

    /// Takes what the cache holds when it is newer than what is on screen.
    private func showNewer() {
        guard let saved = cache?.entry(key, as: Output.self) else { return }
        if !isPrevious, let fetchedAt, saved.fetchedAt <= fetchedAt { return }
        value = saved.value
        fetchedAt = saved.fetchedAt
        isPrevious = false
        error = nil
        pages = 1
    }

    /// Every page there was, from the first; or only the one after `shown`.
    private func run(after shown: Output?) async {
        guard let cache else { return }
        fetch?.task.cancel()
        let id = UUID()
        let (key, input, mark, wanted) = (key, input, cache.mark, pages)
        let task = Task {
            do {
                if shown == nil, value == nil || isPrevious {
                    await cache.restore(procedure, key)
                    // The screen has moved on, here and below.
                    guard fetch?.id == id else { return }
                    showNewer()
                }

                let first = shown == nil ? try await ask(input, cache) : nil
                var (whole, count) = (shown ?? first!.value, shown == nil ? 1 : wanted - 1)
                while count < wanted, let next = paging?.next(input, whole) {
                    paging?.append(&whole, try await ask(next, cache).value)
                    count += 1
                }

                guard fetch?.id == id else { return }
                fetch = nil
                value = whole
                error = nil
                isPrevious = false
                pages = count
                if let first {
                    let now = cache.now()
                    fetchedAt = now
                    cache.remember(first.value, key, fetchedAt: now, mark: mark)
                    await cache.persist(first.payload, path: procedure.path, key, fetchedAt: now)
                }
            } catch {
                guard fetch?.id == id else { return }
                fetch = nil
                self.error = error
                if shown != nil { pages -= 1 }
                if isPrevious {
                    value = nil
                    fetchedAt = nil
                    isPrevious = false
                }
                cache.report(error)
            }
        }
        fetch = Fetch(id: id, isWhole: shown == nil, mark: mark, task: task)
        await task.value
    }

    /// Twice more when it may have been bad luck (`retry` in `client.tsx`).
    private func ask(_ input: Input, _ cache: ReadCache) async throws -> (payload: JSONValue, value: Output) {
        var tries = 0
        while true {
            do {
                let payload = try await cache.client.payload(procedure, input)
                return (payload, try await Self.decode(payload, procedure))
            } catch {
                guard tries < 2, Self.mayPass(error), !Task.isCancelled else { throw error }
                await cache.pause(pow(2, Double(tries)))
                tries += 1
            }
        }
    }

    /// Away from the main actor, for the same reason as `ReadFiles`.
    @concurrent
    private nonisolated static func decode(_ payload: JSONValue, _ procedure: Procedure<Input, Output>) async throws -> Output {
        try procedure.decode(payload)
    }

    /// Not after a refusal, nor when there is no signal, which the web does not
    /// even try. Nor after a minute without an answer: it would be three.
    private static func mayPass(_ error: any Error) -> Bool {
        switch error {
        case TRPCClientError.server(let verdict): verdict.httpStatus >= 500
        case TRPCClientError.decoding: false
        case let error as URLError:
            ![.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .timedOut].contains(error.code)
        default: true
        }
    }

    private static func key(_ procedure: Procedure<Input, Output>, _ input: Input) -> String {
        // An input that cannot be written has no answer to keep; asking says why.
        (try? procedure.cacheKey(input)) ?? UUID().uuidString
    }
}
