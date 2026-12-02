import CoreGraphics

public struct IslandShapeMetrics: Equatable, Sendable {
    public var width: CGFloat
    public var height: CGFloat
    public var bottomRadius: CGFloat
    public var earRadius: CGFloat

    public init(width: CGFloat, height: CGFloat, bottomRadius: CGFloat, earRadius: CGFloat) {
        self.width = width
        self.height = height
        self.bottomRadius = bottomRadius
        self.earRadius = earRadius
    }
}

public enum IslandMode: Equatable, Sendable {
    case collapsed, peek, expanded
}

public enum HotRegion: Equatable, Sendable {
    case idle, peek, expanded
}

public enum IslandLayout {
    public static let peek = IslandShapeMetrics(width: 340, height: 76, bottomRadius: 22, earRadius: 10)
    public static let expanded = IslandShapeMetrics(width: 440, height: 200, bottomRadius: 24, earRadius: 10)
    public static let collapsedBottomRadius: CGFloat = 9
    public static let hoverMargin: CGFloat = 8
    public static let liveWingWidth: CGFloat = 33
    /// Wing width while the Focus countdown shows: room for `24:59`, plus the equalizer when music is live too.
    public static let countdownWingWidth: CGFloat = 52
    public static let countdownWithMusicWingWidth: CGFloat = 72

    /// 0 when no wing shows. Both wings are the same width so the island stays centred on the notch.
    public static func wingWidth(live: Bool, countdown: Bool) -> CGFloat {
        switch (live, countdown) {
        case (false, false): 0
        case (true, false): liveWingWidth
        case (false, true): countdownWingWidth
        case (true, true): countdownWithMusicWingWidth
        }
    }

    public static func collapsedMetrics(notch: CGRect, live: Bool = false, wing: CGFloat = liveWingWidth) -> IslandShapeMetrics {
        IslandShapeMetrics(width: notch.width + (live ? 2 * wing : 0), height: notch.height, bottomRadius: collapsedBottomRadius, earRadius: 0)
    }

    public static func metrics(for mode: IslandMode, notch: CGRect, live: Bool = false, wing: CGFloat = liveWingWidth) -> IslandShapeMetrics {
        switch mode {
        case .collapsed: collapsedMetrics(notch: notch, live: live, wing: wing)
        case .peek: peek
        case .expanded: expanded
        }
    }

    public static func idleFrame(notch: CGRect, live: Bool = false, wing: CGFloat = liveWingWidth) -> CGRect {
        live ? notch.insetBy(dx: -wing, dy: 0) : notch
    }

    public static func panelFrame(notch: CGRect, live: Bool = false, wing: CGFloat = liveWingWidth, expanded: Bool) -> CGRect {
        guard expanded else { return idleFrame(notch: notch, live: live, wing: wing) }
        return panelFrame(notch: notch, metrics: Self.expanded)
    }

    public static func peekPanelFrame(notch: CGRect) -> CGRect {
        panelFrame(notch: notch, metrics: peek)
    }

    private static func panelFrame(notch: CGRect, metrics: IslandShapeMetrics) -> CGRect {
        let width = metrics.width + 2 * metrics.earRadius + 2 * hoverMargin
        let height = metrics.height + hoverMargin
        return CGRect(x: notch.midX - width / 2, y: notch.maxY - height, width: width, height: height)
    }

    /// Returns the hot region in panel-local coordinates.
    /// - Parameter live: The TARGET live state for idle geometry, independent of
    ///   whether the wings have been applied or animated in. Pass the target when
    ///   resizing the panel so a newly added wing is immediately hoverable.
    public static func hotRect(_ region: HotRegion, notch: CGRect, live: Bool = false, wing: CGFloat = liveWingWidth, panelFrame: CGRect) -> CGRect {
        switch region {
        case .idle:
            idleFrame(notch: notch, live: live, wing: wing).offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY)
        case .peek, .expanded:
            CGRect(origin: .zero, size: panelFrame.size)
        }
    }
}
