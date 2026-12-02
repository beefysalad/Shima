import CoreGraphics
import Foundation

/// Which sections get an icon in the header strip, and how scrolling steps between sections.
/// Mirrors mockup/index.html: pinned icons, the open section is always shown, everything else lives under the dots button.
public enum IslandSections {
    /// The strip left of the notch holds five 22 pt icons; four are pinned, the fifth is the open section when it is not pinned.
    public static let maxPins = 4
    public static let settingsDetail = "Up to 4 sections get an icon in the bar. The rest are one click away under the dots button, and you can scroll between sections."
    public static let defaultPins: [IslandTab] = [.home, .music, .calendar, .email]

    /// Pins in section order, without duplicates, capped at `maxPins`. An empty result falls back to the defaults.
    public static func normalized(_ pins: [IslandTab]) -> [IslandTab] {
        let wanted = Set(pins)
        let ordered = IslandTab.allCases.filter { wanted.contains($0) }.prefix(maxPins)
        return ordered.isEmpty ? defaultPins : Array(ordered)
    }

    /// Icons to draw, left to right: the pins plus the open section, in section order.
    public static func visible(pins: [IslandTab], selected: IslandTab) -> [IslandTab] {
        let shown = Set(normalized(pins) + [selected])
        return IslandTab.allCases.filter { shown.contains($0) }
    }

    /// Sections that have no icon in the strip right now.
    public static func hidden(pins: [IslandTab], selected: IslandTab) -> [IslandTab] {
        let shown = Set(visible(pins: pins, selected: selected))
        return IslandTab.allCases.filter { !shown.contains($0) }
    }

    /// Pin or unpin. Pinning is refused (returns the input) when `maxPins` are already pinned; the last pin cannot be removed.
    public static func toggled(_ pins: [IslandTab], _ tab: IslandTab) -> [IslandTab] {
        let current = normalized(pins)
        if current.contains(tab) {
            return current.count == 1 ? current : current.filter { $0 != tab }
        }
        return current.count >= maxPins ? current : normalized(current + [tab])
    }

    /// The section one step away in `IslandTab.allCases` order, or nil past either end (no wrap-around).
    public static func neighbor(of tab: IslandTab, step: Int) -> IslandTab? {
        let all = IslandTab.allCases
        guard let index = all.firstIndex(of: tab) else { return nil }
        let target = index + step
        return all.indices.contains(target) ? all[target] : nil
    }

    /// +1 when `to` comes after `from` (the new section slides up from below), -1 otherwise.
    public static func direction(from: IslandTab, to: IslandTab) -> Int {
        let all = IslandTab.allCases
        return (all.firstIndex(of: to) ?? 0) >= (all.firstIndex(of: from) ?? 0) ? 1 : -1
    }

    // MARK: Storage ("home,music,calendar,email")

    public static func encode(_ pins: [IslandTab]) -> String {
        normalized(pins).map(\.rawValue).joined(separator: ",")
    }

    public static func decode(_ stored: String?) -> [IslandTab] {
        guard let stored else { return defaultPins }
        return normalized(stored.split(separator: ",").compactMap { IslandTab(rawValue: String($0)) })
    }
}

/// Turns a stream of scroll deltas into section steps: about 40 pt of travel makes one step, then a short lock
/// swallows the rest of the same swipe (trackpad momentum). Pure and clock-free: callers pass the time.
public struct ScrollStepper: Sendable {
    public static let threshold: CGFloat = 40
    public static let lock: TimeInterval = 0.42
    public static let idleReset: TimeInterval = 0.16

    private var accumulated: CGFloat = 0
    private var lastEvent: TimeInterval = -.infinity
    private var lockedUntil: TimeInterval = -.infinity

    public init() {}

    /// `delta` > 0 means "scroll down" (next section). Returns +1 or -1 when a step happens.
    public mutating func feed(delta: CGFloat, at time: TimeInterval) -> Int? {
        if time < lockedUntil { lastEvent = time; return nil }
        if time - lastEvent > Self.idleReset { accumulated = 0 }
        lastEvent = time
        accumulated += delta
        guard abs(accumulated) >= Self.threshold else { return nil }
        let step = accumulated > 0 ? 1 : -1
        accumulated = 0
        lockedUntil = time + Self.lock
        return step
    }

    public mutating func reset() { accumulated = 0; lockedUntil = -.infinity; lastEvent = -.infinity }
}
