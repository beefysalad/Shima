import Foundation

/// Text, dots and completion decisions for the Focus section. Mirrors mockup/index.html (Focus timer).
public enum FocusText {
    /// `mm:ss`, rounding up so a fresh 25 minute phase reads 25:00 and the last second reads 00:01.
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public static let settingsSubtitle = "A Pomodoro timer on the notch."
    public static let soundName = "Glass"
}

public struct FocusPeek: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    /// The next phase is a break (green) rather than focus (orange).
    public let resting: Bool

    public init(title: String, subtitle: String, resting: Bool) {
        self.title = title
        self.subtitle = subtitle
        self.resting = resting
    }
}

extension FocusPhase {
    /// Break phases use the green accent, focus the island's orange.
    public var isBreak: Bool { self != .focus }
}

extension FocusTimer {
    /// A session is running or paused (the countdown belongs in the collapsed island).
    public var isActive: Bool { status != .ready }

    /// The phase that follows this one, assuming a finished (counted) focus session.
    public var upcomingPhase: FocusPhase {
        switch phase {
        case .focus: (completedFocusSessions + 1) % settings.sessionsBeforeLongBreak == 0 ? .longBreak : .shortBreak
        case .shortBreak, .longBreak: .focus
        }
    }

    public var caption: String {
        switch phase {
        case .focus: "session \(min(completedFocusSessions + 1, settings.sessionsBeforeLongBreak)) of \(settings.sessionsBeforeLongBreak)"
        case .shortBreak: "stretch, drink water"
        case .longBreak: "you earned it"
        }
    }

    public var dotsLabel: String { "\(min(completedFocusSessions, settings.sessionsBeforeLongBreak)) of \(settings.sessionsBeforeLongBreak) until a long break" }

    public var nextLine: String {
        let next = upcomingPhase
        if next == .focus {
            let number = phase == .longBreak ? 1 : min(completedFocusSessions + 1, settings.sessionsBeforeLongBreak)
            return "Next: focus \(number) of \(settings.sessionsBeforeLongBreak)"
        }
        return "Next: \(next.title.lowercased()), \(Int(settings.duration(for: next) / 60)) min"
    }

    public var statusWord: String {
        switch status {
        case .running: "remaining"
        case .paused: "paused"
        case .ready: "ready"
        }
    }

    public var mainButtonTitle: String {
        switch status {
        case .running: "Pause"
        case .paused: "Resume"
        case .ready: "Start"
        }
    }

    public var accessibilitySummary: String { "\(phase.title), \(FocusText.clock(remaining)) left" }
}

/// What happens when a phase ends. Pure so the sound and banner rules are testable.
public enum FocusCompletionPolicy {
    /// A phase that ended more than this long ago (the Mac slept) is reported quietly, without sound or banner.
    public static let staleAfter: TimeInterval = 120

    public struct Plan: Equatable, Sendable {
        public let message: FocusPeek
        public let playSound: Bool
        /// Show the banner under the notch (only while the island is collapsed).
        public let showPeek: Bool
        /// Otherwise the message appears as a status line in the Focus section.
        public var showStatusLine: Bool { !showPeek }
    }

    public static func plan(for completion: FocusPhaseCompletion, settings: FocusTimerSettings, late: TimeInterval, island: IslandMode) -> Plan {
        let next = completion.next
        let message: FocusPeek
        if completion.finished == .focus {
            let minutes = Int(settings.duration(for: next) / 60)
            message = FocusPeek(title: "Focus done", subtitle: "Take \(minutes) min" + (next == .longBreak ? " · long break" : ""), resting: true)
        } else {
            let number = min(completion.completedFocusSessions + 1, settings.sessionsBeforeLongBreak)
            message = FocusPeek(title: "Break over", subtitle: "Ready for focus \(number) of \(settings.sessionsBeforeLongBreak)", resting: false)
        }
        let stale = late > staleAfter
        return Plan(message: message, playSound: settings.playCompletionSound && !stale, showPeek: island == .collapsed && !stale)
    }
}
