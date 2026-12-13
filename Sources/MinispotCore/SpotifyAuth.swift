import CryptoKit
import Foundation

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

public protocol TokenStore: Sendable {
    func refreshToken() -> String?
    func save(refreshToken: String)
    func clear()
}

public enum AuthError: Error, Sendable, Equatable {
    case signedOut
    case failed(String)

    public var message: String {
        switch self {
        case .signedOut: "Connecte ton compte pour voir tes playlists"
        case .failed(let reason): "La connexion à Spotify a échoué (\(reason))"
        }
    }
}

public enum PKCE {
    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    public static func makeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max) }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public actor SpotifyAuth {
    public static let redirectURI = "minispot://callback"
    public static let callbackScheme = "minispot"
    static let scopes = [
        "playlist-read-private", "playlist-read-collaborative", "user-read-playback-state",
        "user-modify-playback-state", "user-read-currently-playing",
    ]
    static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    private let clientID: ClientID
    private let store: TokenStore
    private let transport: HTTPTransport
    private let now: @Sendable () -> Date
    private var refreshing: Task<String, Error>?
    private var cached: (token: String, expires: Date)?

    public init(clientID: ClientID, store: TokenStore, transport: HTTPTransport, now: @escaping @Sendable () -> Date = Date.init) {
        self.clientID = clientID; self.store = store; self.transport = transport; self.now = now
    }

    public static func authorizeURL(clientID: ClientID, challenge: String, state: String) -> URL {
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID.value),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
        ]
        return components.url!
    }

    public var isSignedIn: Bool { store.refreshToken() != nil }

    public func exchange(code: String, verifier: String) async throws {
        try await requestToken([
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", Self.redirectURI),
            ("client_id", clientID.value), ("code_verifier", verifier),
        ])
    }

    public func accessToken() async throws -> String {
        if let cached, cached.expires > now() { return cached.token }
        if let refreshing { return try await refreshing.value }
        guard let refresh = store.refreshToken() else { throw AuthError.signedOut }
        // Spotify may rotate the refresh token: a second refresh with the old one could sign the user out.
        let task = Task { try await requestToken([("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", clientID.value)]) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    public func signOut() {
        cached = nil
        store.clear()
    }

    @discardableResult
    private func requestToken(_ fields: [(String, String)]) async throws -> String {
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(FormEncoding.encode(fields).utf8)
        let (data, status) = try await transport.send(request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200, let token = json["access_token"] as? String else {
            let error = json["error"] as? String ?? "HTTP \(status)"
            if error == "invalid_grant" {
                signOut()
                throw AuthError.signedOut
            }
            throw AuthError.failed(error)
        }
        if let refresh = json["refresh_token"] as? String { store.save(refreshToken: refresh) }
        let lifetime = json["expires_in"] as? Double ?? 3600
        cached = (token, now().addingTimeInterval(lifetime - 60))
        return token
    }
}

enum FormEncoding {
    static let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    static func encode(_ fields: [(String, String)]) -> String {
        fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }.joined(separator: "&")
    }
}
