import Foundation
import Testing
@testable import ShimaCore

private struct OtherError: Error {}

@MainActor private final class LifecycleStub: EmailClient {
    let providerName = "Stub"
    let configured = false
    var account: EmailAccount? = .init(address: "a@example.com", provider: "Stub")
    var restoreError: Error?
    var connectError: Error?
    var disconnectError: Error?
    var snapshotError: Error?
    var next = EmailSnapshot(messages: [], unreadCount: 0, cursor: "1")
    var restores = 0
    func restore() async throws -> EmailAccount? { restores += 1; if let restoreError { throw restoreError }; return account }
    func connect() async throws -> EmailAccount { if let connectError { throw connectError }; return account! }
    func cancelConnection() {}
    func disconnect() throws { if let disconnectError { throw disconnectError } }
    func inboxURL(for account: EmailAccount) -> URL { URL(string: "https://example.com/inbox")! }
    func snapshot(after cursor: String?) async throws -> EmailSnapshot { if let snapshotError { throw snapshotError }; return next }
}

@MainActor @Suite struct EmailCoordinatorLifecycleTests {
    private func message(_ id: String, sender: String = "Ana", subject: String = "Hi") -> EmailMessage {
        .init(id: id, sender: sender, subject: subject, received: Date(), url: URL(string: "https://example.com/\(id)")!)
    }
    private func settle(_ model: EmailCoordinator, until done: @MainActor () -> Bool) async {
        for _ in 0..<200 { await Task.yield(); if done() { return } }
    }

    @Test func failureMessagesAndSubjectFallback() {
        for failure in [EmailFailure.needsSignIn, .unavailable, .configuration, .cancelled, .credentials] {
            #expect(!failure.message.isEmpty)
        }
        #expect(message("a", subject: "").displaySubject == "(No subject)")
    }

    @Test func clientInfoIsForwarded() async {
        let client = LifecycleStub()
        let model = EmailCoordinator(client: client)
        #expect(!model.configured && model.providerName == "Stub" && model.inboxURL == nil)
        model.start()
        await settle(model) { model.account != nil }
        #expect(model.inboxURL?.absoluteString == "https://example.com/inbox" && model.status == .loading)
        model.start()
        #expect(client.restores == 1)
    }

    @Test func restoreWithoutAnAccountOrWithAnErrorReportsIt() async {
        let none = LifecycleStub(); none.account = nil
        let a = EmailCoordinator(client: none); a.start()
        await settle(a) { none.restores == 1 }
        await Task.yield()
        #expect(a.account == nil && a.status == .disconnected && a.errorMessage == nil)

        let known = LifecycleStub(); known.restoreError = EmailFailure.needsSignIn
        let b = EmailCoordinator(client: known); b.start()
        await settle(b) { b.errorMessage != nil }
        #expect(b.errorMessage == EmailFailure.needsSignIn.message)

        let other = LifecycleStub(); other.restoreError = OtherError()
        let c = EmailCoordinator(client: other); c.start()
        await settle(c) { c.errorMessage != nil }
        #expect(c.errorMessage == EmailFailure.credentials.message)
    }

    @Test func connectSucceedsOrReportsTheRightMessage() async {
        let client = LifecycleStub()
        let model = EmailCoordinator(client: client)
        var changes = 0
        model.onChange = { changes += 1 }
        model.connect()
        #expect(model.status == .connecting)
        await settle(model) { model.account != nil }
        await Task.yield()
        #expect(model.account != nil && model.status == .loading && changes >= 1)

        client.connectError = EmailFailure.cancelled
        model.connect()
        await settle(model) { model.status == .disconnected }
        #expect(model.errorMessage == nil)

        client.connectError = CancellationError()
        model.connect()
        await settle(model) { model.status == .disconnected }
        #expect(model.errorMessage == nil)

        client.connectError = EmailFailure.configuration
        model.connect()
        await settle(model) { model.errorMessage != nil }
        #expect(model.errorMessage == EmailFailure.configuration.message)

        client.connectError = OtherError()
        model.connect()
        await settle(model) { model.errorMessage != nil }
        #expect(model.errorMessage == EmailFailure.unavailable.message && model.status == .disconnected)
    }

    @Test func cancelAndDisconnectClearTheState() async {
        let client = LifecycleStub()
        let model = EmailCoordinator(client: client)
        var changes = 0
        model.onChange = { changes += 1 }
        model.connect()
        model.cancelConnection()
        #expect(model.status == .disconnected && changes >= 1)
        model.start()
        await settle(model) { model.account != nil }
        client.disconnectError = OtherError()
        model.disconnect()
        #expect(model.account == nil && model.errorMessage == EmailFailure.credentials.message)
        model.shutdown()
        model.start()
        #expect(model.status == .disconnected)
    }

    @Test func backoffDoublesUpToTheCapAndRecovers() async {
        let client = LifecycleStub()
        let model = EmailCoordinator(client: client)
        model.start()
        await settle(model) { model.account != nil }
        client.snapshotError = OtherError()
        var delays: [Duration] = []
        for _ in 0..<5 { await model.refresh(); delays.append(model.retryDelay) }
        #expect(delays == [.seconds(120), .seconds(240), .seconds(480), .seconds(900), .seconds(900)])
        #expect(model.status == .offline && model.errorMessage == EmailFailure.unavailable.message)
    }

    @Test func seenSetIsBoundedAndStillDeduplicates() async {
        let client = LifecycleStub()
        let model = EmailCoordinator(client: client)
        model.start()
        await settle(model) { model.account != nil }
        let flood = (0..<2_100).map { message("m\($0)") }
        client.next = .init(messages: [flood[0]], unreadCount: 1, cursor: "1", arrivals: flood)
        await model.refresh()
        var arrivals: [EmailMessage] = []
        model.onArrivals = { arrivals += $0 }
        client.next = .init(messages: [flood[0]], unreadCount: 1, cursor: "2", arrivals: [message("fresh")])
        await model.refresh()
        #expect(arrivals.map(\.id) == ["fresh"])
        arrivals = []
        client.next = .init(messages: [flood[0]], unreadCount: 1, cursor: "3", arrivals: [message("fresh")])
        await model.refresh()
        #expect(arrivals.isEmpty)
    }

    @Test func peekTitlesAndSubtitlesForSeveralSenders() {
        let a = message("a", sender: "Ana"), b = message("b", sender: "Ben"), c = message("c", sender: "Cy"), a2 = message("d", sender: "Ana")
        let three = EmailPeek(messages: [a, b, c], hideDetails: false)
        #expect(three.title == "3 new emails" && three.subtitle == "Ana, Ben and 1 more")
        #expect(EmailPeek(messages: [a, a2], hideDetails: false).subtitle == "Ana")
        #expect(EmailPeek(messages: [], hideDetails: false).title == "New email")
        #expect(EmailPeek(messages: [a, b], hideDetails: false).subtitle == "Ana, Ben")
    }
}
