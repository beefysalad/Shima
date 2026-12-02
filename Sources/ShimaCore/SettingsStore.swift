import Foundation

/// String key-value storage behind the settings: UserDefaults in the app, in memory in tests.
@MainActor public protocol PreferenceStorage: AnyObject {
    func string(forKey key: String) -> String?
    func setString(_ value: String, forKey key: String)
}

@MainActor public final class InMemoryPreferenceStorage: PreferenceStorage {
    public private(set) var values: [String: String]
    public private(set) var writes = 0

    public init(_ values: [String: String] = [:]) { self.values = values }

    public func string(forKey key: String) -> String? { values[key] }

    public func setString(_ value: String, forKey key: String) {
        values[key] = value
        writes += 1
    }
}

@MainActor public final class UserDefaultsPreferenceStorage: PreferenceStorage {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    /// Inside Shima.app (bundle id `local.shima`) the standard defaults already are the `local.shima`
    /// domain, and a suite named like the own bundle id only logs a warning. Elsewhere use the suite.
    public static func forShima(bundleIdentifier: String?) -> UserDefaultsPreferenceStorage {
        if SettingsStore.usesStandardDefaults(bundleIdentifier: bundleIdentifier) {
            return UserDefaultsPreferenceStorage(defaults: .standard)
        }
        return UserDefaultsPreferenceStorage(defaults: UserDefaults(suiteName: SettingsStore.suiteName) ?? .standard)
    }

    public func string(forKey key: String) -> String? { defaults.string(forKey: key) }

    public func setString(_ value: String, forKey key: String) { defaults.set(value, forKey: key) }
}

/// UI preferences (design: UserDefaults now; `~/.config/shima/config.json` stays reserved for M4 automations).
@MainActor public final class SettingsStore {
    public static let suiteName = "local.shima"
    public static let equalizerModeKey = "equalizerMode"
    public static let devicePopupsKey = "devicePopups"
    public static let pinnedTabsKey = "pinnedTabs"
    public static let focusTimerKey = "focusTimer"

    private let storage: PreferenceStorage

    public init(storage: PreferenceStorage) { self.storage = storage }

    public static func usesStandardDefaults(bundleIdentifier: String?) -> Bool {
        bundleIdentifier == suiteName
    }

    public var equalizerMode: EqualizerMode {
        EqualizerMode(stored: storage.string(forKey: Self.equalizerModeKey))
    }

    public func setEqualizerMode(_ mode: EqualizerMode) {
        guard storage.string(forKey: Self.equalizerModeKey) != mode.rawValue else { return }
        storage.setString(mode.rawValue, forKey: Self.equalizerModeKey)
    }

    public var pinnedTabs: [IslandTab] {
        IslandSections.decode(storage.string(forKey: Self.pinnedTabsKey))
    }

    public func setPinnedTabs(_ tabs: [IslandTab]) {
        let value = IslandSections.encode(tabs)
        guard storage.string(forKey: Self.pinnedTabsKey) != value else { return }
        storage.setString(value, forKey: Self.pinnedTabsKey)
    }

    public var devicePopups: Bool {
        storage.string(forKey: Self.devicePopupsKey) != "off"
    }

    public func setDevicePopups(_ enabled: Bool) {
        let value = enabled ? "on" : "off"
        guard storage.string(forKey: Self.devicePopupsKey) != value else { return }
        storage.setString(value, forKey: Self.devicePopupsKey)
    }

    /// Stored as "focus,short,long,sessions,countdown,sound,auto" (minutes, then 1 or 0). Anything unreadable falls back to the defaults.
    public var focusTimer: FocusTimerSettings {
        guard let raw = storage.string(forKey: Self.focusTimerKey) else { return FocusTimerSettings() }
        let parts = raw.split(separator: ",").map { Int($0) }
        guard parts.count == 7, !parts.contains(where: { $0 == nil }) else { return FocusTimerSettings() }
        let v = parts.compactMap { $0 }
        return FocusTimerSettings(focusMinutes: v[0], shortBreakMinutes: v[1], longBreakMinutes: v[2], sessionsBeforeLongBreak: v[3],
                                  showCollapsedCountdown: v[4] != 0, playCompletionSound: v[5] != 0, autoStartNextPhase: v[6] != 0)
    }

    public func setFocusTimer(_ s: FocusTimerSettings) {
        let value = [s.focusMinutes, s.shortBreakMinutes, s.longBreakMinutes, s.sessionsBeforeLongBreak,
                     s.showCollapsedCountdown ? 1 : 0, s.playCompletionSound ? 1 : 0, s.autoStartNextPhase ? 1 : 0]
            .map(String.init).joined(separator: ",")
        guard storage.string(forKey: Self.focusTimerKey) != value else { return }
        storage.setString(value, forKey: Self.focusTimerKey)
    }
}
