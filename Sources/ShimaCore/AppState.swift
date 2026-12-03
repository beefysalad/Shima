import Foundation
import Observation

@Observable @MainActor public final class AppState {
    public var mode: IslandMode = .collapsed {
        didSet {
            if mode != .expanded { moreOpen = false }
            if mode == .collapsed && selectedTab != .music {
                // Reopening by hover must return to Music.
                // The selectedTab observer delivers the single collapsed context.
                selectedTab = .music
            } else {
                notifyTabContextObservers()
            }
        }
    }
    public var selectedTab: IslandTab = .music {
        didSet {
            if oldValue != selectedTab {
                tabDirection = IslandSections.direction(from: oldValue, to: selectedTab)
                moreOpen = false
            }
            notifyTabContextObservers()
        }
    }
    /// Sections that get an icon in the header strip (Settings: Island bar). The open section is always shown too.
    public var pinnedTabs: [IslandTab] = IslandSections.defaultPins
    /// +1 when the last tab change moved to a later section (the new content slides up from below), -1 otherwise.
    public private(set) var tabDirection = 1
    /// The all-sections grid under the header's dots button is open.
    public var moreOpen = false

    /// Scroll or click to a section. Callers wrap this in `withAnimation` for the slide.
    public func select(_ tab: IslandTab) { selectedTab = tab }
    /// One scroll step (+1 next, -1 previous). No wrap-around.
    @discardableResult
    public func step(_ delta: Int) -> Bool {
        guard let next = IslandSections.neighbor(of: selectedTab, step: delta) else { return false }
        selectedTab = next
        return true
    }

    @ObservationIgnored private var tabContextObservers: [(id: UUID, handler: @MainActor (IslandMode, IslandTab) -> Void)] = []

    /// Deliver lifecycle changes synchronously; view updates may coalesce collapse/reopen.
    @discardableResult
    public func addTabContextObserver(_ handler: @escaping @MainActor (IslandMode, IslandTab) -> Void) -> UUID {
        let id = UUID()
        tabContextObservers.append((id, handler))
        handler(mode, selectedTab)
        return id
    }

    public func removeTabContextObserver(_ id: UUID) {
        tabContextObservers.removeAll { $0.id == id }
    }

    private func notifyTabContextObservers() {
        let context = (mode, selectedTab)
        for observer in tabContextObservers {
            observer.handler(context.0, context.1)
        }
    }

    /// Spotify is live: artwork and equalizer wings (applied value; the panel controller changes it while the panel is small).
    public var live: Bool = false
    /// The Focus countdown shows in the right wing while collapsed (applied value, like `live`).
    public var countdownShown = false
    /// Applied width of each wing; 0 when none shows.
    public var wingWidth: CGFloat { IslandLayout.wingWidth(live: live, countdown: countdownShown) }
    /// The timer is running or paused, or a phase just ended and waits for you; nil when the Focus section is in view or idle.
    public var focusBadge: FocusPhase?
    public var nowPlaying: NowPlaying? = nil {
        didSet {
            guard oldValue?.trackID != nowPlaying?.trackID || oldValue?.artworkURL != nowPlaying?.artworkURL else { return }
            onArtworkChange?(nowPlaying?.trackID, nowPlaying?.artworkURL)
        }
    }

    /// Synchronous identity delivery prevents render coalescing from hiding a track
    /// change or termination from the artwork loader. Binding also supplies initial state.
    @ObservationIgnored public var onArtworkChange: (@MainActor (String?, URL?) -> Void)? {
        didSet { onArtworkChange?(nowPlaying?.trackID, nowPlaying?.artworkURL) }
    }
    public var spotifyAvailability: SpotifyAvailability = .notRunning
    /// Nil means no API queue is available; a non-nil empty list is a connected Premium account with nothing queued.
    public var spotifyUpNext: [SpotifyQueueTrack]?

    /// Applied by `SettingsModel` at launch and when changed in the Settings window.
    public var equalizerMode: EqualizerMode = .animated
    public var devicePopupsEnabled = true
    public var emailHasNewMail = false
    public var emailNeedsSignIn = false
    public var emailUnreadCount = 0
    public var peek: PeekItem?
    /// A droppable drag is over the island (the hover machine's `.dragHovering` phase): the veil shows.
    public var dragHovering = false
    /// The drag cursor is over the veil's Shelf tile.
    public var veilOverTile = false

    public var content: NowPlayingContent {
        NowPlayingContent(availability: spotifyAvailability, nowPlaying: nowPlaying)
    }

    public init() {}
}
