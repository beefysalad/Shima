import AppKit
import SwiftUI
import ShimaCore

@main struct RenderEmail {
    @MainActor static func main() async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let output = CommandLine.arguments.dropFirst().first ?? ".build/email-renders"
        try! FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let island = IslandPanelController()
        let defaults = UserDefaults(suiteName: "local.shima.email-render")!
        defer { defaults.removePersistentDomain(forName: "local.shima.email-render") }
        let fake = FakeEmailClient()
        let service = EmailService(island: island, environment: ["SHIMA_FAKE_EMAIL": "1"], defaults: defaults, fakeClient: fake)
        let model = service.coordinator
        model.start()
        for _ in 0..<100 { await Task.yield(); if model.account != nil { break } }
        await model.refresh()
        render(EmailContent(service: service), name: "inbox", size: CGSize(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height), output: output)
        render(EmailSettingsContent(service: service).padding(20), name: "settings", size: CGSize(width: 630, height: 540), output: output)
        let state = AppState(); state.mode = .peek
        state.peek = .email(EmailPeek(messages: model.messages.prefix(3).map { $0 }, hideDetails: false))
        render(PeekContent(state: state), name: "peek-burst", size: CGSize(width: IslandLayout.peek.width, height: IslandLayout.peek.height), output: output)
        state.peek = .email(EmailPeek(messages: model.messages.prefix(1).map { $0 }, hideDetails: true))
        render(PeekContent(state: state), name: "peek-private", size: CGSize(width: IslandLayout.peek.width, height: IslandLayout.peek.height), output: output)
        fake.failure = .unavailable
        await model.refresh()
        render(EmailContent(service: service), name: "offline", size: CGSize(width: 440, height: 200), output: output)
        fake.failure = nil; fake.messages = []
        await model.refresh()
        render(EmailContent(service: service), name: "empty", size: CGSize(width: 440, height: 200), output: output)
        fake.failure = .needsSignIn
        await model.refresh()
        render(EmailContent(service: service), name: "reconnect", size: CGSize(width: 440, height: 200), output: output)
        model.disconnect()
        render(EmailContent(service: service), name: "disconnected", size: CGSize(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height), output: output)
        service.shutdown()
    }
    @MainActor static func render<V: View>(_ view: V, name: String, size: CGSize, output: String) {
        let host = NSHostingView(rootView: view.background(Color.black).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(output)/\(name).png"))
        print("rendered \(name) \(host.bounds.size)")
        window.close()
    }
}
