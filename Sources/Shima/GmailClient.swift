import Foundation
import ShimaCore

@MainActor final class GmailClient: EmailClient {
    let providerName = "Gmail"
    var configured: Bool { configuration.configured }
    private let configuration: GmailConfiguration
    private let store: any GmailCredentialStore
    private let session: URLSession
    private var browser: GmailBrowserAuth?
    private var credentials: GmailCredentials?
    private var cachedMessages: [String: MessageRecord] = [:]

    init(configuration: GmailConfiguration, store: any GmailCredentialStore = GmailKeychain(), session: URLSession? = nil) {
        self.configuration = configuration; self.store = store
        if let session { self.session = session } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: config)
        }
    }
    func restore() async throws -> EmailAccount? {
        guard configured, let saved = try store.read(), saved.clientID == configuration.clientID else { return nil }
        credentials = saved
        return EmailAccount(address: saved.address, provider: providerName)
    }
    func connect() async throws -> EmailAccount {
        guard configured else { throw EmailFailure.configuration }
        let browser = GmailBrowserAuth()
        self.browser = browser
        cachedMessages = [:]
        let verifier = try GoogleOAuth.random()
        let result = try await browser.authorize(configuration: configuration, verifier: verifier)
        let token = try await tokenRequest(["code": result.code, "code_verifier": verifier,
                                           "redirect_uri": result.redirect, "grant_type": "authorization_code"])
        guard let refresh = token.refresh_token, !refresh.isEmpty else { throw EmailFailure.needsSignIn }
        if let scope = token.scope, !scope.split(separator: " ").contains(Substring(GoogleOAuth.scope)) { throw EmailFailure.needsSignIn }
        let profile: Profile = try await get("profile", token: token.access_token)
        try Task.checkCancellation()
        let saved = GmailCredentials(accessToken: token.access_token, refreshToken: refresh,
                                     expiresAt: Date().addingTimeInterval(token.expires_in), address: profile.emailAddress,
                                     clientID: configuration.clientID)
        try store.write(saved); credentials = saved
        return EmailAccount(address: saved.address, provider: providerName)
    }
    func cancelConnection() { browser?.cancel(); browser = nil }
    func disconnect() throws {
        cancelConnection()
        let token = credentials?.refreshToken
        credentials = nil; cachedMessages = [:]
        try store.delete()
        if let token {
            // Revocation is best effort; local sign-out is immediate, including when offline.
            let session = session
            Task {
                var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
                request.httpMethod = "POST"; request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.httpBody = GoogleOAuth.form(["token": token])
                _ = try? await session.data(for: request)
            }
        }
    }
    func inboxURL(for account: EmailAccount) -> URL { Self.webURL(address: account.address) }
    nonisolated static func webURL(address: String, threadID: String? = nil) -> URL {
        var url = URLComponents(string: "https://mail.google.com/mail/")!
        url.queryItems = [URLQueryItem(name: "authuser", value: address)]
        url.fragment = threadID.map { "all/\($0)" } ?? "inbox"
        return url.url!
    }

    func snapshot(after cursor: String?) async throws -> EmailSnapshot {
        let profile: Profile = try await get("profile")
        var nextCursor = profile.historyId
        var additions = Set<String>()
        if let cursor {
            var page: String?
            do {
                repeat {
                    var query = [URLQueryItem(name: "startHistoryId", value: cursor)]
                    if let page { query.append(URLQueryItem(name: "pageToken", value: page)) }
                    let history: HistoryPage = try await get("history", query: query)
                    for record in history.history ?? [] {
                        for added in record.messagesAdded ?? [] { additions.insert(added.message.id) }
                    }
                    page = history.nextPageToken
                    nextCursor = history.historyId
                    try Task.checkCancellation()
                } while page != nil
            } catch HTTPFailure.status(404) {
                // An expired cursor rebuilds silently, never announcing the entire backlog.
                additions = []; nextCursor = profile.historyId
            }
        }
        let list: MessageList = try await get("messages", query: [
            URLQueryItem(name: "labelIds", value: "INBOX"), URLQueryItem(name: "labelIds", value: "UNREAD"),
            URLQueryItem(name: "maxResults", value: "20")])
        var records: [String: MessageRecord] = [:]
        // A bounded recent list is intentional; the rest opens in the provider's inbox.
        for item in list.messages ?? [] {
            if let cached = cachedMessages[item.id] {
                records[item.id] = cached
            } else if let record = try await message(item.id) { records[item.id] = record }
        }
        var arrivals: [EmailMessage] = []
        for id in additions.sorted() {
            let record: MessageRecord?
            if let cached = records[id] { record = cached } else { record = try await message(id) }
            if let record, record.isUnreadInbox { arrivals.append(record.email(address: profile.emailAddress)) }
        }
        let label: Label = try await get("labels/INBOX")
        cachedMessages = records
        let messages = records.values.filter(\.isUnreadInbox).map { $0.email(address: profile.emailAddress) }.sorted { $0.received > $1.received }
        return EmailSnapshot(messages: messages, unreadCount: label.messagesUnread ?? messages.count, cursor: nextCursor,
                             arrivals: arrivals.sorted { $0.received > $1.received })
    }

    private func message(_ id: String) async throws -> MessageRecord? {
        // Gmail identifiers contain only ASCII hex. Reject unexpected path components.
        guard !id.isEmpty, id.allSatisfy({ $0.isHexDigit }) else { throw EmailFailure.unavailable }
        do {
            return try await get("messages/\(id)", query: [URLQueryItem(name: "format", value: "metadata"),
                URLQueryItem(name: "metadataHeaders", value: "From"), URLQueryItem(name: "metadataHeaders", value: "Subject"),
                URLQueryItem(name: "fields", value: "id,threadId,labelIds,internalDate,payload/headers")])
        } catch HTTPFailure.status(404) { return nil } // deleted between list and get
    }

    private func accessToken() async throws -> String {
        guard var saved = credentials else { throw EmailFailure.needsSignIn }
        if saved.expiresAt.timeIntervalSinceNow < 60 {
            let token = try await tokenRequest(["refresh_token": saved.refreshToken, "grant_type": "refresh_token"])
            try Task.checkCancellation()
            saved.accessToken = token.access_token; saved.expiresAt = Date().addingTimeInterval(token.expires_in)
            if let refresh = token.refresh_token { saved.refreshToken = refresh }
            try store.write(saved); credentials = saved
        }
        return saved.accessToken
    }
    private func tokenRequest(_ fields: [String: String]) async throws -> Token {
        var fields = fields; fields["client_id"] = configuration.clientID
        if let secret = configuration.clientSecret, !secret.isEmpty { fields["client_secret"] = secret }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"; request.httpBody = GoogleOAuth.form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw EmailFailure.unavailable }
        if http.statusCode == 400 {
            let code = (try? JSONDecoder().decode(TokenError.self, from: data))?.error
            if code == "invalid_grant" { throw EmailFailure.needsSignIn }
            if code == "invalid_client" { throw EmailFailure.configuration }
        }
        guard http.statusCode == 200 else { throw EmailFailure.unavailable }
        return try JSONDecoder().decode(Token.self, from: data)
    }
    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], token: String? = nil, retry: Bool = true) async throws -> T {
        let bearer: String
        if let token { bearer = token } else { bearer = try await accessToken() }
        var url = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/\(path)")!
        url.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw EmailFailure.unavailable }
        if http.statusCode == 401 {
            if retry, token == nil {
                credentials?.expiresAt = .distantPast
                return try await get(path, query: query, retry: false)
            }
            throw EmailFailure.needsSignIn
        }
        if http.statusCode == 403 {
            let reason = (try? JSONDecoder().decode(APIError.self, from: data))?.error.errors?.first?.reason
            if reason == "insufficientPermissions" || reason == "authError" { throw EmailFailure.needsSignIn }
            throw EmailFailure.unavailable
        }
        guard http.statusCode == 200 else { throw HTTPFailure.status(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private enum HTTPFailure: Error { case status(Int) }
    private struct Token: Decodable { let access_token: String; let refresh_token: String?; let expires_in: Double; let scope: String? }
    private struct TokenError: Decodable { let error: String }
    private struct APIError: Decodable {
        struct Body: Decodable { struct Detail: Decodable { let reason: String }; let errors: [Detail]? }
        let error: Body
    }
    private struct Profile: Decodable { let emailAddress: String; let historyId: String }
    private struct MessageID: Decodable { let id: String }
    private struct MessageList: Decodable { let messages: [MessageID]? }
    private struct Label: Decodable { let messagesUnread: Int? }
    private struct HistoryPage: Decodable {
        struct Record: Decodable { struct Added: Decodable { let message: MessageID }; let messagesAdded: [Added]? }
        let history: [Record]?; let historyId: String; let nextPageToken: String?
    }
    struct MessageRecord: Decodable {
        struct Payload: Decodable { struct Header: Decodable { let name: String; let value: String }; let headers: [Header]? }
        let id: String; let threadId: String; let labelIds: [String]?; let internalDate: String; let payload: Payload?
        var isUnreadInbox: Bool { (labelIds ?? []).contains("INBOX") && (labelIds ?? []).contains("UNREAD") }
        func email(address: String) -> EmailMessage {
            let from = payload?.headers?.first { $0.name.lowercased() == "from" }?.value ?? "Unknown sender"
            let sender = from.components(separatedBy: "<")[0].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
            return EmailMessage(id: id, sender: GmailHeaderDecoder.decode(sender.isEmpty ? from : sender),
                subject: GmailHeaderDecoder.decode(payload?.headers?.first { $0.name.lowercased() == "subject" }?.value ?? ""),
                received: Date(timeIntervalSince1970: (Double(internalDate) ?? 0) / 1000),
                url: GmailClient.webURL(address: address, threadID: threadId))
        }
    }
}
