import Foundation
import Testing
import StokyAPI
@testable import StokyCore

@MainActor
struct SessionNoticesTests {
    private let clock = HandClock()
    private let notices: Notices

    init() { notices = Notices(timing: clock.timing) }

    private var shown: [String] { notices.visible.map(\.phrase.key) }

    private func hold(_ key: String, for seconds: TimeInterval = 10, cancel: @escaping @MainActor () -> Bool = { true }) {
        notices.held(.web(key), UUID(), for: seconds, cancel: cancel)
    }

    @Test(arguments: [(.default, 6, 10), (.long, 15, 30), (.forever, nil, 60)] as [(SnackbarDuration, Double?, Double)])
    func thePreferenceDecidesHowLong(duration: SnackbarDuration, confirmation: Double?, hold: Double) async {
        #expect(duration.undoHold == hold)
        notices.duration = duration
        notices.done(.web("a"))
        await clock.advance((confirmation ?? 100_000) - 1)
        #expect(shown == ["a"])
        await clock.advance(1)
        #expect(shown == (confirmation == nil ? ["a"] : []))
    }

    @Test func undosStandTogetherEachWithItsOwnTime() async {
        hold("a")
        await clock.advance(4)
        hold("b")
        #expect(shown == ["a", "b"])
        await clock.advance(6)
        #expect(shown == ["b"])
        await clock.advance(4)
        #expect(shown == [])
    }

    @Test func aFourthUndoTakesThePlaceOfTheOldest() {
        for key in ["a", "b", "c", "d"] { hold(key) }
        #expect(shown == ["b", "c", "d"])
    }

    /// It has all its time once it is seen, not from when it was said.
    @Test func aConfirmationWaitsBehindTheUndos() async {
        hold("a")
        notices.done(.web("saved"))
        #expect(shown == ["a"])
        await clock.advance(10)
        #expect(shown == ["saved"])
        await clock.advance(5)
        #expect(shown == ["saved"])
        await clock.advance(1)
        #expect(shown == [])
    }

    /// Covered by an undo, it starts over when it is seen again.
    @Test func aConfirmationThatWasCoveredHasItsTimeAgain() async {
        notices.done(.web("saved"))
        await clock.advance(4)
        hold("a")
        await clock.advance(10)
        #expect(shown == ["saved"])
        await clock.advance(5)
        #expect(shown == ["saved"])
        await clock.advance(1)
        #expect(shown == [])
    }

    @Test func whatAnAlarmRingsForMaySetItAgain() async {
        let alarm = Alarm(clock.timing)
        var rings: [Bool] = []
        alarm.set(in: 1) {
            alarm.set(in: 1) { rings.append(Task.isCancelled) }
            rings.append(Task.isCancelled)
        }
        await clock.advance(1)
        await clock.advance(1)
        #expect(rings == [false, false])
        #expect(!alarm.isSet)
    }

    @Test func aConfirmationReplacesAnotherAndNeverAFailure() async throws {
        notices.done(.web("one"))
        notices.done(.web("two"))
        #expect(shown == ["two"])
        notices.failed(.web("broken"))
        notices.done(.web("three"))
        #expect(shown == ["broken"])
        await clock.advance(100_000)
        #expect(shown == ["broken"])
        notices.dismiss(try #require(notices.visible.first).id)
        #expect(shown == ["three"])
    }

    @Test func anUndoAboutToEndIsNotOffered() {
        hold("a", for: 1.9)
        #expect(shown == ["a"])
        #expect(notices.visible.first?.canUndo == false)
    }

    @Test func undoingCancelsAndClosesOnce() throws {
        var cancelled = 0
        hold("a") { cancelled += 1; return true }
        let id = try #require(notices.visible.first).id
        notices.undo(id)
        notices.undo(id)
        #expect(cancelled == 1)
        #expect(shown == [])
    }

    @Test func tooLateIsSaidAsAFailure() throws {
        hold("a") { false }
        notices.undo(try #require(notices.visible.first).id)
        #expect(shown == ["snackbar.undoTooLate"])
        #expect(notices.visible.first?.isFailure == true)
    }

    @Test func anInverseRunsAndLastsFifteenSeconds() async throws {
        var reversed = 0
        notices.done(.web("moved")) { reversed += 1 }
        await clock.advance(14)
        #expect(notices.visible.first?.canUndo == true)
        await clock.advance(1)
        #expect(shown == [])

        notices.done(.web("moved")) { reversed += 1 }
        notices.undo(try #require(notices.visible.first).id)
        await settle()
        #expect(reversed == 1)
    }

    @Test func underVoiceOverAnUndoIsNotTakenAway() async {
        notices.isVoiceOverRunning = true
        notices.done(.web("moved")) {}
        await clock.advance(100_000)
        #expect(notices.visible.first?.canUndo == true)
    }

    /// The hold cannot be longer than it is, but the sentence stays to be heard.
    @Test func underVoiceOverAHoldThatEndsLeavesItsSentence() async {
        notices.isVoiceOverRunning = true
        hold("a")
        await clock.advance(10)
        #expect(shown == ["a"])
        #expect(notices.visible.first?.canUndo == false)
        await clock.advance(6)
        #expect(shown == [])
    }

    @Test func oneTimerWhateverIsShown() async {
        for key in ["a", "b", "c"] { hold(key) }
        notices.done(.web("d"))
        await settle()
        #expect(clock.waits == [10])
    }
}
