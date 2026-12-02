import AppKit
import CryptoKit
import Security
@preconcurrency import Network
import ShimaCore

struct GmailCredentials: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var address: String
    var clientID: String
}

protocol GmailCredentialStore {
    func read() throws -> GmailCredentials?
    func write(_ credentials: GmailCredentials) throws
    func delete() throws
}

struct GmailKeychain: GmailCredentialStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.shima.email.gmail",
         kSecAttrAccount as String: "primary"]
    }
    func read() throws -> GmailCredentials? {
        var q = query
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw EmailFailure.credentials }
        return try JSONDecoder().decode(GmailCredentials.self, from: data)
    }
    func write(_ credentials: GmailCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query; q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw EmailFailure.credentials }
        } else if status != errSecSuccess { throw EmailFailure.credentials }
    }
    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw EmailFailure.credentials }
    }
}

struct GmailConfiguration {
    let clientID: String
    let clientSecret: String?
    static func load(environment: [String: String]) -> Self {
        Self(clientID: environment["SHIMA_GOOGLE_CLIENT_ID"] ?? Bundle.main.object(forInfoDictionaryKey: "ShimaGoogleClientID") as? String ?? "",
             clientSecret: environment["SHIMA_GOOGLE_CLIENT_SECRET"] ?? Bundle.main.object(forInfoDictionaryKey: "ShimaGoogleClientSecret") as? String)
    }
    var configured: Bool { !clientID.isEmpty }
}

enum GoogleOAuth {
    static let scope = "https://www.googleapis.com/auth/gmail.metadata"
    static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw EmailFailure.credentials }
        return base64URL(Data(bytes))
    }
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func challenge(_ verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return Data(values.sorted { $0.key < $1.key }.map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&").utf8)
    }
    static func callbackCode(target: String, state: String) throws -> String? {
        guard let parts = URLComponents(string: "http://127.0.0.1" + target), parts.path == "/oauth/callback" else { return nil }
        let items = parts.queryItems ?? []
        guard items.filter({ $0.name == "state" }).count == 1,
              items.first(where: { $0.name == "state" })?.value == state else { return nil }
        if items.contains(where: { $0.name == "error" }) { throw EmailFailure.cancelled }
        guard items.filter({ $0.name == "code" }).count == 1,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { return nil }
        return code
    }
}

/// A short-lived loopback-only server. Browser credentials never pass through Shima.
@MainActor final class GmailBrowserAuth {
    private var listener: NWListener?
    private var pending: CheckedContinuation<(code: String, redirect: String), Error>?
    private var timeout: Task<Void, Never>?
    private var connections: [NWConnection] = []
    private var expectedState = ""
    private var redirect = ""

    func authorize(configuration: GmailConfiguration, verifier: String) async throws -> (code: String, redirect: String) {
        cancel()
        expectedState = try GoogleOAuth.random()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                listener.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor [weak self] in
                        guard let self, self.listener === listener else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port else { finish(.failure(EmailFailure.unavailable)); return }
                            redirect = "http://127.0.0.1:\(port.rawValue)/oauth/callback"
                            var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
                            url.queryItems = ["client_id": configuration.clientID, "redirect_uri": redirect,
                                              "response_type": "code", "scope": GoogleOAuth.scope, "state": expectedState,
                                              "code_challenge": GoogleOAuth.challenge(verifier), "code_challenge_method": "S256",
                                              "access_type": "offline", "prompt": "consent select_account"].map { URLQueryItem(name: $0.key, value: $0.value) }
                            guard let address = url.url, NSWorkspace.shared.open(address) else { finish(.failure(EmailFailure.unavailable)); return }
                        case .failed: finish(.failure(EmailFailure.unavailable))
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor [weak self] in
                        guard let self, self.listener === listener, connections.count < 8 else { connection.cancel(); return }
                        connections.append(connection)
                        connection.start(queue: .main)
                        receive(connection, data: Data())
                    }
                }
                listener.start(queue: .main)
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(180)) } catch { return }
                    self?.finish(.failure(EmailFailure.cancelled))
                }
            }
        } onCancel: { Task { @MainActor [weak self] in self?.cancel() } }
    }

    func cancel() { finish(.failure(CancellationError())) }
    private func receive(_ connection: NWConnection, data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] chunk, _, done, error in
            Task { @MainActor [weak self] in
                guard let self, self.pending != nil else { connection.cancel(); return }
                var bytes = data; if let chunk { bytes.append(chunk) }
                guard bytes.count <= 16384 else { connection.cancel(); return }
                guard let request = String(data: bytes, encoding: .utf8), request.contains("\r\n\r\n") else {
                    if !done && error == nil { receive(connection, data: bytes) } else { connection.cancel() }
                    return
                }
                let line = request.components(separatedBy: "\r\n")[0].split(separator: " ")
                var result: Result<(code: String, redirect: String), Error>?
                if line.count == 3, line[0] == "GET" {
                    do {
                        if let code = try GoogleOAuth.callbackCode(target: String(line[1]), state: expectedState) { result = .success((code, redirect)) }
                    } catch { result = .failure(error) }
                }
                let body = result == nil ? "Invalid sign-in callback. Return to Shima and try again." : "You can close this window and return to Shima."
                let response = "HTTP/1.1 \(result == nil ? "400 Bad Request" : "200 OK")\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                let completed = result
                connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
                    connection.cancel()
                    Task { @MainActor in
                        self?.connections.removeAll { $0 === connection }
                        if let completed { self?.finish(completed) }
                    }
                })
            }
        }
    }
    private func finish(_ result: Result<(code: String, redirect: String), Error>) {
        let continuation = pending; pending = nil
        timeout?.cancel(); timeout = nil
        listener?.cancel(); listener = nil
        connections.forEach { $0.cancel() }; connections = []
        continuation?.resume(with: result)
    }
}
