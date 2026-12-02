import AppKit
import SwiftUI
import ShimaCore

/// Offscreen renders of the header strip: pinned icons, an unpinned open section, the all-sections grid.
@main struct RenderNav {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let output = CommandLine.arguments.dropFirst().first ?? ".build/nav-renders"
        try! FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let size = CGSize(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height)
        func island(_ tab: IslandTab, grid: Bool, email: Bool = false) -> some View {
            let state = AppState()
            state.mode = .expanded
            state.selectedTab = tab
            state.moreOpen = grid
            state.emailHasNewMail = email
            return IslandView(state: state, media: IslandMedia(), notch: CGRect(x: 130.5, y: 0, width: 179, height: 32), hasNotch: true,
                              debug: false, hitOpacity: 0, onCommand: { _ in }, onSettings: {})
                .frame(width: size.width, height: size.height)
        }
        render(island(.music, grid: false), name: "strip-default", size: size, output: output)
        render(island(.camera, grid: false), name: "strip-camera-open", size: size, output: output)
        render(island(.music, grid: true, email: true), name: "grid", size: size, output: output)
    }
    @MainActor static func render<V: View>(_ view: V, name: String, size: CGSize, output: String) {
        let host = NSHostingView(rootView: view.background(Color(white: 0.2)).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(output)/\(name).png"))
        print("rendered \(name)")
        window.close()
    }
}
