import AppKit
import ShimaCore

/// Owns the local Spotify client/coordinator and the optional Web API queue connection.
@MainActor
final class SpotifyService: NSObject {
    var onLiveChange: (@MainActor (Bool) -> Void)?
    var onFakeEqualizerMode: (@MainActor (EqualizerMode) -> Void)?
    var onWebConnectionChange: (@MainActor (String?) -> Void)?

    private let state: AppState
    private let media: IslandMedia
    private let environment: [String: String]
    private var fake: FakeSpotifyClient?
    private var observers: SpotifyObservers?
    private var coordinator: SpotifyCoordinator?
    private let webAPI = SpotifyWebAPI()
    private var queueRefreshTask: Task<Void, Never>?

    init(state: AppState, media: IslandMedia,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.state = state
        self.media = media
        self.environment = environment
        super.init()
    }

    func start() {
        webAPI.onQueueChange = { [weak self] in self?.state.spotifyUpNext = $0 }
        webAPI.onConnectionChange = { [weak self] in self?.onWebConnectionChange?($0) }
        webAPI.reportConnectionStatus()
        webAPI.loadQueue()
        guard let initial = FakeSpotifyMode.initialState(environment["SHIMA_FAKE_SPOTIFY"]) else {
            startReal()
            return
        }
        let client = FakeSpotifyClient(state: initial)
        client.onEvent = { [weak self] in self?.receive($0) }
        attach(client)
        fake = client
        Log.spotify.info("spotify mode fake state=\(String(describing: initial), privacy: .public)")
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(fakeControl(_:)), name: .init("local.shima.fake-spotify"),
            object: nil, suspensionBehavior: .deliverImmediately)
        receive(.launched)
        client.refresh()
    }

    /// Real mode. Observers first, so a launch between here and the running check is not missed.
    /// No Apple Event is sent unless Spotify is already running.
    private func startReal() {
        let client = SpotifyAppleEventClient()
        client.onEvent = { [weak self] in self?.receive($0) }  // before the first refresh()
        attach(client)
        let observers = SpotifyObservers(onEvent: { [weak self] in self?.receive($0) })
        observers.start()
        self.observers = observers
        let running = SpotifyAppleEventClient.spotifyPID() != nil
        Log.spotify.info("spotify mode real running=\(running, privacy: .public)")
        if running {
            receive(.launched)
            client.refresh()
        }
    }

    private func attach(_ client: any SpotifyClient) {
        let coordinator = SpotifyCoordinator(client: client, state: state, scheduler: DispatchScheduler())
        coordinator.onLiveChange = { [weak self] live in
            Log.spotify.info("spotify live \(live, privacy: .public)")
            self?.onLiveChange?(live)
        }
        coordinator.onChanges = { [weak self] changes in
            Log.spotify.info("spotify changes \(String(describing: changes), privacy: .public)")
            if changes.contains(where: { if case .trackChanged = $0 { true } else { false } }) {
                self?.scheduleQueueRefresh()
            }
        }
        self.coordinator = coordinator
    }

    func islandOpened() { coordinator?.islandOpened(); webAPI.loadQueue() }

    func perform(_ command: SpotifyCommand) {
        coordinator?.perform(command)
        if command == .next || command == .previous { scheduleQueueRefresh() }
    }
    func seek(to position: TimeInterval) { coordinator?.seek(to: position) }
    func setSpotifyClientID(_ value: String) { webAPI.setClientID(value) }
    func connectSpotifyWebAPI() { webAPI.connect() }
    func disconnectSpotifyWebAPI() { webAPI.disconnect() }
    func handleSpotifyWebCallback(_ url: URL) { webAPI.handleAuthorizationCallback(url) }

    /// Spotify's queue can briefly lag the track change. Debounce command and broadcast refreshes.
    private func scheduleQueueRefresh() {
        queueRefreshTask?.cancel()
        queueRefreshTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 700_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.webAPI.loadQueue()
        }
    }

    /// The single funnel for client and observer events: log (never title or artist), then apply.
    func receive(_ event: SpotifyEvent) {
        switch event {
        case .launched: Log.spotify.info("spotify event launched")
        case .terminated: Log.spotify.info("spotify event terminated")
        case .permissionDenied: Log.spotify.info("spotify event permissionDenied")
        case .refreshFailed: Log.spotify.info("spotify event refreshFailed")
        case let .commandSucceeded(command): Log.spotify.info("spotify event commandSucceeded \(command.rawValue, privacy: .public)")
        case let .reading(reading, source, _):
            let src = source == .notification ? "notification" : "script"
            Log.spotify.info("spotify event reading src=\(src, privacy: .public) state=\(String(describing: reading.state), privacy: .public) track=\(reading.trackID ?? "none", privacy: .public)")
        }
        coordinator?.handle(event)
    }

    @objc nonisolated private func fakeControl(_ note: Notification) {
        let cmd = (note.object as? String) ?? ""
        MainActor.assumeIsolated { handleFake(cmd) }
    }

    private func handleFake(_ cmd: String) {
        switch cmd {
        case "ping": Log.spotify.info("fake ping")
        case "playing": Log.spotify.info("fake playing"); fake?.setState(.playing)
        case "paused": Log.spotify.info("fake paused"); fake?.setState(.paused)
        case "next": Log.spotify.info("fake next"); fake?.send(.next)
        case "previous": Log.spotify.info("fake previous"); fake?.send(.previous)
        case "quit": Log.spotify.info("fake quit"); receive(.terminated)
        case "launch": Log.spotify.info("fake launch"); receive(.launched)
        case "eq-frozen": Log.spotify.info("fake eq-frozen"); media.equalizerFrozen = true
        case "eq-animating": Log.spotify.info("fake eq-animating"); media.equalizerFrozen = false
        case "denied": Log.spotify.info("fake denied"); receive(.permissionDenied)
        case "allowed": Log.spotify.info("fake allowed"); fake?.refresh()
        case let c where c.hasPrefix("eq-mode-"):
            if let mode = EqualizerMode(rawValue: String(c.dropFirst("eq-mode-".count))) {
                Log.spotify.info("fake \(c, privacy: .public)")
                onFakeEqualizerMode?(mode)
            } else {
                Log.spotify.info("fake unknown \(c, privacy: .public)")
            }
        default: Log.spotify.info("fake unknown \(cmd, privacy: .public)")
        }
    }
}
