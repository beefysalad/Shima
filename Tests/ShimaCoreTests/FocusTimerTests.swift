import Foundation
import Testing
@testable import ShimaCore

@MainActor
@Suite struct FocusTimerTests {
    private final class Clock { var now = Date(timeIntervalSince1970: 10_000) }

    private func make(_ settings: FocusTimerSettings = FocusTimerSettings()) -> (FocusTimer, Clock) {
        let clock = Clock()
        return (FocusTimer(settings: settings, now: { clock.now }), clock)
    }

    @Test func settingsClampAndGiveDurations() {
        let s = FocusTimerSettings(focusMinutes: 1, shortBreakMinutes: 99, longBreakMinutes: 1, sessionsBeforeLongBreak: 1)
        #expect(s.focusMinutes == 5 && s.shortBreakMinutes == 15 && s.longBreakMinutes == 5 && s.sessionsBeforeLongBreak == 3)
        #expect(s.duration(for: .focus) == 300 && s.duration(for: .shortBreak) == 900 && s.duration(for: .longBreak) == 300)
        #expect(FocusPhase.allCases.map(\.title) == ["Focus", "Short break", "Long break"])
        #expect(!FocusPhase.focus.isBreak && FocusPhase.longBreak.isBreak)
    }

    @Test func runsPausesAndResumesByDeadline() {
        let (timer, clock) = make()
        #expect(timer.status == .ready && timer.remaining == 1500 && timer.progress == 0)
        timer.start()
        timer.start() // already running: ignored
        clock.now += 600
        #expect(timer.remaining == 900 && timer.progress == 0.4)
        timer.pause()
        timer.pause()
        clock.now += 9_999
        #expect(timer.status == .paused && timer.remaining == 900)
        timer.start()
        clock.now += 100
        #expect(timer.remaining == 800 && timer.update() == nil)
        timer.reset()
        #expect(timer.status == .ready && timer.remaining == 1500 && timer.deadline == nil)
        #expect(timer.accessibilitySummary == "Focus, 25:00 left" && timer.statusWord == "ready")
    }

    @Test func completionIsReportedOnceEvenWhenLate() {
        let (timer, clock) = make()
        #expect(timer.update() == nil)
        timer.start()
        clock.now += 1500 + 3_000 // slept through the deadline
        #expect(timer.remaining == 0 && timer.statusWord == "remaining")
        let done = timer.update()
        #expect(done == FocusPhaseCompletion(finished: .focus, next: .shortBreak, completedFocusSessions: 1))
        #expect(timer.update() == nil && timer.status == .ready && timer.phase == .shortBreak && timer.lastCompletion == done)
        timer.start()
        #expect(timer.lastCompletion == nil)
    }

    @Test func skipDoesNotCountAnUnfinishedFocus() {
        let (timer, _) = make()
        let skipped = timer.skip()
        #expect(skipped.completedFocusSessions == 0 && skipped.next == .shortBreak)
        #expect(timer.phase == .shortBreak && timer.completedFocusSessions == 0)
        #expect(timer.skip().next == .focus && timer.phase == .focus)
    }

    @Test func longBreakResetsTheCountAndCycleResets() {
        let (timer, clock) = make(FocusTimerSettings(sessionsBeforeLongBreak: 3))
        for _ in 0..<3 {
            timer.start(); clock.now += 1500; timer.update()
            if timer.phase != .longBreak { timer.start(); clock.now += 300; timer.update() }
        }
        #expect(timer.phase == .longBreak && timer.completedFocusSessions == 3)
        timer.start(); clock.now += 900; let done = timer.update()
        #expect(done?.finished == .longBreak && done?.completedFocusSessions == 0 && timer.phase == .focus)
        timer.skip()
        timer.resetCycle()
        #expect(timer.phase == .focus && timer.completedFocusSessions == 0 && timer.status == .ready)
        timer.updateSettings(FocusTimerSettings(focusMinutes: 50))
        timer.start(); timer.resetCurrentPhase()
        #expect(timer.status == .ready && timer.duration == 3000)
    }

    @Test func presentationCoversEveryPhaseAndStatus() {
        let (timer, _) = make()
        #expect(timer.caption == "session 1 of 4")
        timer.skip()
        #expect(timer.phase == .shortBreak && timer.caption == "stretch, drink water" && timer.nextLine == "Next: focus 1 of 4")
        timer.resetCycle()
        timer.start()
        #expect(timer.statusWord == "remaining")
        timer.pause()
        #expect(timer.statusWord == "paused")
        let long = FocusTimer(settings: FocusTimerSettings(sessionsBeforeLongBreak: 3))
        for _ in 0..<2 { long.skip(); long.skip() }
        #expect(long.upcomingPhase == .shortBreak)
    }

    @Test func tabRectsFollowSectionOrder() {
        #expect(NowPlayingLayout.tabRect(.focus).minX == 12 + 5 * NowPlayingLayout.headerPitch)
        #expect(SettingsLayout.navigation(.focus).minY > SettingsLayout.navigation(.email).minY)
        #expect(SettingsLayout.center(SettingsLayout.navigation(.about)).y > 0)
        #expect(SettingsLayout.equalizerClick(.off).x > SettingsLayout.equalizerClick(.animated).x)
    }
}
