import Foundation
import Testing
@testable import MinispotCore

private final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    var token: String?
    init(_ token: String?) { self.token = token }
    func refreshToken() -> String? { token }
    func save(refreshToken: String) { token = refreshToken }
    func clear() { token = nil }
}

private final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    let status: Int
    let body: String
    var sent: [URLRequest] = []
    init(status: Int, body: String) { self.status = status; self.body = body }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        sent.append(request)
        return (Data(body.utf8), status)
    }
}

private let clientID = ClientID("0123456789abcdef0123456789abcdef")!

@Test("le défi PKCE suit l'exemple de la RFC 7636")
func pkceChallenge() {
    #expect(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
}

@Test("la page de connexion demande les 5 autorisations avec le retour minispot://callback")
func authorizeURL() throws {
    let url = SpotifyAuth.authorizeURL(clientID: clientID, challenge: "abc", state: "xyz")
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    #expect(url.host == "accounts.spotify.com")
    #expect(query == [
        "client_id": "0123456789abcdef0123456789abcdef", "response_type": "code",
        "redirect_uri": "minispot://callback", "code_challenge_method": "S256", "code_challenge": "abc", "state": "xyz",
        "scope": "playlist-read-private playlist-read-collaborative user-read-playback-state user-modify-playback-state user-read-currently-playing",
    ])
}

@Test("un renouvellement réussi donne un jeton d'accès et garde le nouveau refresh token")
func refreshSucceeds() async throws {
    let store = MemoryTokenStore("old-refresh")
    let transport = ScriptedTransport(status: 200, body: #"{"access_token":"AT1","token_type":"Bearer","expires_in":3600,"refresh_token":"new-refresh"}"#)
    let auth = SpotifyAuth(clientID: clientID, store: store, transport: transport, now: { Date(timeIntervalSince1970: 0) })
    #expect(try await auth.accessToken() == "AT1")
    #expect(store.token == "new-refresh")
    let body = String(data: transport.sent.first?.httpBody ?? Data(), encoding: .utf8)
    #expect(body == "grant_type=refresh_token&refresh_token=old-refresh&client_id=0123456789abcdef0123456789abcdef")
}

@Test("une connexion de plus de 6 mois (invalid_grant) efface le jeton et redemande la connexion")
func invalidGrantSignsOut() async {
    let store = MemoryTokenStore("old-refresh")
    let transport = ScriptedTransport(status: 400, body: #"{"error":"invalid_grant","error_description":"Refresh token revoked"}"#)
    let auth = SpotifyAuth(clientID: clientID, store: store, transport: transport, now: { Date(timeIntervalSince1970: 0) })
    await #expect(throws: AuthError.signedOut) { try await auth.accessToken() }
    #expect(store.token == nil)
    await #expect(throws: AuthError.signedOut) { try await auth.accessToken() }
    #expect(transport.sent.count == 1)
    #expect(AuthError.signedOut.message == "Connecte ton compte pour voir tes playlists")
}

private final class SlowTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var requests: Int { lock.withLock { count } }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lock.withLock { count += 1 }
        try await Task.sleep(for: .milliseconds(30))
        return (Data(#"{"access_token":"AT1","expires_in":3600,"refresh_token":"next-refresh"}"#.utf8), 200)
    }
}

@Test("deux panneaux qui demandent un jeton en même temps ne renouvellent qu'une fois")
func concurrentRefreshIsShared() async throws {
    let transport = SlowTransport()
    let auth = SpotifyAuth(clientID: clientID, store: MemoryTokenStore("old-refresh"), transport: transport,
                           now: { Date(timeIntervalSince1970: 0) })
    async let first = auth.accessToken()
    async let second = auth.accessToken()
    #expect(try await [first, second] == ["AT1", "AT1"])
    #expect(transport.requests == 1)
}
