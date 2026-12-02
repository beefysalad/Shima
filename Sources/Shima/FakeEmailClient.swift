import Foundation
import ShimaCore

@MainActor final class FakeEmailClient: EmailClient {
    let providerName = "Gmail"
    let configured = true
    var account: EmailAccount? = EmailAccount(address: "alex@example.com", provider: "Gmail")
    var failure: EmailFailure?
    var messages: [EmailMessage] = (0..<8).map { index in
        EmailMessage(id: "fixture-\(index)", sender: ["Ana Rivera", "Sentry", "Linear", "Sam Chen"][index % 4],
                     subject: ["Notes from today’s review", "Your weekly report is ready", "Project updates", "Coffee tomorrow?"][index % 4],
                     received: Date().addingTimeInterval(Double(-index * 900)), url: URL(string: "https://mail.google.com/")!)
    }
    var arrivals: [EmailMessage] = []
    var revision = 0
    func restore() async throws -> EmailAccount? { account }
    func connect() async throws -> EmailAccount {
        let value = EmailAccount(address: "alex@example.com", provider: "Gmail")
        account = value; failure = nil; return value
    }
    func cancelConnection() {}
    func disconnect() throws { account = nil; arrivals = [] }
    func snapshot(after cursor: String?) async throws -> EmailSnapshot {
        if let failure { throw failure }
        let result = EmailSnapshot(messages: messages, unreadCount: messages.count, cursor: String(revision), arrivals: cursor == nil ? [] : arrivals)
        arrivals = []; return result
    }
    func inboxURL(for account: EmailAccount) -> URL { URL(string: "https://mail.google.com/")! }
    func arrive(count: Int) {
        revision += 1
        arrivals = (0..<count).map { i in
            EmailMessage(id: "new-\(revision)-\(i)", sender: ["Ana Rivera", "Sentry", "Sam Chen"][i % 3], subject: "A new message for you",
                         received: Date(), url: URL(string: "https://mail.google.com/")!)
        }
        messages.insert(contentsOf: arrivals, at: 0)
    }
}
