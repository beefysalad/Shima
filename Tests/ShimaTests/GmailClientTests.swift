import Foundation
import Testing
import ShimaCore
@testable import Shima

private final class GmailFixtureTransport: URLProtocol, @unchecked Sendable {
    final class State: @unchecked Sendable {
        let lock = NSLock()
        var responses: [String: (Int, String)] = [:]
        var requests: [URLRequest] = []
        func reset(_ responses: [String: (Int, String)]) { lock.lock(); defer { lock.unlock() }; self.responses = responses; requests = [] }
        func response(_ request: URLRequest) -> (Int, String) {
            lock.lock(); defer { lock.unlock() }; requests.append(request)
            let url = request.url!
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "pageToken" }?.value
            return responses[url.path + (page.map { "?page=\($0)" } ?? "")] ?? (500, "{}")
        }
        func captured() -> [URLRequest] { lock.lock(); defer { lock.unlock() }; return requests }
    }
    static let state = State()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body) = Self.state.response(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class MemoryCredentials: GmailCredentialStore {
    var value: GmailCredentials? = .init(accessToken: "test-access", refreshToken: "test-refresh", expiresAt: .distantFuture, address: "alex@example.com", clientID: "test-client")
    func read() throws -> GmailCredentials? { value }
    func write(_ credentials: GmailCredentials) throws { value = credentials }
    func delete() throws { value = nil }
}

@Suite(.serialized) @MainActor struct GmailClientTests {
    let base = "/gmail/v1/users/me/"
    func fixture(_ extra: [String: (Int, String)] = [:]) -> GmailClient {
        var responses: [String: (Int, String)] = [
            base + "profile": (200, #"{"emailAddress":"alex@example.com","historyId":"10"}"#),
            base + "messages": (200, #"{"messages":[{"id":"abc"}],"resultSizeEstimate":99}"#),
            base + "messages/abc": (200, #"{"id":"abc","threadId":"abc","labelIds":["INBOX","UNREAD"],"internalDate":"1700000000000","payload":{"headers":[{"name":"From","value":"Ana <ana@example.com>"},{"name":"Subject","value":"Review"}]}}"#),
            base + "labels/INBOX": (200, #"{"messagesUnread":8,"messagesTotal":12}"#)
        ]
        responses.merge(extra) { _, new in new }
        GmailFixtureTransport.state.reset(responses)
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [GmailFixtureTransport.self]
        return GmailClient(configuration: .init(clientID: "test-client", clientSecret: nil), store: MemoryCredentials(), session: URLSession(configuration: config))
    }
    @Test func metadataOnlyBaselineAndAccountAwareURL() async throws {
        let client = fixture(); _ = try await client.restore()
        let snapshot = try await client.snapshot(after: nil)
        #expect(snapshot.arrivals.isEmpty && snapshot.unreadCount == 8 && snapshot.messageCount == 12)
        #expect(snapshot.messages.first?.sender == "Ana")
        #expect(snapshot.messages.first?.url.absoluteString.contains("authuser=alex@example.com") == true)
        for request in GmailFixtureTransport.state.captured() {
            #expect(request.httpMethod == "GET")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(!query.contains { $0.name == "q" })
            if request.url!.path.hasSuffix("messages/abc") { #expect(query.contains(URLQueryItem(name: "format", value: "metadata"))) }
            if request.url!.path.hasSuffix("/messages") {
                #expect(Set(query.filter { $0.name == "labelIds" }.compactMap(\.value)) == ["INBOX"])
            }
        }
    }
    @Test func paginatedHistoryOnlyAnnouncesAdditions() async throws {
        let client = fixture([
            base + "history": (200, #"{"historyId":"11","nextPageToken":"next","history":[{"labelsAdded":[{"message":{"id":"abc"}}]}]}"#),
            base + "history?page=next": (200, #"{"historyId":"12","history":[{"messagesAdded":[{"message":{"id":"abc"}},{"message":{"id":"abc"}}]}]}"#)
        ])
        _ = try await client.restore(); let result = try await client.snapshot(after: "9")
        #expect(result.cursor == "12" && result.arrivals.map(\.id) == ["abc"])
    }
    @Test func allInboxCategoriesAppearAndCanNotify() async throws {
        let client = fixture([
            base + "messages": (200, #"{"messages":[{"id":"abc"},{"id":"def"},{"id":"aaa"}]}"#),
            base + "messages/def": (200, #"{"id":"def","threadId":"def","labelIds":["INBOX","UNREAD","CATEGORY_PROMOTIONS"],"internalDate":"1700000001000"}"#),
            base + "messages/aaa": (200, #"{"id":"aaa","threadId":"aaa","labelIds":["INBOX","UNREAD","CATEGORY_SOCIAL"],"internalDate":"1700000002000"}"#),
            base + "history": (200, #"{"historyId":"11","history":[{"messagesAdded":[{"message":{"id":"def"}},{"message":{"id":"aaa"}}]}]}"#)
        ])
        _ = try await client.restore()
        let result = try await client.snapshot(after: "9")
        #expect(result.messages.map(\.id) == ["aaa", "def", "abc"])
        #expect(result.arrivals.map(\.id) == ["aaa", "def"])
        #expect(result.unreadCount == 8)
    }
    @Test func readInboxMailAppearsNewestFirstAndArchivedMailIsExcluded() async throws {
        let client = fixture([
            base + "messages": (200, #"{"messages":[{"id":"abc"},{"id":"def"}]}"#),
            base + "messages/def": (200, #"{"id":"def","threadId":"def","labelIds":["INBOX","CATEGORY_PERSONAL"],"internalDate":"1700000002000"}"#),
            base + "messages/aaa": (200, #"{"id":"aaa","threadId":"aaa","labelIds":["UNREAD"],"internalDate":"1700000003000"}"#),
            base + "history": (200, #"{"historyId":"11","history":[{"messagesAdded":[{"message":{"id":"def"}},{"message":{"id":"aaa"}}]}]}"#)
        ])
        _ = try await client.restore()
        let result = try await client.snapshot(after: "9")
        #expect(result.messages.map(\.id) == ["def", "abc"])
        #expect(result.arrivals.map(\.id) == ["def"])
        #expect(result.messageCount == 12 && result.unreadCount == 8)
    }
    @Test func unchangedHeadersAreReusedAcrossChecks() async throws {
        let client = fixture([base + "history": (200, #"{"historyId":"10"}"#)])
        _ = try await client.restore()
        _ = try await client.snapshot(after: nil)
        _ = try await client.snapshot(after: "10")
        #expect(GmailFixtureTransport.state.captured().filter { $0.url!.path.hasSuffix("messages/abc") }.count == 1)
    }
    @Test func expiredHistoryRebuildsSilently() async throws {
        let client = fixture([base + "history": (404, "{}")]); _ = try await client.restore()
        let result = try await client.snapshot(after: "old")
        #expect(result.cursor == "10" && result.arrivals.isEmpty && result.messages.count == 1)
    }
    @Test func invalidRefreshGrantRequiresSignIn() async throws {
        let client = fixture([base + "profile": (401, "{}"), "/token": (400, #"{"error":"invalid_grant"}"#)])
        _ = try await client.restore()
        await #expect(throws: EmailFailure.needsSignIn) { try await client.snapshot(after: nil) }
    }
    @Test func internationalHeadersAndMalformedWords() {
        #expect(GmailHeaderDecoder.decode("=?UTF-8?B?8J+Riw==?= =?UTF-8?Q?_caf=C3=A9?=") == "👋 café")
        #expect(GmailHeaderDecoder.decode("=?iso-8859-1?Q?Andr=E9?=") == "André")
        #expect(GmailHeaderDecoder.decode("=?UTF-8?Q?bad=ZZ?=") == "=?UTF-8?Q?bad=ZZ?=")
        #expect(GmailHeaderDecoder.decode("Normal subject") == "Normal subject")
    }
    @Test func pkceAndCallbackValidation() throws {
        #expect(GoogleOAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(try GoogleOAuth.callbackCode(target: "/oauth/callback?state=expected&code=abc", state: "expected") == "abc")
        #expect(try GoogleOAuth.callbackCode(target: "/oauth/callback?state=wrong&code=abc", state: "expected") == nil)
        #expect(try GoogleOAuth.callbackCode(target: "/oauth/callback?state=expected&state=expected&code=abc", state: "expected") == nil)
        #expect(throws: EmailFailure.cancelled) { try GoogleOAuth.callbackCode(target: "/oauth/callback?state=expected&error=access_denied", state: "expected") }
        #expect(String(data: GoogleOAuth.form(["x": "a+b&c=d"]), encoding: .utf8) == "x=a%2Bb%26c%3Dd")
    }
}
