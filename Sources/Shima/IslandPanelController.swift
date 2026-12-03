import AppKit
import SwiftUI
import ShimaCore

@MainActor
final class IslandPanelController {
    private static let debug = ProcessInfo.processInfo.environment["SHIMA_DEBUG"] != nil
    /// Spike 1: a fully transparent hot zone still receives tracking events.
    private static let hitOpacity: Double = 0
    private static let spring = Animation.spring(response: 0.35, dampingFraction: 0.8)

    private enum FrameKind: String {
        case idle, peek, expanded
    }

    /// Created lazily on the first non-nil `place`, then kept (only ordered out/in).
    private var panel: NotchPanel?
    private let trackingView = HoverTrackingView()
    private let hostingView: ClickHostingView<IslandView>
    let state = AppState()
    let media = IslandMedia()
    var camera: CameraService?
    var calendar: CalendarService?
    var email: EmailService?
    var focus: FocusService?
    var shelfService: ShelfService?
    var onCommand: (@MainActor (SpotifyCommand) -> Void)?
    var onSeek: (@MainActor (TimeInterval) -> Void)?
    var onSettings: (@MainActor () -> Void)?
    var onIslandOpened: (@MainActor () -> Void)?
    private var hover: HoverController!
    private var notch: CGRect = .zero
    private var hasNotch = false
    private var region: HotRegion = .idle
    /// Target live flag; `state.live` is the applied one and only changes while the panel is small.
    private var desiredLive = false
    /// Target for the Focus countdown wing; applied to `state.countdownShown` under the same rules as `live`.
    private var desiredCountdown = false
    private var desiredWing: CGFloat { IslandLayout.wingWidth(live: desiredLive, countdown: desiredCountdown) }


    init() {
        hostingView = ClickHostingView(rootView: IslandView(
            state: state, media: media, notch: .zero, hasNotch: false,
            debug: Self.debug, hitOpacity: Self.hitOpacity, onCommand: { _ in }, onSeek: { _ in }, onSettings: {}))
        hostingView.frame = trackingView.bounds
        hostingView.autoresizingMask = [.width, .height]
        trackingView.addSubview(hostingView)

        state.onArtworkChange = { [weak media] trackID, url in
            media?.artworkCache.show(trackID: trackID, url: url)
        }

        hover = HoverController(scheduler: DispatchScheduler()) { [weak self] effect in
            self?.perform(effect)
        }
        hover.onPhaseChange = { [weak self] from, to in
            Log.hover.debug("hover \(String(describing: from), privacy: .public) -> \(String(describing: to), privacy: .public)")
            guard let self else { return }
            self.state.dragHovering = (to == .dragHovering)
            if to != .dragHovering { self.state.veilOverTile = false }
        }
        trackingView.onPointer = { [weak self] inside in
            self?.hover.pointer(inside: inside)
        }
        trackingView.onScroll = { [weak self] delta in self?.scrolled(delta) }
        trackingView.onDragEvent = { [weak self] in self?.shelfDrag($0) }
        trackingView.onDrop = { [weak self] entries in
            self?.shelfService?.drop(entries) ?? ShelfAddResult(added: 0, refused: 0)
        }
        trackingView.onDragLocation = { [weak self] point in
            guard let self else { return }
            let over = point.map(ShelfLayout.isOverVeilTile) ?? false
            if self.state.veilOverTile != over { self.state.veilOverTile = over }
        }
    }

    private var scrollStepper = ScrollStepper()

    /// Scrolling over the open island steps to the next or previous section, with the slide.
    private func scrolled(_ delta: CGFloat) {
        guard state.mode == .expanded, !state.dragHovering else { return }
        guard let step = scrollStepper.feed(delta: delta, at: ProcessInfo.processInfo.systemUptime) else { return }
        _ = withAnimation(SectionMotion.slide) { state.step(step) }
    }

    /// Desired live flag from Spotify. Never changes the frame directly: the hover
    /// machine decides when the panel is small and answers with `.shrinkPanel`.
    func setLive(_ live: Bool) {
        guard live != desiredLive else { return }
        desiredLive = live
        Log.layout.info("live desired=\(live, privacy: .public)")
        hover.idleGeometryChanged()
    }

    /// Desired Focus countdown wing, from the timer service. Applied like `setLive`.
    func setFocusCountdown(_ shown: Bool) {
        guard shown != desiredCountdown else { return }
        desiredCountdown = shown
        Log.layout.info("countdown desired=\(shown, privacy: .public)")
        hover.idleGeometryChanged()
    }

    func showPeek(_ item: PeekItem, duration: Duration) -> Bool {
        let previous = state.peek
        let replacesVisiblePeek = state.mode == .peek
        state.peek = item
        guard hover.peek(duration: duration) else {
            state.peek = previous
            Log.peek.info("peek dropped")
            return false
        }
        // Replacing visible content restarts the timer without another entrance animation.
        if replacesVisiblePeek { logPeekShown(item) }
        return true
    }

    func place(on display: DisplayDescriptor?) {
        guard let display else {
            hover.reset()
            panel?.orderOut(nil)
            Log.display.info("display none: panel hidden")
            return
        }
        let panel = ensurePanel()
        notch = display.notchRect
        hasNotch = display.hasNotch
        let r = notch
        Log.display.info("display built-in notch=\(display.hasNotch, privacy: .public) rect=\(r.minX, format: .fixed(precision: 1), privacy: .public),\(r.minY, format: .fixed(precision: 1), privacy: .public),\(r.width, format: .fixed(precision: 1), privacy: .public),\(r.height, format: .fixed(precision: 1), privacy: .public)")
        hostingView.rootView = IslandView(
            state: state, media: media, notch: notch, hasNotch: hasNotch,
            debug: Self.debug, hitOpacity: Self.hitOpacity,
            onCommand: { [weak self] in self?.handle($0) },
            onSeek: { [weak self] in self?.onSeek?($0) },
            onSettings: { [weak self] in self?.openSettings() }, camera: camera, calendar: calendar?.coordinator, email: email, focus: focus,
            shelf: shelfService?.store, shelfService: shelfService,
            onShelfDragStarted: { [weak self] in self?.shelfDragOutStarted() })
        hover.reset()
        applyIdleGeometry(animated: false) // always re-applied, even if unchanged
        panel.orderFrontRegardless()
    }

    private func handle(_ command: SpotifyCommand) {
        Log.spotify.info("spotify command \(command.rawValue, privacy: .public) active=\(NSApp.isActive, privacy: .public) key=\(self.panel?.isKeyWindow ?? false, privacy: .public)")
        onCommand?(command)
    }

    /// Drag events from the shelf service (fake driver now, the drop destination view in Task 8).
    func shelfDrag(_ event: ShelfDragEvent) {
        switch event {
        case .entered: hover.dragEntered()
        case .exited: hover.dragExited()
        case .ended(let dropped): hover.dragEnded(dropped: dropped)
        }
    }

    /// A chip drag-out began: the drag never reaches the hover machine (OwnDrag filters it), so collapse
    /// the island through the normal pointer path.
    func shelfDragOutStarted() {
        hover.pointer(inside: false)
    }

    private func openSettings() {
        Log.settings.info("settings gear clicked active=\(NSApp.isActive, privacy: .public) key=\(self.panel?.isKeyWindow ?? false, privacy: .public)")
        onSettings?()
    }

    private func ensurePanel() -> NotchPanel {
        if let panel { return panel }
        let p = NotchPanel(contentRect: .zero)
        p.contentView = trackingView
        panel = p
        return p
    }

    private func perform(_ effect: HoverEffect) {
        switch effect {
        case .growPanel:
            setPanelFrame(.expanded)
        case .growPanelForPeek:
            setPanelFrame(.peek)
        case .shrinkPanel:
            applyIdleGeometry(animated: true)
        case .setHotRegion(let r):
            region = r
            refreshHotRect()
        case .animatePeekIn:
            withAnimation(Self.spring) { state.mode = .peek }
            if let item = state.peek { logPeekShown(item) }
        case .animateExpand:
            let target = state.peek?.targetTab
            withAnimation(Self.spring) {
                dismissPeek()
                if let target { state.selectedTab = target }
                state.mode = .expanded
            }
            let content = String(describing: state.content)
            Log.layout.info("island content=\(content, privacy: .public)")
            onIslandOpened?()
        case .animateCollapse(let generation):
            withAnimation(Self.spring, completionCriteria: .removed) {
                dismissPeek()
                state.mode = .collapsed
            } completion: { [weak self] in
                self?.hover.collapseFinished(generation: generation)
            }
        case .snapCollapsed:
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                dismissPeek()
                state.mode = .collapsed
            }
        case .startTimer, .cancelTimer:
            break // consumed by HoverController
        }
    }

    private func logPeekShown(_ item: PeekItem) {
        switch item {
        case .email:
            Log.peek.info("peek shown email")
        case .focus:
            Log.peek.info("peek shown focus")
        case .device(let device):
            Log.peek.info("peek shown \(device.kind.rawValue, privacy: .public)")
        }
    }

    func clearEmailPeek() {
        guard case .email = state.peek else { return }
        hover.reset()
    }

    private func dismissPeek() {
        guard state.peek != nil else { return }
        state.peek = nil
        Log.peek.info("peek dismissed")
    }

    /// Spike 3 `growThenAnimate`: turning live on grows the frame first, then animates the
    /// wings in; turning it off snaps the wings out, then shrinks the frame.
    private func applyIdleGeometry(animated: Bool) {
        guard panel != nil else { return } // `place` applies it once the panel exists
        let target = desiredWing
        let applied = state.wingWidth
        func apply() { state.live = desiredLive; state.countdownShown = desiredCountdown }
        if target > applied {
            setPanelFrame(.idle)
            if animated {
                withAnimation(Self.spring) { apply() }
            } else {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { apply() }
            }
            refreshHotRect()
        } else if target < applied {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { apply() }
            setPanelFrame(.idle)
        } else {
            if state.live != desiredLive || state.countdownShown != desiredCountdown {
                withAnimation(animated ? Self.spring : nil) { apply() }
            }
            setPanelFrame(.idle)
        }
    }

    private func setPanelFrame(_ kind: FrameKind) {
        let frame = switch kind {
        case .idle, .expanded:
            IslandLayout.panelFrame(notch: notch, live: desiredWing > 0, wing: desiredWing, expanded: kind == .expanded)
        case .peek:
            IslandLayout.peekPanelFrame(notch: notch)
        }
        // Settle the new container before starting the shape's spring. Otherwise
        // SwiftUI can animate the pending resize/recentering along with the shape,
        // making an opening look like it sweeps sideways from the old narrow frame.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            panel?.setFrame(frame, display: false, animate: false)
            trackingView.layoutSubtreeIfNeeded()
            hostingView.layoutSubtreeIfNeeded()
        }
        Log.layout.info("frame \(kind.rawValue, privacy: .public) x=\(frame.minX, format: .fixed(precision: 1), privacy: .public) y=\(frame.minY, format: .fixed(precision: 1), privacy: .public) w=\(frame.width, format: .fixed(precision: 1), privacy: .public) h=\(frame.height, format: .fixed(precision: 1), privacy: .public) live=\(self.desiredWing > 0, privacy: .public)")
        refreshHotRect()
    }

    /// The idle hot rect follows the TARGET live flag (Spike 3), so a new wing is hoverable at once.
    private func refreshHotRect() {
        trackingView.hotRect = IslandLayout.hotRect(region, notch: notch, live: desiredWing > 0, wing: desiredWing, panelFrame: panel?.frame ?? .zero)
    }
}
