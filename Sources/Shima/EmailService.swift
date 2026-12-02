import AppKit
import CoreGraphics
import Observation
import ShimaCore

@Observable @MainActor final class EmailService: NSObject {
    let coordinator: EmailCoordinator
    var popupsEnabled: Bool {
        didSet {
            defaults.set(popupsEnabled, forKey: "email.popups")
            if !popupsEnabled { island?.clearEmailPeek() }
        }
    }
    var hideDetails: Bool {
        didSet {
            defaults.set(hideDetails, forKey: "email.hideDetails")
            if case .email(let peek) = island?.state.peek {
                island?.state.peek = .email(EmailPeek(messages: peek.messages, hideDetails: hideDetails))
            }
        }
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var island: IslandPanelController?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var contextObserver: UUID?
    @ObservationIgnored private let fake: FakeEmailClient?
    @ObservationIgnored private var screenAwake: Bool
    @ObservationIgnored private var systemAwake = true
    @ObservationIgnored private var locked: Bool
    @ObservationIgnored private var sessionActive: Bool
    @ObservationIgnored private var started = false

    init(island: IslandPanelController, environment: [String: String], defaults: UserDefaults = .standard, fakeClient: FakeEmailClient? = nil, initialAvailability: Bool? = nil) {
        self.island = island; self.defaults = defaults
        popupsEnabled = defaults.object(forKey: "email.popups") as? Bool ?? true
        hideDetails = defaults.bool(forKey: "email.hideDetails")
        let fake = fakeClient ?? (environment["SHIMA_FAKE_EMAIL"] == "1" ? FakeEmailClient() : nil)
        self.fake = fake
        coordinator = EmailCoordinator(client: fake ?? GmailClient(configuration: .load(environment: environment)))
        screenAwake = CGDisplayIsAsleep(CGMainDisplayID()) == 0
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        locked = (session?["CGSSessionScreenIsLocked"] as? Bool) == true
        sessionActive = (session?[kCGSessionOnConsoleKey as String] as? Bool) ?? true
        if let initialAvailability {
            screenAwake = initialAvailability; locked = false; sessionActive = true
        }
        super.init()
        coordinator.onArrivals = { [weak self] in self?.arrived($0) }
        coordinator.onChange = { [weak self] in self?.changed() }
    }
    func start() {
        guard !started else { return }; started = true
        contextObserver = island?.state.addTabContextObserver { [weak self] _, _ in self?.updateContext() }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(lifecycle(_:)), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(self, selector: #selector(lifecycle(_:)), name: .init(name), object: nil)
        }
        if fake != nil { distributed.addObserver(self, selector: #selector(fakeControl(_:)), name: .init("local.shima.fake-email"), object: nil) }
        coordinator.start(); schedule()
    }
    func shutdown() {
        started = false; loop?.cancel(); loop = nil; coordinator.shutdown()
        if let contextObserver { island?.state.removeTabContextObserver(contextObserver) }
        contextObserver = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
    func open(_ url: URL?) {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
    private var available: Bool { ScreenAvailability.allowsWork(screenAwake: screenAwake, systemAwake: systemAwake, locked: locked, sessionActive: sessionActive) }
    private func updateContext() {
        let visible = island?.state.mode == .expanded && island?.state.selectedTab == .email
        coordinator.setContext(available: available, visible: visible)
        island?.state.emailHasNewMail = coordinator.hasNewMail
    }
    private func changed() {
        island?.state.emailNeedsSignIn = coordinator.status == .needsSignIn
        island?.state.emailUnreadCount = coordinator.unreadCount
        island?.state.emailHasNewMail = coordinator.hasNewMail
        if coordinator.status == .disconnected || coordinator.status == .needsSignIn {
            loop?.cancel(); loop = nil
            if case .email = island?.state.peek { island?.clearEmailPeek() }
        }
        if coordinator.status == .loading { schedule() }
    }
    private func schedule() {
        loop?.cancel(); loop = nil
        guard started, available, coordinator.account != nil, coordinator.status != .needsSignIn else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await coordinator.refresh()
                do { try await Task.sleep(for: coordinator.retryDelay) } catch { return }
            }
        }
    }
    private func arrived(_ messages: [EmailMessage]) {
        guard available, popupsEnabled, let island else { return }
        var combined = messages
        if island.state.mode == .peek, case .email(let previous) = island.state.peek {
            let ids = Set(messages.map(\.id))
            combined += previous.messages.filter { !ids.contains($0.id) }
        } else if island.state.mode != .collapsed { return }
        _ = island.showPeek(.email(EmailPeek(messages: combined, hideDetails: hideDetails)), duration: .seconds(4))
    }
    @objc private func lifecycle(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.screensDidSleepNotification: screenAwake = false
        case NSWorkspace.screensDidWakeNotification: screenAwake = true
        case NSWorkspace.willSleepNotification: systemAwake = false
        case NSWorkspace.didWakeNotification: systemAwake = true
        case NSWorkspace.sessionDidResignActiveNotification: sessionActive = false
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionActive = true
        case .init("com.apple.screenIsLocked"): locked = true
        case .init("com.apple.screenIsUnlocked"): locked = false
        default: return
        }
        if !available { island?.clearEmailPeek() }
        updateContext(); schedule()
    }
    @objc private func fakeControl(_ notification: Notification) {
        guard let fake, let command = notification.object as? String else { return }
        switch command {
        case "arrive": fake.arrive(count: 1)
        case "burst": fake.arrive(count: 3)
        case "empty": fake.messages = []
        case "offline": fake.failure = .unavailable
        case "online": fake.failure = nil
        case "revoke": fake.failure = .needsSignIn
        case "connect": coordinator.connect()
        case "disconnect": coordinator.disconnect()
        default: return
        }
        schedule()
    }
}
