import Foundation
import Testing
@testable import ShimaCore

@MainActor
@Suite struct FocusPresentationTests {
    @Test func clockRoundsUpAndNeverGoesNegative() {
        #expect(FocusText.clock(1500) == "25:00")
        #expect(FocusText.clock(0.2) == "00:01")
        #expect(FocusText.clock(59.01) == "01:00")
        #expect(FocusText.clock(-4) == "00:00")
    }

    @Test func nextLineFollowsTheCycle() {
        var now = Date(timeIntervalSince1970: 0)
        let timer = FocusTimer(now: { now })
        #expect(timer.nextLine == "Next: short break, 5 min")
        #expect(timer.caption == "session 1 of 4")
        for _ in 0..<3 {
            timer.start(); now = now.addingTimeInterval(1500); timer.update()
            timer.start(); now = now.addingTimeInterval(300); timer.update()
        }
        #expect(timer.completedFocusSessions == 3)
        #expect(timer.nextLine == "Next: long break, 15 min")
        timer.start(); now = now.addingTimeInterval(1500)
        let done = timer.update()
        #expect(done?.next == .longBreak)
        #expect(timer.nextLine == "Next: focus 1 of 4")
        #expect(timer.dotsLabel == "4 of 4 until a long break")
    }

    @Test func activeMeansRunningOrPaused() {
        let timer = FocusTimer()
        #expect(!timer.isActive)
        timer.start(); #expect(timer.isActive && timer.mainButtonTitle == "Pause")
        timer.pause(); #expect(timer.isActive && timer.mainButtonTitle == "Resume")
        timer.reset(); #expect(!timer.isActive && timer.mainButtonTitle == "Start")
    }

    @Test func completionPlansFollowTheMockup() {
        let settings = FocusTimerSettings()
        let focusDone = FocusPhaseCompletion(finished: .focus, next: .shortBreak, completedFocusSessions: 1)
        let plan = FocusCompletionPolicy.plan(for: focusDone, settings: settings, late: 0, island: .collapsed)
        #expect(plan.message == FocusPeek(title: "Focus done", subtitle: "Take 5 min", resting: true))
        #expect(plan.showPeek && plan.playSound && !plan.showStatusLine)

        let long = FocusPhaseCompletion(finished: .focus, next: .longBreak, completedFocusSessions: 4)
        #expect(FocusCompletionPolicy.plan(for: long, settings: settings, late: 0, island: .collapsed).message.subtitle == "Take 15 min · long break")

        let breakOver = FocusPhaseCompletion(finished: .shortBreak, next: .focus, completedFocusSessions: 1)
        #expect(FocusCompletionPolicy.plan(for: breakOver, settings: settings, late: 0, island: .collapsed).message
                == FocusPeek(title: "Break over", subtitle: "Ready for focus 2 of 4", resting: false))
        let afterLong = FocusPhaseCompletion(finished: .longBreak, next: .focus, completedFocusSessions: 0)
        #expect(FocusCompletionPolicy.plan(for: afterLong, settings: settings, late: 0, island: .collapsed).message.subtitle == "Ready for focus 1 of 4")
    }

    @Test func openIslandGetsAStatusLineAndSoundFollowsTheSetting() {
        let done = FocusPhaseCompletion(finished: .focus, next: .shortBreak, completedFocusSessions: 1)
        for mode in [IslandMode.expanded, .peek] {
            let plan = FocusCompletionPolicy.plan(for: done, settings: FocusTimerSettings(), late: 0, island: mode)
            #expect(plan.showStatusLine && plan.playSound)
        }
        let silent = FocusTimerSettings(playCompletionSound: false)
        #expect(!FocusCompletionPolicy.plan(for: done, settings: silent, late: 0, island: .collapsed).playSound)
    }

    @Test func aPhaseThatEndedLongAgoIsQuiet() {
        let done = FocusPhaseCompletion(finished: .focus, next: .shortBreak, completedFocusSessions: 1)
        let plan = FocusCompletionPolicy.plan(for: done, settings: FocusTimerSettings(), late: FocusCompletionPolicy.staleAfter + 1, island: .collapsed)
        #expect(!plan.playSound && !plan.showPeek && plan.showStatusLine)
    }

    @Test func wingWidthsAreSymmetricAndOrdered() {
        #expect(IslandLayout.wingWidth(live: false, countdown: false) == 0)
        #expect(IslandLayout.wingWidth(live: true, countdown: false) == IslandLayout.liveWingWidth)
        #expect(IslandLayout.wingWidth(live: false, countdown: true) == IslandLayout.countdownWingWidth)
        #expect(IslandLayout.wingWidth(live: true, countdown: true) == IslandLayout.countdownWithMusicWingWidth)
        let notch = CGRect(x: 100, y: 0, width: 180, height: 32)
        let frame = IslandLayout.idleFrame(notch: notch, live: true, wing: 52)
        #expect(frame.midX == notch.midX && frame.width == 180 + 104)
        #expect(IslandLayout.collapsedMetrics(notch: notch, live: true, wing: 52).width == frame.width)
        #expect(IslandLayout.idleFrame(notch: notch, live: true) == notch.insetBy(dx: -33, dy: 0))
    }

    @Test func focusSettingsRoundTripAndFallBackToDefaults() {
        let storage = InMemoryPreferenceStorage()
        let store = SettingsStore(storage: storage)
        #expect(store.focusTimer == FocusTimerSettings())
        let custom = FocusTimerSettings(focusMinutes: 50, shortBreakMinutes: 10, longBreakMinutes: 20, sessionsBeforeLongBreak: 3,
                                        showCollapsedCountdown: false, playCompletionSound: false, autoStartNextPhase: true)
        store.setFocusTimer(custom)
        #expect(SettingsStore(storage: storage).focusTimer == custom)
        storage.setString("garbage", forKey: SettingsStore.focusTimerKey)
        #expect(store.focusTimer == FocusTimerSettings())
        storage.setString("500,0,0,99,1,1,0", forKey: SettingsStore.focusTimerKey)
        #expect(store.focusTimer.focusMinutes == 60 && store.focusTimer.shortBreakMinutes == 1 && store.focusTimer.sessionsBeforeLongBreak == 6)
    }

    @Test func settingsModelPersistsAndNotifies() {
        let storage = InMemoryPreferenceStorage()
        let model = SettingsModel(state: AppState(), store: SettingsStore(storage: storage), loginItems: FakeLoginItemService(status: .notRegistered),
                                  versionText: "t", readSigning: { .adHoc })
        var seen: [FocusTimerSettings] = []
        model.onFocusSettingsChange = { seen.append($0) }
        let next = FocusTimerSettings(focusMinutes: 45)
        model.setFocusSettings(next)
        model.setFocusSettings(next)
        #expect(seen == [next] && model.focusSettings == next)
        #expect(SettingsStore(storage: storage).focusTimer == next)
    }
}

