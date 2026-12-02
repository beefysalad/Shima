import AppKit
import Testing
import ShimaCore
@testable import Shima

@Suite(.serialized) @MainActor struct EmailServiceTests {
    @Test func busyIslandKeepsBadgeAndExpandedEmailClearsIt() async {
        let island = IslandPanelController(), fake = FakeEmailClient()
        let name = "local.shima.email-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let service = EmailService(island: island, environment: [:], defaults: defaults, fakeClient: fake, initialAvailability: true)
        service.start()
        defer { service.shutdown() }
        for _ in 0..<200 { await Task.yield(); if service.coordinator.status == .ready { break } }
        #expect(service.coordinator.status == .ready)
        #expect(island.state.peek == nil)
        island.state.mode = .expanded; island.state.selectedTab = .music
        fake.arrive(count: 3); await service.coordinator.refresh()
        #expect(island.state.peek == nil && island.state.emailHasNewMail)
        island.state.selectedTab = .email
        #expect(!island.state.emailHasNewMail)
        fake.arrive(count: 1); await service.coordinator.refresh()
        #expect(!island.state.emailHasNewMail && island.state.peek == nil)
    }
    @Test func collapsedArrivalsMergeAndPrivacyAppliesToVisiblePeek() async {
        let island = IslandPanelController(), fake = FakeEmailClient()
        let name = "local.shima.email-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let service = EmailService(island: island, environment: [:], defaults: defaults, fakeClient: fake, initialAvailability: true)
        service.start(); defer { service.shutdown() }
        for _ in 0..<200 { await Task.yield(); if service.coordinator.status == .ready { break } }
        fake.arrive(count: 1); await service.coordinator.refresh()
        guard case .email(let first) = island.state.peek else { Issue.record("Expected an email peek"); return }
        #expect(first.messages.count == 1)
        fake.arrive(count: 3); await service.coordinator.refresh()
        guard case .email(let burst) = island.state.peek else { Issue.record("Expected a burst peek"); return }
        #expect(burst.messages.count == 4)
        service.hideDetails = true
        guard case .email(let hidden) = island.state.peek else { Issue.record("Expected private peek"); return }
        #expect(hidden.subtitle == "In your inbox")
        service.popupsEnabled = false
        #expect(island.state.peek == nil)
        #expect(defaults.bool(forKey: "email.hideDetails"))
        #expect(!defaults.bool(forKey: "email.popups"))
    }
}
