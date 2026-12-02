import AppKit
import Observation
import ShimaCore

/// Owns the Pomodoro timer: reconciles it with the wall clock, schedules the single wake-up for the end of a phase,
/// reports the end as a banner, a sound and a status line, and mirrors what the island needs onto `AppState`.
/// While nothing runs there is no timer and no task; while a phase runs there is one sleeping task.
@Observable @MainActor final class FocusService: NSObject {
    let timer: FocusTimer
    /// Shown in the Focus section when a phase ended while the island was open (instead of the banner).
    private(set) var statusLine: FocusPeek?

    @ObservationIgnored private let state: AppState
    @ObservationIgnored private weak var island: IslandPanelController?
    @ObservationIgnored private var wanted: FocusTimerSettings
    @ObservationIgnored private var wake: Task<Void, Never>?
    @ObservationIgnored private var attention = false
    @ObservationIgnored private var contextObserver: UUID?
    @ObservationIgnored private let clock: FocusClock
    @ObservationIgnored private let fake: Bool
    @ObservationIgnored private let playSound: @MainActor (String) -> Void
    @ObservationIgnored private var started = false

    /// Test and fake-mode clock: the real time plus an adjustable offset.
    final class FocusClock: @unchecked Sendable { var skew: TimeInterval = 0; func now() -> Date { Date().addingTimeInterval(skew) } }

    init(island: IslandPanelController, settings: FocusTimerSettings, environment: [String: String],
         playSound: @escaping @MainActor (String) -> Void = { name in NSSound(named: NSSound.Name(name))?.play() }) {
        let clock = FocusClock()
        self.clock = clock
        self.island = island
        self.state = island.state
        self.wanted = settings
        self.fake = environment["SHIMA_FAKE_FOCUS"] == "1"
        self.playSound = playSound
        timer = FocusTimer(settings: settings, now: { clock.now() })
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        contextObserver = state.addTabContextObserver { [weak self] _, _ in self?.contextChanged() }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(systemWoke), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(systemWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(systemWoke), name: .NSSystemClockDidChange, object: nil)
        if fake { DistributedNotificationCenter.default().addObserver(self, selector: #selector(fakeControl(_:)), name: .init("local.shima.fake-focus"), object: nil) }
        publish()
    }

    func shutdown() {
        started = false
        wake?.cancel(); wake = nil
        if let contextObserver { state.removeTabContextObserver(contextObserver) }
        contextObserver = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: Actions (the Focus section's buttons)

    func toggle() {
        switch timer.status {
        case .running: timer.pause()
        case .paused, .ready: timer.start()
        }
        acknowledge()
        changed()
    }

    func skip() {
        timer.skip()
        acknowledge()
        changed()
    }

    func reset() {
        timer.reset()
        acknowledge()
        changed()
    }

    func resetCycle() {
        timer.resetCycle()
        acknowledge()
        changed()
    }

    /// New values from the Settings window. A running or paused phase keeps its length until it ends; everything else applies now.
    func apply(_ settings: FocusTimerSettings) {
        wanted = settings
        reconcileSettings()
        changed()
    }

    // MARK: Internals

    private func reconcileSettings() {
        var effective = wanted
        if timer.isActive {
            switch timer.phase {
            case .focus: effective.focusMinutes = timer.settings.focusMinutes
            case .shortBreak: effective.shortBreakMinutes = timer.settings.shortBreakMinutes
            case .longBreak: effective.longBreakMinutes = timer.settings.longBreakMinutes
            }
        }
        if effective != timer.settings { timer.updateSettings(effective) }
    }

    private func acknowledge() { statusLine = nil; attention = false }

    /// Everything that follows a change of the timer: pending settings, the wake-up, and what the island shows.
    private func changed() {
        if !timer.isActive { reconcileSettings() }
        schedule()
        publish()
    }

    private func schedule() {
        wake?.cancel(); wake = nil
        guard started, timer.status == .running, let deadline = timer.deadline else { return }
        let delay = max(0, deadline.timeIntervalSince(clock.now()))
        // ContinuousClock keeps counting while the Mac sleeps, so the wake-up is not postponed by sleep.
        wake = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay) + .milliseconds(30), clock: ContinuousClock()) } catch { return }
            self?.due()
        }
    }

    private func due() {
        let deadline = timer.deadline
        let late = deadline.map { max(0, clock.now().timeIntervalSince($0)) } ?? 0
        guard let completion = timer.update() else { schedule(); return }
        finished(completion, late: late)
    }

    private func finished(_ completion: FocusPhaseCompletion, late: TimeInterval) {
        reconcileSettings()
        let mode = state.mode
        let plan = FocusCompletionPolicy.plan(for: completion, settings: timer.settings, late: late, island: mode)
        Log.focusTimer.info("phase done finished=\(completion.finished.rawValue, privacy: .public) next=\(completion.next.rawValue, privacy: .public) late=\(Int(late), privacy: .public) sound=\(plan.playSound, privacy: .public) peek=\(plan.showPeek, privacy: .public)")
        if plan.playSound { playSound(FocusText.soundName) }
        var shownAsPeek = false
        if plan.showPeek, let island { shownAsPeek = island.showPeek(.focus(plan.message), duration: .seconds(4)) }
        if !shownAsPeek { statusLine = plan.message }
        if timer.settings.autoStartNextPhase {
            timer.start()
            statusLine = shownAsPeek ? nil : statusLine
        } else {
            attention = true
        }
        schedule()
        publish()
    }

    private func contextChanged() {
        if state.mode == .expanded && state.selectedTab == .focus {
            if attention { attention = false }
        } else if state.mode != .expanded {
            statusLine = nil
        }
        publish()
    }

    private func publish() {
        let viewing = state.mode == .expanded && state.selectedTab == .focus
        let badge: FocusPhase? = !viewing && (timer.isActive || attention) ? timer.phase : nil
        if state.focusBadge != badge { state.focusBadge = badge }
        let countdown = timer.isActive && timer.settings.showCollapsedCountdown
        island?.setFocusCountdown(countdown)
    }

    @objc private func systemWoke() {
        // Sleep or a clock change: reconcile at once instead of waiting for the old wake-up.
        guard timer.status == .running else { return }
        due()
    }

    @objc private func fakeControl(_ notification: Notification) {
        guard fake, let command = notification.object as? String else { return }
        switch command {
        case "start": if timer.status != .running { toggle() }
        case "pause": if timer.status == .running { toggle() }
        case "resume": if timer.status == .paused { toggle() }
        case "skip": skip()
        case "reset": reset()
        case "cycle": resetCycle()
        case "last5", "finish":
            if timer.status != .running { timer.start() }
            clock.skew += timer.remaining - (command == "last5" ? 5 : 0.2)
            changed()
        default: return
        }
    }
}
