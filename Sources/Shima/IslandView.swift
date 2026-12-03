import SwiftUI
import ShimaCore

struct IslandShape: Shape {
    var metrics: IslandShapeMetrics

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            .init(.init(metrics.width, metrics.height), .init(metrics.bottomRadius, metrics.earRadius))
        }
        set {
            metrics = IslandShapeMetrics(
                width: newValue.first.first, height: newValue.first.second,
                bottomRadius: newValue.second.first, earRadius: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        Path(IslandPath.make(in: rect, metrics: metrics))
    }
}

struct IslandView: View {
    let state: AppState
    let media: IslandMedia
    let notch: CGRect
    let hasNotch: Bool
    let debug: Bool
    let hitOpacity: Double
    let onCommand: @MainActor (SpotifyCommand) -> Void
    var onSeek: @MainActor (TimeInterval) -> Void = { _ in }
    let onSettings: @MainActor () -> Void
    var camera: CameraService? = nil
    var calendar: CalendarCoordinator? = nil
    var email: EmailService? = nil
    var focus: FocusService? = nil
    var shelf: ShelfStore? = nil
    var shelfService: ShelfService? = nil
    var onShelfDragStarted: @MainActor () -> Void = {}

    /// Music stays in the hierarchy; when another section is open it sits just above or below, like the sliding sections.
    private var musicOffset: CGFloat {
        guard state.mode == .expanded, state.selectedTab != .music else { return 0 }
        return IslandSections.direction(from: .music, to: state.selectedTab) > 0 ? -SectionMotion.distance : SectionMotion.distance
    }

    private var fill: Color {
        if debug { return Color.red.opacity(0.85) }
        if state.mode == .collapsed && !hasNotch && state.wingWidth == 0 {
            return Color.black.opacity(hitOpacity == 0 ? 0.001 : hitOpacity)
        }
        return Color.black
    }

    var body: some View {
        ZStack(alignment: .top) {
            if state.mode == .expanded && hitOpacity > 0 {
                Rectangle().fill(Color.black.opacity(hitOpacity))
            }
            IslandShape(metrics: IslandLayout.metrics(for: state.mode, notch: notch, live: state.wingWidth > 0, wing: state.wingWidth))
                .fill(fill)
            WingsView(state: state, media: media, notchWidth: notch.width, focusTimer: focus?.timer)
            if debug {
                Rectangle().strokeBorder(Color.red.opacity(0.6), lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            NowPlayingView(state: state, media: media, onCommand: onCommand, onSeek: onSeek)
                .offset(y: musicOffset)
                .opacity(state.mode == .expanded && state.selectedTab == .music ? 1 : 0)
                .allowsHitTesting(state.mode == .expanded && state.selectedTab == .music)
        }
        .overlay(alignment: .top) {
            if state.mode == .expanded && state.selectedTab == .home, let shelf {
                HomeContent(shelf: shelf, status: shelfService?.status.map { ($0, shelfService?.statusWarn ?? false) }, onDragStarted: onShelfDragStarted)
                    .transition(.tabSlide(state.tabDirection))
            }
        }
        .overlay(alignment: .top) {
            if state.mode == .expanded && state.selectedTab == .camera, let camera {
                CameraContent(service: camera, state: state)
                    .transition(.tabSlide(state.tabDirection))
            }
        }
        .overlay(alignment: .top) {
            if state.mode == .expanded && state.selectedTab == .calendar, let calendar {
                CalendarContent(coordinator: calendar)
                    .transition(.tabSlide(state.tabDirection))
            }
        }
        .overlay(alignment: .top) {
            if state.mode == .expanded && state.selectedTab == .email, let email {
                EmailContent(service: email)
                    .transition(.tabSlide(state.tabDirection))
            }
        }
        .overlay(alignment: .top) {
            if state.mode == .expanded && state.selectedTab == .focus, let focus {
                FocusContent(service: focus)
                    .transition(.tabSlide(state.tabDirection))
            }
        }
        .overlay(alignment: .top) {
            PeekContent(state: state)
        }
        .overlay(alignment: .top) {
            if state.dragHovering && state.mode == .expanded {
                ShelfVeil(count: shelf?.items.count ?? 0, isFull: shelf?.isFull ?? false, overTile: state.veilOverTile)
            }
        }
        .overlay(alignment: .top) {
            SectionPager(state: state)
                .opacity(state.mode == .expanded ? 1 : 0)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            if state.mode == .expanded && state.moreOpen {
                SectionGrid(state: state, shelfHasItems: !(shelf?.items.isEmpty ?? true))
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .overlay(alignment: .top) {
            HeaderTabIcon(state: state, shelf: shelf, onSettings: onSettings)
                .opacity(state.mode == .expanded ? 1 : 0)
                .allowsHitTesting(state.mode == .expanded)
        }
    }
}

/// Outlined 24-unit glyphs copied from mockup/index.html (stroke 1.7, round caps and joins).
enum HeaderGlyph { case home, music, camera, calendar, email, focus, gear, more }

struct HeaderGlyphShape: Shape {
    let glyph: HeaderGlyph

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: rect.minX + (x - r) * k, y: rect.minY + (y - r) * k, width: 2 * r * k, height: 2 * r * k) }
        var path = Path()
        switch glyph {
        case .home:
            path.move(to: p(4, 11)); path.addLine(to: p(12, 4)); path.addLine(to: p(20, 11)); path.addLine(to: p(20, 20))
            path.addLine(to: p(15, 20)); path.addLine(to: p(15, 14)); path.addLine(to: p(9, 14)); path.addLine(to: p(9, 20))
            path.addLine(to: p(4, 20)); path.closeSubpath()
        case .more:
            for x: CGFloat in [6, 12, 18] { path.addEllipse(in: circle(x, 12, 1.3)) }
        case .gear:
            path.addEllipse(in: circle(12, 12, 3.2))
            let pts: [(CGFloat, CGFloat)] = [(19.4, 13.5), (19.4, 10.5), (21.4, 8.9), (19.4, 5.5), (17, 6.5), (14.4, 5), (14, 2.5), (10, 2.5),
                (9.6, 5), (7, 6.5), (4.6, 5.5), (2.6, 8.9), (4.6, 10.5), (4.6, 13.5), (2.6, 15.1), (4.6, 18.5), (7, 17.5), (9.6, 19),
                (10, 21.5), (14, 21.5), (14.4, 19), (17, 17.5), (19.4, 18.5), (21.4, 15.1)]
            path.move(to: p(pts[0].0, pts[0].1))
            for pt in pts.dropFirst() { path.addLine(to: p(pt.0, pt.1)) }
            path.closeSubpath()
        case .music:
            path.move(to: p(9, 18)); path.addLine(to: p(9, 6)); path.addLine(to: p(19, 4)); path.addLine(to: p(19, 16))
            path.addEllipse(in: circle(6.5, 18, 2.5)); path.addEllipse(in: circle(16.5, 16, 2.5))
        case .camera:
            path.move(to: p(4, 8)); path.addLine(to: p(7, 8)); path.addLine(to: p(8.5, 6)); path.addLine(to: p(15.5, 6))
            path.addLine(to: p(17, 8)); path.addLine(to: p(20, 8)); path.addLine(to: p(20, 19)); path.addLine(to: p(4, 19)); path.closeSubpath()
            path.addEllipse(in: circle(12, 13, 3.5))
        case .email:
            path.addRoundedRect(in: CGRect(x: rect.minX + 3.5 * k, y: rect.minY + 5.5 * k, width: 17 * k, height: 13 * k), cornerSize: CGSize(width: 2.5 * k, height: 2.5 * k))
            path.move(to: p(4.5, 7.5)); path.addLine(to: p(12, 13.5)); path.addLine(to: p(19.5, 7.5))
        case .focus:
            path.addEllipse(in: circle(12, 13.5, 7.5))
            path.move(to: p(12, 9.5)); path.addLine(to: p(12, 13.5)); path.addLine(to: p(14.5, 15.5))
            path.move(to: p(9.5, 3)); path.addLine(to: p(14.5, 3))
        case .calendar:
            path.addRoundedRect(in: CGRect(x: rect.minX + 4 * k, y: rect.minY + 5 * k, width: 16 * k, height: 15 * k),
                                cornerSize: CGSize(width: 2.5 * k, height: 2.5 * k))
            path.move(to: p(4, 10)); path.addLine(to: p(20, 10))
            path.move(to: p(9, 3)); path.addLine(to: p(9, 7))
            path.move(to: p(15, 3)); path.addLine(to: p(15, 7))
        }
        return path
    }
}

/// The header, as in the mockup: Home, Music, Camera, Calendar left of the notch and the Settings gear in the right wing.
/// Island-sized overlay, so it never changes the layout.
struct HeaderTabIcon: View {
    let state: AppState
    var shelf: ShelfStore? = nil
    let onSettings: @MainActor () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(visibleTabs.enumerated()), id: \.element) { slot, tab in
                headerButton(Self.glyph(for: tab), rect: NowPlayingLayout.tabRect(slot: slot),
                             selected: state.selectedTab == tab, label: accessibilityLabel(for: tab)) {
                    withAnimation(SectionMotion.slide) { state.select(tab) }
                    Log.camera.info("camera tab clicked tab=\(tab.rawValue, privacy: .public) active=\(NSApp.isActive, privacy: .public)")
                }
            }
            if let slot = visibleTabs.firstIndex(of: .email), state.emailHasNewMail || state.emailNeedsSignIn {
                Circle().fill(state.emailNeedsSignIn ? Color.red : Color.blue).frame(width: 4, height: 4)
                    .position(x: NowPlayingLayout.tabRect(slot: slot).maxX - 3, y: NowPlayingLayout.tabRect(slot: slot).minY + 3)
                    .allowsHitTesting(false)
            }
            if let slot = visibleTabs.firstIndex(of: .focus), let phase = state.focusBadge {
                Circle().fill(FocusColors.color(for: phase)).frame(width: 4, height: 4)
                    .position(x: NowPlayingLayout.tabRect(slot: slot).maxX - 3, y: NowPlayingLayout.tabRect(slot: slot).minY + 3)
                    .allowsHitTesting(false)
            }
            if let shelf, !shelf.items.isEmpty, visibleTabs.contains(.home) {
                Circle().fill(Color(red: 134 / 255, green: 174 / 255, blue: 247 / 255))
                    .frame(width: ShelfLayout.homeDot.width, height: ShelfLayout.homeDot.height)
                    .help(ShelfText.homeDotTooltip)
                    .accessibilityLabel(ShelfText.homeDotTooltip)
                    .allowsHitTesting(false)
                    .position(x: ShelfLayout.homeDot.midX, y: ShelfLayout.homeDot.midY)
            }
            headerButton(.more, rect: NowPlayingLayout.moreButton, selected: state.moreOpen, label: "All sections") {
                withAnimation(SectionMotion.grid) { state.moreOpen.toggle() }
            }
            .accessibilityValue(state.moreOpen ? "open" : "closed")
            if let color = hiddenBadgeColor(shelfHasItems: !(shelf?.items.isEmpty ?? true)) {
                Circle().fill(color).frame(width: 4, height: 4)
                    .position(x: NowPlayingLayout.moreButton.maxX - 3, y: NowPlayingLayout.moreButton.minY + 3)
                    .allowsHitTesting(false)
            }
            headerButton(.gear, rect: NowPlayingLayout.settingsButton, selected: false, label: SettingsText.windowTitle) { onSettings() }
        }
        .animation(.easeOut(duration: 0.18), value: visibleTabs)
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height, alignment: .topLeading)
    }

    private var visibleTabs: [IslandTab] { IslandSections.visible(pins: state.pinnedTabs, selected: state.selectedTab) }

    /// A badge on the dots button for something new in a section that has no icon right now.
    private func hiddenBadgeColor(shelfHasItems: Bool) -> Color? {
        let hidden = IslandSections.hidden(pins: state.pinnedTabs, selected: state.selectedTab)
        if hidden.contains(.email), state.emailNeedsSignIn { return .red }
        if hidden.contains(.email), state.emailHasNewMail { return .blue }
        if hidden.contains(.focus), let phase = state.focusBadge { return FocusColors.color(for: phase) }
        if hidden.contains(.home), shelfHasItems { return Color(red: 134 / 255, green: 174 / 255, blue: 247 / 255) }
        return nil
    }

    static func glyph(for tab: IslandTab) -> HeaderGlyph {
        switch tab {
        case .home: .home
        case .music: .music
        case .camera: .camera
        case .calendar: .calendar
        case .email: .email
        case .focus: .focus
        }
    }

    private func accessibilityLabel(for tab: IslandTab) -> String {
        guard tab == .email else { return Self.label(for: tab) }
        let status = state.emailNeedsSignIn ? ", sign in required" : (state.emailHasNewMail ? ", new mail" : "")
        return "Email, \(state.emailUnreadCount) unread" + status
    }

    static func label(for tab: IslandTab) -> String {
        switch tab {
        case .home: "Home"
        case .music: "Music"
        case .camera: "Camera"
        case .calendar: "Calendar"
        case .email: "Email"
        case .focus: "Focus"
        }
    }

    private func headerButton(_ glyph: HeaderGlyph, rect r: CGRect, selected: Bool, label: String, action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: {
            HeaderGlyphShape(glyph: glyph)
                .stroke(Color.white.opacity(selected ? 1 : 0.52), style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round))
                .frame(width: 14, height: 14)
                .frame(width: r.width, height: r.height)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(selected ? 0.13 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .position(x: r.midX, y: r.midY)
    }
}

/// Timing and distance of the section slide, shared by clicks, scrolling and the transitions.
enum SectionMotion {
    static let distance: CGFloat = 16
    static let slide = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let grid = Animation.easeOut(duration: 0.18)
}

private struct SlideFade: ViewModifier {
    let dy: CGFloat
    let opacity: Double
    func body(content: Content) -> some View { content.offset(y: dy).opacity(opacity) }
}

extension AnyTransition {
    /// `direction` +1: the section comes in from below and the old one leaves upward; -1 the other way round.
    static func tabSlide(_ direction: Int) -> AnyTransition {
        let d = CGFloat(direction >= 0 ? 1 : -1) * SectionMotion.distance
        return .asymmetric(
            insertion: .modifier(active: SlideFade(dy: d, opacity: 0), identity: SlideFade(dy: 0, opacity: 1)),
            removal: .modifier(active: SlideFade(dy: -d, opacity: 0), identity: SlideFade(dy: 0, opacity: 1)))
    }
}

/// Where you are in the list of sections: a column of small dots on the right edge, the open one stretched.
struct SectionPager: View {
    let state: AppState

    var body: some View {
        VStack(spacing: 6) {
            ForEach(IslandTab.allCases, id: \.self) { tab in
                Capsule()
                    .fill(Color.white.opacity(state.selectedTab == tab ? 1 : 0.3))
                    .frame(width: 4, height: state.selectedTab == tab ? 14 : 4)
            }
        }
        .animation(SectionMotion.slide, value: state.selectedTab)
        .position(x: IslandLayout.expanded.width - 6, y: 34 + (IslandLayout.expanded.height - 34) / 2)
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// Every section in a grid under the dots button. Clicking one opens it; clicking anywhere else closes the grid.
struct SectionGrid: View {
    let state: AppState
    let shelfHasItems: Bool

    var body: some View {
        let grid = NowPlayingLayout.moreGrid(count: IslandTab.allCases.count)
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { withAnimation(SectionMotion.grid) { state.moreOpen = false } }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(NowPlayingLayout.moreCell.width), spacing: 0), count: 3), spacing: 0) {
                ForEach(IslandTab.allCases, id: \.self) { tab in cell(tab) }
            }
            .padding(8)
            .frame(width: grid.width, height: grid.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.105)))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
            .offset(x: grid.minX, y: grid.minY)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("All sections")
        }
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height, alignment: .topLeading)
    }

    private func cell(_ tab: IslandTab) -> some View {
        let selected = state.selectedTab == tab
        return Button {
            withAnimation(SectionMotion.slide) { state.select(tab) }
            Log.camera.info("camera tab clicked tab=\(tab.rawValue, privacy: .public) active=\(NSApp.isActive, privacy: .public)")
        } label: {
            VStack(spacing: 6) {
                HeaderGlyphShape(glyph: HeaderTabIcon.glyph(for: tab))
                    .stroke(Color.white.opacity(selected ? 1 : 0.62), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                    .frame(width: 18, height: 18)
                Text(HeaderTabIcon.label(for: tab)).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(selected ? 1 : 0.62))
            }
            .frame(width: NowPlayingLayout.moreCell.width, height: NowPlayingLayout.moreCell.height)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(selected ? 0.13 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(HeaderTabIcon.label(for: tab))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
