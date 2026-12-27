import Foundation
import Observation
import StokyAPI

/// `stoky/src/lib/snackbar-duration.ts`.
extension SnackbarDuration {
    /// How long a confirmation stays. Nil: until it is dismissed.
    var confirmation: TimeInterval? {
        switch self {
        case .default: 6
        case .long: 15
        case .forever: nil
        }
    }

    /// How long a queued change waits for its undo. Never for ever: it holds
    /// back every change behind it.
    var undoHold: TimeInterval {
        switch self {
        case .default: 10
        case .long: 30
        case .forever: 60
        }
    }
}

/// What the snackbar says and for how long: `stoky/src/components/ui/snackbar.tsx`.
@MainActor
@Observable
public final class Notices {
    public struct Notice: Identifiable {
        enum Kind {
            case done
            case failure
            /// The change has not been sent. The offer ends when its hold does,
            /// whoever is reading; `cancel` is false when it was too late.
            case held(TimeInterval, change: UUID, cancel: @MainActor () -> Bool)
            /// It has happened, and another action takes it back.
            case inverse(TimeInterval, reverse: @MainActor () async -> Void)
        }

        public let id: Int
        public let phrase: Phrase
        fileprivate(set) var kind: Kind
        /// Set while it is on screen.
        fileprivate var ends: Date?

        public var canUndo: Bool {
            switch kind {
            case .held, .inverse: true
            case .done, .failure: false
            }
        }

        public var isFailure: Bool {
            if case .failure = kind { true } else { false }
        }
    }

    /// Below this the button would stop working before it could be pressed.
    private static let shortestUndo: TimeInterval = 2
    private static let mostUndos = 3

    /// The ones that can be undone first, then failures, then a confirmation.
    private var notices: [Notice] = []
    /// VoiceOver takes longer to reach a button than any preference allows for.
    @ObservationIgnored public var isVoiceOverRunning = false
    @ObservationIgnored var duration = SnackbarDuration.default
    @ObservationIgnored private var lastID = 0
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let alarm: Alarm

    init(timing: Timing) {
        self.timing = timing
        alarm = Alarm(timing)
    }

    /// Every live undo or, when there is none, the first of the others.
    public var visible: [Notice] {
        let undos = notices.filter(\.canUndo)
        return undos.isEmpty ? Array(notices.prefix(1)) : undos
    }

    // MARK: Saying

    /// It is done and there is nothing to undo.
    public func done(_ phrase: Phrase) { show(phrase, .done) }

    /// What was asked for did not happen. Stays until it is dismissed.
    public func failed(_ phrase: Phrase) { show(phrase, .failure) }

    /// It is done, and `reverse` takes it back by doing something else.
    public func done(_ phrase: Phrase, for seconds: TimeInterval = 15, undo reverse: @escaping @MainActor () async -> Void) {
        show(phrase, .inverse(seconds, reverse: reverse))
    }

    func held(_ phrase: Phrase, _ change: UUID, for seconds: TimeInterval, cancel: @escaping @MainActor () -> Bool) {
        show(phrase, seconds < Self.shortestUndo ? .done : .held(seconds, change: change, cancel: cancel))
    }

    /// The change was taken back some other way, and its undo would say it is
    /// too late.
    func withdraw(_ change: UUID) {
        notices.removeAll { if case .held(_, change, _) = $0.kind { true } else { false } }
        schedule()
    }

    private func show(_ phrase: Phrase, _ kind: Notice.Kind) {
        lastID += 1
        add(Notice(id: lastID, phrase: phrase, kind: kind))
        schedule()
    }

    private func add(_ notice: Notice) {
        let undos = notices.filter(\.canUndo)
        let others = notices.filter { !$0.canUndo }
        // The oldest undo makes room, being the nearest to its end. A
        // confirmation replaces another, never a failure or an undo.
        notices = notice.canUndo
            ? (undos + [notice]).suffix(Self.mostUndos) + others
            : undos + others.filter(\.isFailure) + [notice]
    }

    // MARK: Answering

    public func undo(_ id: Notice.ID) {
        guard let notice = notices.first(where: { $0.id == id }) else { return }
        dismiss(id)
        switch notice.kind {
        case .held(_, _, let cancel): if !cancel() { failed(.web("snackbar.undoTooLate")) }
        case .inverse(_, let reverse): Task { await reverse() }
        case .done, .failure: break
        }
    }

    public func dismiss(_ id: Notice.ID) {
        notices.removeAll { $0.id == id }
        schedule()
    }

    // MARK: Timing

    /// Nil: until it is dismissed.
    private func life(of notice: Notice) -> TimeInterval? {
        switch notice.kind {
        case .done: duration.confirmation
        case .failure: nil
        case .held(let seconds, _, _): seconds
        case .inverse(let seconds, _): isVoiceOverRunning ? nil : seconds
        }
    }

    /// The clock of each runs only while it is on screen.
    private func schedule() {
        let onScreen = Set(visible.map(\.id))
        for index in notices.indices {
            if !onScreen.contains(notices[index].id) {
                notices[index].ends = nil
            } else if notices[index].ends == nil {
                notices[index].ends = life(of: notices[index]).map { timing.now() + $0 }
            }
        }
        guard let next = notices.compactMap(\.ends).min() else { return alarm.cancel() }
        // Those due by then, not by a clock that may have been put back.
        alarm.set(in: max(0, next.timeIntervalSince(timing.now()))) { [weak self] in self?.end(by: next) }
    }

    private func end(by instant: Date) {
        for var notice in notices where notice.ends.map({ $0 <= instant }) == true {
            notices.removeAll { $0.id == notice.id }
            // The undo is over but the sentence may be half read.
            if isVoiceOverRunning, notice.canUndo {
                notice.kind = .done
                notice.ends = nil
                add(notice)
            }
        }
        schedule()
    }
}
