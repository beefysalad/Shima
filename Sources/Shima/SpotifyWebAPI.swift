import AppKit
import CryptoKit
import Foundation
import Security
import ShimaCore

/// Optional Spotify Web API connection. The app uses PKCE and a private URL scheme; it has no client secret.
@MainActor
final class SpotifyWebAPI {
    var onQueueChange: (@MainActor ([SpotifyQueueTrack]?) -> Void)?
    var onConnectionChange: (@MainActor (String?) -> Void)?

    private let defaults = UserDefaults.standard
    private let session: URLSession
    private var pendingVerifier: String?
    private var pendingState: String?
    private var cachedAccessToken: String?
    private var cachedAccessTokenExpiry: Date?
    private var queueRequestID = 0
    private var clientID: String { defaults.string(forKey: Self.clientIDKey) ?? "" }

    private static let clientIDKey = "spotify.web.client-id"
    private static let serviceName = "local.shima.spotify"
    static let redirectScheme = "shima-spotify"
    static let redirectURI = "shima-spotify://spotify/callback"

    init(session: URLSession = .shared) { self.session = session }

    var configured: Bool { !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var connected: Bool { Self.readRefreshToken() != nil }

    func reportConnectionStatus() {
        onConnectionChange?(connected ? "Spotify connected." : nil)
    }

    func setClientID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { defaults.removeObject(forKey: Self.clientIDKey) }
        else { defaults.set(trimmed, forKey: Self.clientIDKey) }
        queueRequestID += 1
        onQueueChange?(nil)
        onConnectionChange?(connected ? "Spotify app ID updated. Reconnect to refresh access." : nil)
    }

    func connect() {
        guard pendingState == nil else { return }
        guard configured else {
            onConnectionChange?("Enter your Spotify app Client ID first.")
            return
        }
        pendingVerifier = Self.randomString(bytes: 64)
        pendingState = Self.randomString(bytes: 24)
        guard let verifier = pendingVerifier,
              let state = pendingState,
              let challenge = Self.challenge(verifier) else {
            stopAuthorization()
            onConnectionChange?("Couldn’t prepare Spotify sign-in. Try again.")
            return
        }
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: "user-read-playback-state user-read-currently-playing"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge)
        ]
        guard let url = components.url else {
            stopAuthorization()
            onConnectionChange?("Couldn’t prepare Spotify sign-in. Try again.")
            return
        }
        onConnectionChange?("Waiting for Spotify sign-in…")
        NSWorkspace.shared.open(url)
    }

    func disconnect() {
        stopAuthorization()
        queueRequestID += 1
        Self.deleteRefreshToken()
        cachedAccessToken = nil
        cachedAccessTokenExpiry = nil
        onQueueChange?(nil)
        onConnectionChange?(nil)
    }

    func loadQueue() {
        queueRequestID += 1
        let requestID = queueRequestID
        guard connected, configured else { onQueueChange?(nil); return }
        Task { @MainActor in
            do {
                let token = try await accessToken()
                var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/queue")!)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.timeoutInterval = 8
                let (data, response) = try await session.data(for: request)
                guard requestID == queueRequestID else { return }
                guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                    onQueueChange?(nil) // Free accounts and unsupported playback states keep the original player.
                    return
                }
                let queue = try JSONDecoder().decode(QueueResponse.self, from: data).queue
                    .filter { $0.type == nil || $0.type == "track" }
                    .prefix(4)
                    .compactMap { item -> SpotifyQueueTrack? in
                        guard let id = item.id ?? item.uri, let title = item.name else { return nil }
                        return SpotifyQueueTrack(
                            id: id, title: title,
                            artist: item.artists?.map(\.name).joined(separator: ", ") ?? "",
                            artworkURL: item.album?.images?.first?.url
                        )
                    }
                let tracks = Array(queue)
                guard requestID == queueRequestID else { return }
                onQueueChange?(tracks.isEmpty ? nil : tracks)
            } catch {
                if requestID == queueRequestID { onQueueChange?(nil) }
            }
        }
    }

    func handleAuthorizationCallback(_ url: URL) {
        guard url.scheme == Self.redirectScheme, url.host == "spotify", url.path == "/callback" else { return }
        let callback = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let expectedState = pendingState,
              let callback,
              callback.queryItems?.first(where: { $0.name == "state" })?.value == expectedState,
              let code = callback.queryItems?.first(where: { $0.name == "code" })?.value,
              let verifier = pendingVerifier else {
            onConnectionChange?("Spotify sign-in was cancelled or didn’t match. Try again.")
            stopAuthorization()
            return
        }
        stopAuthorization()
        Task { @MainActor in
            do {
                try await exchange(code: code, verifier: verifier)
                onConnectionChange?("Spotify connected. Up Next appears when queue access is available.")
                loadQueue()
            } catch {
                onConnectionChange?("Spotify couldn’t connect. Check the Client ID and redirect URI.")
            }
        }
    }

    private func stopAuthorization() {
        pendingVerifier = nil
        pendingState = nil
    }

    private func exchange(code: String, verifier: String) async throws {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw SpotifyWebError.authentication
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let refreshToken = token.refreshToken else { throw SpotifyWebError.authentication }
        try Self.saveRefreshToken(refreshToken)
        cachedAccessToken = token.accessToken
        cachedAccessTokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
    }

    private func accessToken() async throws -> String {
        if let cachedAccessToken, let cachedAccessTokenExpiry, cachedAccessTokenExpiry > Date() {
            return cachedAccessToken
        }
        guard let refreshToken = Self.readRefreshToken() else { throw SpotifyWebError.authentication }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken)
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw SpotifyWebError.authentication
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        cachedAccessToken = token.accessToken
        cachedAccessTokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
        if let newRefresh = token.refreshToken { try Self.saveRefreshToken(newRefresh) }
        return token.accessToken
    }

    private static func randomString(bytes: Int) -> String {
        var buffer = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, buffer.count, &buffer)
        return Data(buffer).base64URLEncodedString()
    }

    private static func challenge(_ verifier: String) -> String? {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    private static func saveRefreshToken(_ value: String) throws {
        let data = Data(value.utf8)
        deleteRefreshToken()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: "refresh-token",
            kSecValueData as String: data
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw SpotifyWebError.keychain }
    }

    private static func readRefreshToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: "refresh-token",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteRefreshToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: "refresh-token"
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
    }
}

private struct QueueResponse: Decodable {
    let queue: [QueueItem]
    struct QueueItem: Decodable {
        let id: String?
        let uri: String?
        let name: String?
        let type: String?
        let artists: [Artist]?
        let album: Album?
    }
    struct Artist: Decodable { let name: String }
    struct Album: Decodable { let images: [Image]? }
    struct Image: Decodable { let url: URL? }
}

private enum SpotifyWebError: Error { case authentication, keychain }
