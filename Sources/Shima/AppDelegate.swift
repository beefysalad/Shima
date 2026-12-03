import AppKit
import ShimaCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let islandController = IslandPanelController()
    private lazy var spotify = SpotifyService(state: islandController.state, media: islandController.media)
    private lazy var devices = DeviceService(islandController: islandController)
    private lazy var camera = CameraService(state: islandController.state)
    private lazy var calendar = CalendarService(state: islandController.state, environment: environment)
    private lazy var email = EmailService(island: islandController, environment: environment)
    private lazy var focus = FocusService(island: islandController, settings: settings.focusSettings, environment: environment)
    private lazy var shelf = ShelfService(environment: environment)
    private var statusItem: NSStatusItem?
    private let environment = ProcessInfo.processInfo.environment
    private lazy var settings = SettingsModel(
        state: islandController.state,
        store: SettingsStore(storage: UserDefaultsPreferenceStorage.forShima(bundleIdentifier: Bundle.main.bundleIdentifier)),
        loginItems: SystemLoginItemService(),
        versionText: SettingsText.version(
            short: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String),
        bundlePath: Bundle.main.bundlePath,
        readSigning: { SigningInfo.read() })
    private lazy var settingsWindow = SettingsWindowController(
        model: settings, email: email, onToggleLogin: { [weak self] in self?.toggleLoginFromWindow() })
    private let loginItemMenuItem = NSMenuItem(title: "Launch at login", action: #selector(toggleLoginItem), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.settings.info("settings eq mode=\(self.settings.equalizerMode.rawValue, privacy: .public) loaded")
        settings.onEqualizerModeChange = { mode in
            Log.settings.info("settings eq mode=\(mode.rawValue, privacy: .public) saved")
        }
        settings.onDevicePopupsChange = { enabled in
            Log.settings.info("settings devicePopups \(enabled ? "on" : "off", privacy: .public) saved")
        }
        settings.onSpotifyClientIDChange = { [weak self] in self?.spotify.setSpotifyClientID($0) }
        settings.onSpotifyConnect = { [weak self] in self?.spotify.connectSpotifyWebAPI() }
        settings.onSpotifyDisconnect = { [weak self] in self?.spotify.disconnectSpotifyWebAPI() }
        spotify.onWebConnectionChange = { [weak self] in self?.settings.setSpotifyWebMessage($0) }
        let dryOpen = environment["SHIMA_SETTINGS_DRY_OPEN"] != nil
        settings.onOpenURL = { url in
            Log.settings.info("settings open url=\(url.absoluteString, privacy: .public) dryRun=\(dryOpen, privacy: .public)")
            if !dryOpen { NSWorkspace.shared.open(url) }
        }
        settings.onQuit = {
            Log.settings.info("settings quit")
            NSApp.terminate(nil)
        }
        _ = settingsWindow
        setUpStatusItem()
        islandController.camera = camera
        islandController.calendar = calendar
        islandController.email = email
        islandController.focus = focus
        settings.onFocusSettingsChange = { [weak self] in self?.focus.apply($0) }
        islandController.shelfService = shelf
        shelf.onDragEvent = { [weak self] in self?.islandController.shelfDrag($0) }
        shelf.onDropped = { [weak self] in self?.islandController.state.selectedTab = .home }
        showPanel()
        spotify.onLiveChange = { [weak self] in self?.islandController.setLive($0) }
        spotify.onFakeEqualizerMode = { [weak self] in self?.settings.setEqualizerMode($0) }
        islandController.onIslandOpened = { [weak self] in self?.spotify.islandOpened() }
        islandController.onSettings = { [weak self] in self?.settingsWindow.show(via: .gear) }
        islandController.onCommand = { [weak self] in self?.spotify.perform($0) }
        islandController.onSeek = { [weak self] in self?.spotify.seek(to: $0) }
        spotify.start()
        devices.start()
        email.start()
        focus.start()
        NotificationCenter.default.addObserver(
            self, selector: #selector(appBecameActive),
            name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == SpotifyWebAPI.redirectScheme {
            spotify.handleSpotifyWebCallback(url)
        }
    }

    private var terminationPending = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminationPending else { return .terminateLater }
        terminationPending = true
        calendar.shutdown()
        email.shutdown()
        focus.shutdown()
        shelf.shutdown()
        devices.stop()
        camera.shutdown { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show(via: .reopen)
        return false
    }

    private func toggleLoginFromWindow() {
        let r = settings.toggleLaunchAtLogin()
        Log.settings.info("settings loginItem toggle from=\(String(describing: r.from), privacy: .public) action=\(String(describing: r.action), privacy: .public) ok=\(r.succeeded, privacy: .public) after=\(String(describing: r.after), privacy: .public)")
    }

    @objc private func appBecameActive() { Log.focus.error("app became active") }

    @objc private func screensChanged() { showPanel() }

    private func showPanel() {
        islandController.place(on: ScreenLocator.target())
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menuLogo = BrandAssets.image("ShimaMark")
        menuLogo.size = NSSize(width: 18, height: 18)
        menuLogo.isTemplate = true // alpha-only: black on a light menu bar, white on a dark one
        item.button?.image = menuLogo
        item.button?.setAccessibilityLabel("shima")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        loginItemMenuItem.target = self
        menu.addItem(loginItemMenuItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit shima", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
        DispatchQueue.main.async { [weak self] in self?.logStatusItemFrame() }
    }

    @objc private func openSettingsFromMenu() { settingsWindow.show(via: .menu) }

    private func logStatusItemFrame() {
        guard let f = statusItem?.button?.window?.frame else { Log.menu.info("menu status item none"); return }
        let top = NSScreen.screens.first?.frame.maxY ?? f.maxY
        Log.menu.info("menu status item x=\(f.minX, format: .fixed(precision: 1), privacy: .public) y=\(top - f.maxY, format: .fixed(precision: 1), privacy: .public) w=\(f.width, format: .fixed(precision: 1), privacy: .public) h=\(f.height, format: .fixed(precision: 1), privacy: .public)")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        settings.refresh()
        Log.menu.info("menu launchAtLogin status=\(String(describing: self.settings.loginItemStatus), privacy: .public)")
        let state = settings.loginItem
        loginItemMenuItem.title = state.title
        loginItemMenuItem.state = state.isOn ? .on : .off
        loginItemMenuItem.isEnabled = state.isEnabled
    }

    @objc private func toggleLoginItem() {
        let r = settings.toggleLaunchAtLogin()
        Log.menu.info("menu launchAtLogin toggle from=\(String(describing: r.from), privacy: .public) action=\(String(describing: r.action), privacy: .public)")
        Log.menu.info("menu launchAtLogin status after=\(String(describing: r.after), privacy: .public)")
    }
}
