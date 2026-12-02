import CoreGraphics

/// Content geometry in the expanded island's local, top-left coordinates.
public enum NowPlayingLayout {
    public static let artwork = CGRect(x: 18, y: 50, width: 104, height: 104)
    public static let artworkRadius: CGFloat = 12
    public static let column = CGRect(x: 140, y: 48, width: 282, height: 140)
    public static let sourceTop: CGFloat = 48
    public static let titleTop: CGFloat = 72
    public static let artistTop: CGFloat = 94
    public static let progressTop: CGFloat = 123
    public static let timesTop: CGFloat = 132
    public static let titleSize: CGFloat = 16
    public static let artistSize: CGFloat = 12
    public static let timesSize: CGFloat = 10
    public static let progressHeight: CGFloat = 3

    public static let titleWidth: CGFloat = column.width
    public static var titleRect: CGRect { CGRect(x: column.minX, y: titleTop, width: titleWidth, height: 20) }

    /// Header tab icons, upper left of the open island in the menu-bar-height strip left of the notch
    /// (the notch occupies x 130.5..309.5 of the 440 pt island): one icon per tab in `IslandTab.allCases`
    /// order (Home, Music, Camera, Calendar, Email). 22 x 22 pt hit areas on a 24 pt pitch starting at x 12 with a 14 pt
    /// outlined glyph, matching mockup/index.html. The last icon ends at x 130, clear of the notch.
    public static let headerPitch: CGFloat = 24
    public static let tabIcon = CGRect(x: 12, y: 5, width: 22, height: 22)

    public static func tabRect(_ tab: IslandTab) -> CGRect {
        let index = IslandTab.allCases.firstIndex(of: tab) ?? 0
        return tabIcon.offsetBy(dx: CGFloat(index) * headerPitch, dy: 0)
    }

    /// Icon `slot` (0...4) of the header strip, left to right. Five slots fit left of the notch; the strip shows the pinned
    /// sections plus the open one (`IslandSections.visible`).
    public static func tabRect(slot: Int) -> CGRect { tabIcon.offsetBy(dx: CGFloat(slot) * headerPitch, dy: 0) }

    /// All-sections button (three dots): right wing, one pitch left of the gear, clear of the equalizer (ends about x 367).
    public static var moreButton: CGRect { settingsButton.offsetBy(dx: -headerPitch, dy: 0) }

    /// The all-sections grid under the dots button: 3 columns of 62 pt cells, right-aligned to the dots button.
    public static let moreGridWidth: CGFloat = 208
    public static let moreCell = CGSize(width: 64, height: 56)
    public static func moreGrid(count: Int) -> CGRect {
        let rows = max(1, (count + 2) / 3)
        let h = CGFloat(rows) * moreCell.height + 16
        return CGRect(x: moreButton.maxX - moreGridWidth, y: 34, width: moreGridWidth, height: h)
    }

    /// Cell `index` (section order) inside the grid from `moreGrid(count:)`: 8 pt padding, 3 columns.
    public static func moreCellRect(index: Int, count: Int) -> CGRect {
        let grid = moreGrid(count: count)
        return CGRect(x: grid.minX + 8 + CGFloat(index % 3) * moreCell.width, y: grid.minY + 8 + CGFloat(index / 3) * moreCell.height,
                      width: moreCell.width, height: moreCell.height)
    }

    /// Settings gear: right wing of the expanded header only (the left strip holds the tabs).
    public static let settingsButton = CGRect(x: IslandLayout.expanded.width - 12 - 22, y: 5, width: 22, height: 22)

    /// Camera tab, as in the mockup: the preview on the left, a column of Live / Mirror / Switch camera / Close / note on the right.
    public static let cameraPreview = CGRect(x: 14, y: 40, width: 298, height: 146)
    public static let cameraLive = CGRect(x: 322, y: 40, width: 104, height: 16)
    public static let cameraMirror = CGRect(x: 322, y: 61, width: 104, height: 30)
    public static let cameraSwitch = CGRect(x: 322, y: 96, width: 104, height: 30)
    public static let cameraClose = CGRect(x: 322, y: 131, width: 104, height: 30)
    public static let cameraNote = CGRect(x: 322, y: 165, width: 104, height: 21)

    /// Centre in global top-left CG points; topY is the screen's top edge.
    public static func settingsButtonCenter(notchMidX: CGFloat, topY: CGFloat) -> CGPoint {
        CGPoint(x: notchMidX - IslandLayout.expanded.width / 2 + settingsButton.midX, y: topY + settingsButton.midY)
    }

    /// The three controls span 116 pt and are centred in the text column (x 223..339 of the 440 pt island).
    public static let controlsMinX: CGFloat = column.midX - 58

    public static func controlRect(_ command: SpotifyCommand) -> CGRect {
        switch command {
        case .previous: CGRect(x: controlsMinX, y: 157, width: 28, height: 28)
        case .playPause: CGRect(x: controlsMinX + 42, y: 155, width: 32, height: 32)
        case .next: CGRect(x: controlsMinX + 88, y: 157, width: 28, height: 28)
        }
    }

    /// Centre in global top-left CG points; topY is the screen's top edge.
    public static func controlCenter(_ command: SpotifyCommand, notchMidX: CGFloat, topY: CGFloat) -> CGPoint {
        let rect = controlRect(command)
        return CGPoint(x: notchMidX - IslandLayout.expanded.width / 2 + rect.midX, y: topY + rect.midY)
    }

    public static let miniArtwork = CGSize(width: 20, height: 20)
    public static let miniArtworkRadius: CGFloat = 5
    public static let equalizer = CGSize(width: 16, height: 14)
    public static let barWidth: CGFloat = 2.5
    public static let barGap: CGFloat = 2
    public static let barCount = 4
}
