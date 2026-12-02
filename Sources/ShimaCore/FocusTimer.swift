import Foundation
import Observation

public enum FocusPhase: String, CaseIterable, Equatable, Sendable {
    case focus, shortBreak, longBreak

    public var title: String {
        switch self {
        case .focus: "Focus"
        case .shortBreak: "Short break"
        case .longBreak: "Long break"
        }
    }
}

/// User choices for a Pomodoro cycle. Durations are stored as minutes so settings remain readable.
public struct FocusTimerSettings: Equatable, Sendable {
    public var focusMinutes: Int
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int
    public var sessionsBeforeLongBreak: Int
    public var showCollapsedCountdown: Bool
    public var playCompletionSound: Bool
    public var autoStartNextPhase: Bool

    public init(focusMinutes: Int = 25, shortBreakMinutes: Int = 5, longBreakMinutes: Int = 15,
                sessionsBeforeLongBreak: Int = 4, showCollapsedCountdown: Bool = true,
                playCompletionSound: Bool = true, autoStartNextPhase: Bool = false) {
        self.focusMinutes = Self.clamp(focusMinutes, to: 5...60)
        self.shortBreakMinutes = Self.clamp(shortBreakMinutes, to: 1...15)
        self.longBreakMinutes = Self.clamp(longBreakMinutes, to: 5...30)
        self.sessionsBeforeLongBreak = Self.clamp(sessionsBeforeLongBreak, to: 3...6)
        self.showCollapsedCountdown = showCollapsedCountdown
        self.playCompletionSound = playCompletionSound
        self.autoStartNextPhase = autoStartNextPhase
    }

    public func duration(for phase: FocusPhase) -> TimeInterval {
        let minutes: Int = switch phase {
        case .focus: focusMinutes
        case .shortBreak: shortBreakMinutes
        case .longBreak: longBreakMinutes
        }
        return TimeInterval(minutes * 60)
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int { min(max(value, range.lowerBound), range.upperBound) }
}

public enum FocusTimerStatus: Equatable, Sendable { case ready, running, paused }

public struct FocusPhaseCompletion: Equatable, Sendable {
    public let finished: FocusPhase
    public let next: FocusPhase
    public let completedFocusSessions: Int
}

/// Pomodoro cycle state. The timer stores an absolute deadline instead of decrementing a counter,
/// so remaining time remains correct across closed views, sleep, and delayed UI updates.
@Observable @MainActor public final class FocusTimer {
    public private(set) var settings: FocusTimerSettings
    public private(set) var phase: FocusPhase = .focus
    public private(set) var status: FocusTimerStatus = .ready
    public private(set) var completedFocusSessions = 0
    public private(set) var deadline: Date?
    public private(set) var pausedRemaining: TimeInterval?
    public private(set) var lastCompletion: FocusPhaseCompletion?

    @ObservationIgnored private let now: @MainActor () -> Date

    public init(settings: FocusTimerSettings = FocusTimerSettings(), now: @escaping @MainActor () -> Date = { Date() }) {
        self.settings = settings
        self.now = now
    }

    public var duration: TimeInterval { settings.duration(for: phase) }
    public var remaining: TimeInterval {
        switch status {
        case .ready: duration
        case .paused: max(0, pausedRemaining ?? duration)
        case .running: max(0, (deadline ?? now()).timeIntervalSince(now()))
        }
    }
    public var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(1 - remaining / duration, 0), 1)
    }

    public func start() {
        guard status != .running else { return }
        let left = status == .paused ? max(0, pausedRemaining ?? duration) : duration
        pausedRemaining = nil
        deadline = now().addingTimeInterval(left)
        status = .running
        lastCompletion = nil
    }

    public func pause() {
        guard status == .running else { return }
        let left = max(0, (deadline ?? now()).timeIntervalSince(now()))
        pausedRemaining = left
        deadline = nil
        status = .paused
    }

    public func reset() {
        deadline = nil
        pausedRemaining = nil
        status = .ready
        lastCompletion = nil
    }

    /// Skip to the next phase without counting an unfinished focus session as complete.
    @discardableResult public func skip() -> FocusPhaseCompletion {
        advance(countFocusAsComplete: false)
    }

    /// Reconcile a running timer with wall clock time. Returns a completion once, even when a view
    /// refreshes late after sleep or the app was busy.
    @discardableResult public func update() -> FocusPhaseCompletion? {
        guard status == .running, remaining <= 0 else { return nil }
        return advance(countFocusAsComplete: true)
    }

    public func updateSettings(_ settings: FocusTimerSettings) {
        self.settings = settings
    }

    /// Reset the current phase to its newly configured length. Call after an explicit length edit.
    public func resetCurrentPhase() { reset() }

    public func resetCycle() {
        phase = .focus
        completedFocusSessions = 0
        reset()
    }

    private func advance(countFocusAsComplete: Bool) -> FocusPhaseCompletion {
        let finished = phase
        if finished == .focus, countFocusAsComplete { completedFocusSessions += 1 }
        if finished == .longBreak { completedFocusSessions = 0 }
        let next: FocusPhase
        switch finished {
        case .focus:
            next = completedFocusSessions > 0 && completedFocusSessions % settings.sessionsBeforeLongBreak == 0 ? .longBreak : .shortBreak
        case .shortBreak, .longBreak:
            next = .focus
        }
        phase = next
        deadline = nil
        pausedRemaining = nil
        status = .ready
        let result = FocusPhaseCompletion(finished: finished, next: next, completedFocusSessions: completedFocusSessions)
        lastCompletion = result
        return result
    }
}
