import Foundation
import Testing
@testable import ShimaCore

@MainActor private final class EmailStub: EmailClient {
    let providerName = "Test provider"
    let configured = true
    var account: EmailAccount? = .init(address: "alex@example.com", provider: "Test provider")
    var failure: EmailFailure?
    var calls = 0
    var pending: CheckedContinuation<EmailSnapshot, Error>?
    var hold = false
    var next = EmailSnapshot(messages: [], unreadCount: 0, cursor: "1")
    func restore() async throws -> EmailAccount? { account }
    func connect() async throws -> EmailAccount { account! }
    func cancelConnection() {}
    func disconnect() throws { account = nil }
    func inboxURL(for account: EmailAccount) -> URL { URL(string: "https://example.com/inbox")! }
    func snapshot(after cursor: String?) async throws -> EmailSnapshot {
        calls += 1
        if hold { return try await withCheckedThrowingContinuation { pending = $0 } }
        if let failure { throw failure }
        return next
    }
}

@MainActor struct EmailCoordinatorTests {
    private func message(_ id: String) -> EmailMessage {
        .init(id: id, sender: "Ana", subject: "Review", received: Date(), url: URL(string: "https://example.com/\(id)")!)
    }
    private func started(_ client: EmailStub) async -> EmailCoordinator {
        let model = EmailCoordinator(client: client); model.start()
        for _ in 0..<100 { await Task.yield(); if model.account != nil { break } }
        return model
    }
    @Test func baselineSilentAndArrivalsDeduplicated() async {
        let client = EmailStub(), old = message("old"), new = message("new")
        client.next = .init(messages: [old], unreadCount: 1, cursor: "1", arrivals: [old])
        let model = await started(client)
        var arrivals: [EmailMessage] = []
        model.onArrivals = { arrivals += $0 }
        await model.refresh()
        #expect(arrivals.isEmpty && model.messages == [old])
        client.next = .init(messages: [new, old], unreadCount: 2, cursor: "2", arrivals: [new])
        await model.refresh(); await model.refresh()
        #expect(arrivals == [new]); #expect(model.hasNewMail)
        model.setContext(available: true, visible: true)
        #expect(!model.hasNewMail)
    }
    @Test func offlineKeepsListAndRevocationHidesIt() async {
        let client = EmailStub(); client.next = .init(messages: [message("old")], unreadCount: 1, cursor: "1")
        let model = await started(client); await model.refresh()
        client.failure = .unavailable; await model.refresh()
        #expect(model.status == .offline && model.messages.count == 1)
        #expect(model.retryDelay == .seconds(120))
        client.failure = nil; await model.refresh()
        #expect(model.status == .ready && model.retryDelay == .seconds(60))
        client.failure = .needsSignIn; await model.refresh()
        #expect(model.status == .needsSignIn && model.messages.isEmpty && model.unreadCount == 0)
        let calls = client.calls; await model.refresh(); #expect(client.calls == calls)
    }
    @Test func disconnectDiscardsLateNetworkResult() async {
        let client = EmailStub(), model = await started(client)
        client.hold = true
        let refresh = Task { await model.refresh() }
        for _ in 0..<100 { await Task.yield(); if client.pending != nil { break } }
        #expect(client.pending != nil)
        model.disconnect()
        client.pending?.resume(returning: .init(messages: [message("late")], unreadCount: 1, cursor: "2"))
        await refresh.value
        #expect(model.status == .disconnected && model.account == nil && model.messages.isEmpty)
    }
    @Test func lockStopsWorkAndLateResults() async {
        let client = EmailStub(), model = await started(client)
        model.setContext(available: false, visible: false)
        await model.refresh(); #expect(client.calls == 0)
        model.setContext(available: true, visible: false)
        await model.refresh(); #expect(client.calls == 1)
    }
    @Test func lockInvalidatesAnInFlightResult() async {
        let client = EmailStub(), model = await started(client)
        client.hold = true
        let refresh = Task { await model.refresh() }
        for _ in 0..<100 { await Task.yield(); if client.pending != nil { break } }
        #expect(client.pending != nil)
        model.setContext(available: false, visible: false)
        client.pending?.resume(returning: .init(messages: [message("late")], unreadCount: 1, cursor: "2"))
        await refresh.value
        #expect(model.messages.isEmpty && !model.hasNewMail)
        client.hold = false
        model.setContext(available: true, visible: false)
        await model.refresh()
        #expect(model.status == .ready)
    }
    @Test func peekPrivacyAndNavigation() {
        let a = message("a"), b = message("b")
        #expect(EmailPeek(messages: [a], hideDetails: false).title == "Ana")
        #expect(EmailPeek(messages: [a], hideDetails: true).title == "New email")
        #expect(EmailPeek(messages: [a, b], hideDetails: true).subtitle == "In your inbox")
        #expect(PeekItem.email(.init(messages: [a], hideDetails: false)).targetTab == .email)
    }
}
