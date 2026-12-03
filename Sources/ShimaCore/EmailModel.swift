import Foundation
import Observation

public struct EmailAccount: Equatable, Sendable {
    public let address: String
    public let provider: String
    public init(address: String, provider: String) { self.address = address; self.provider = provider }
}

public struct EmailMessage: Equatable, Identifiable, Sendable {
    public let id: String
    public let sender: String
    public let subject: String
    public let received: Date
    public let url: URL
    public init(id: String, sender: String, subject: String, received: Date, url: URL) {
        self.id = id; self.sender = sender; self.subject = subject; self.received = received; self.url = url
    }
    public var displaySubject: String { subject.isEmpty ? "(No subject)" : subject }
}

public struct EmailSnapshot: Sendable {
    public let messages: [EmailMessage]
    public let unreadCount: Int
    public let messageCount: Int
    public let cursor: String
    public let arrivals: [EmailMessage]
    public init(messages: [EmailMessage], unreadCount: Int, cursor: String, arrivals: [EmailMessage] = [], messageCount: Int? = nil) {
        self.messages = messages; self.unreadCount = unreadCount; self.cursor = cursor; self.arrivals = arrivals
        self.messageCount = messageCount ?? messages.count
    }
}

public enum EmailFailure: Error, Equatable, Sendable {
    case needsSignIn, unavailable, configuration, cancelled, credentials
    public var message: String {
        switch self {
        case .needsSignIn: "Sign in again to keep checking your email."
        case .unavailable: "Can’t check email right now. We’ll try again shortly."
        case .configuration: "Gmail connection isn’t configured in this build yet."
        case .cancelled: "Sign-in cancelled."
        case .credentials: "Couldn’t access credentials in Keychain. Try connecting again."
        }
    }
}

@MainActor public protocol EmailClient: AnyObject {
    var providerName: String { get }
    var configured: Bool { get }
    func restore() async throws -> EmailAccount?
    func connect() async throws -> EmailAccount
    func cancelConnection()
    func disconnect() throws
    func snapshot(after cursor: String?) async throws -> EmailSnapshot
    func inboxURL(for account: EmailAccount) -> URL
}

public enum EmailStatus: Equatable, Sendable { case disconnected, connecting, loading, ready, offline, needsSignIn }

@Observable @MainActor public final class EmailCoordinator {
    public private(set) var account: EmailAccount?
    public private(set) var status: EmailStatus = .disconnected
    public private(set) var messages: [EmailMessage] = []
    public private(set) var unreadCount = 0
    public private(set) var messageCount = 0
    public private(set) var updatedAt: Date?
    public private(set) var errorMessage: String?
    public private(set) var hasNewMail = false
    public var onArrivals: (@MainActor ([EmailMessage]) -> Void)?
    public var onChange: (@MainActor () -> Void)?
    public var configured: Bool { client.configured }
    public var providerName: String { client.providerName }
    public var inboxURL: URL? { account.map { client.inboxURL(for: $0) } }
    public private(set) var retryDelay: Duration = .seconds(60)
    @ObservationIgnored private let client: any EmailClient
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var seen = Set<String>()
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var available = true
    @ObservationIgnored private var failures = 0

    public init(client: any EmailClient) { self.client = client }

    public func start() {
        guard task == nil, account == nil else { return }
        let g = generation
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == g { task = nil; onChange?() } }
            do {
                let restored = try await client.restore()
                guard generation == g, !Task.isCancelled else { return }
                account = restored
                if restored != nil { status = .loading }
            } catch { if generation == g { errorMessage = (error as? EmailFailure ?? .credentials).message } }
        }
    }

    public func connect() {
        invalidate()
        account = nil; clearMail(); status = .connecting; errorMessage = nil
        let g = generation
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == g { task = nil; onChange?() } }
            do {
                let connected = try await client.connect()
                guard generation == g, !Task.isCancelled else { return }
                account = connected; status = .loading
            } catch {
                guard generation == g else { return }
                status = .disconnected
                if !(error is CancellationError), error as? EmailFailure != .cancelled {
                    errorMessage = (error as? EmailFailure ?? .unavailable).message
                }
            }
        }
    }

    public func cancelConnection() {
        invalidate(); status = .disconnected; errorMessage = nil; onChange?()
    }

    public func disconnect() {
        invalidate()
        // Clear the UI immediately, even if the Keychain operation fails.
        account = nil; clearMail(); status = .disconnected; errorMessage = nil
        do { try client.disconnect() } catch { errorMessage = EmailFailure.credentials.message }
        onChange?()
    }

    public func setContext(available: Bool, visible: Bool) {
        self.visible = visible
        if visible { hasNewMail = false }
        guard self.available != available else { return }
        self.available = available
        if !available, status != .connecting { invalidate() }
    }

    public func refresh() async {
        guard available, task == nil, account != nil, status != .needsSignIn else { return }
        let g = generation
        let operation = Task { [weak self] in
            guard let self else { return }
            defer { if generation == g { task = nil; onChange?() } }
            do {
                let baseline = cursor == nil
                let result = try await client.snapshot(after: cursor)
                guard generation == g, available, !Task.isCancelled else { return }
                let arrivals = baseline ? [] : result.arrivals.filter { !seen.contains($0.id) }
                cursor = result.cursor
                // Bound memory. History's cursor provides the primary deduplication guarantee.
                if seen.count > 2000 { seen = Set(messages.map(\.id)) }
                seen.formUnion(result.arrivals.map(\.id)); seen.formUnion(result.messages.map(\.id))
                messages = result.messages; unreadCount = result.unreadCount; messageCount = result.messageCount; updatedAt = Date()
                status = .ready; errorMessage = nil; failures = 0; retryDelay = .seconds(60)
                if !arrivals.isEmpty {
                    if !visible { hasNewMail = true }
                    onArrivals?(arrivals)
                }
            } catch {
                guard generation == g, !Task.isCancelled else { return }
                let failure = error as? EmailFailure ?? .unavailable
                errorMessage = failure.message
                if failure == .needsSignIn {
                    status = .needsSignIn; clearMail()
                } else {
                    status = .offline; failures = min(failures + 1, 4)
                    retryDelay = .seconds(min(900, 60 * (1 << failures)))
                }
            }
        }
        task = operation
        await operation.value
    }

    public func shutdown() { invalidate(); onChange = nil; onArrivals = nil }
    private func invalidate() { generation += 1; task?.cancel(); task = nil; client.cancelConnection() }
    private func clearMail() {
        messages = []; unreadCount = 0; messageCount = 0; cursor = nil; seen = []; updatedAt = nil; hasNewMail = false
    }
}

public struct EmailPeek: Equatable, Sendable {
    public let messages: [EmailMessage]
    public let hideDetails: Bool
    public init(messages: [EmailMessage], hideDetails: Bool) { self.messages = messages; self.hideDetails = hideDetails }
    public var title: String {
        if messages.count > 1 { return "\(messages.count) new emails" }
        return hideDetails ? "New email" : (messages.first?.sender ?? "New email")
    }
    public var subtitle: String {
        if hideDetails { return "In your inbox" }
        if messages.count == 1 { return messages[0].displaySubject }
        var senders: [String] = []
        for message in messages where !senders.contains(message.sender) { senders.append(message.sender) }
        return senders.prefix(2).joined(separator: ", ") + (senders.count > 2 ? " and \(senders.count - 2) more" : "")
    }
}
