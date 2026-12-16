import Foundation
import Testing
@testable import MinispotCore

private struct FixedToken: AccessTokenProviding {
    func accessToken() async throws -> String { "AT" }
}

private final class RoutedTransport: HTTPTransport, @unchecked Sendable {
    var routes: [String: (Int, String)] = [:]
    var sent: [URLRequest] = []
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        sent.append(request)
        let key = "\(request.httpMethod ?? "GET") \(request.url!.absoluteString)"
        let (status, body) = routes[key] ?? (404, #"{"error":{"status":404,"message":"no route \#(key)"}}"#)
        return (Data(body.utf8), status)
    }
}

private func api(_ transport: RoutedTransport) -> WebAPI { WebAPI(tokens: FixedToken(), transport: transport) }

@Test("le panneau Playlists liste toutes les playlists du compte, avec nom et pochette")
func listsPlaylists() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me/playlists?limit=50"] = (200, """
    {"items":[{"id":"p1","uri":"spotify:playlist:p1","name":"Ma playlist","images":[{"url":"https://img/p1"}]}],
     "next":"https://api.spotify.com/v1/me/playlists?offset=50&limit=50"}
    """)
    transport.routes["GET https://api.spotify.com/v1/me/playlists?offset=50&limit=50"] = (200, """
    {"items":[{"id":"p2","uri":"spotify:playlist:p2","name":"Course","images":[]}],"next":null}
    """)
    let playlists = try await api(transport).playlists()
    #expect(playlists == [
        Playlist(id: "p1", uri: "spotify:playlist:p1", name: "Ma playlist", imageURL: "https://img/p1"),
        Playlist(id: "p2", uri: "spotify:playlist:p2", name: "Course", imageURL: nil),
    ])
    #expect(transport.sent.first?.value(forHTTPHeaderField: "Authorization") == "Bearer AT")
}

@Test("une playlist dont on est propriétaire montre ses titres dans l'ordre")
func playlistTracks() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/playlists/p1/items?limit=100"] = (200, """
    {"items":[
      {"item":{"uri":"spotify:track:t1","name":"Un","explicit":false,"duration_ms":1000,"artists":[{"id":"a","uri":"spotify:artist:a","name":"Artiste A"}],"album":{"uri":"spotify:album:x","name":"Album X","images":[{"url":"https://img/x"}]}}},
      {"track":{"uri":"spotify:track:t2","name":"Deux","explicit":true,"duration_ms":2000,"artists":[],"album":{"uri":"spotify:album:y","name":"Album Y","images":[]}}}
    ],"next":null}
    """)
    let result = try await api(transport).playlistTracks(id: "p1")
    #expect(result == .tracks([
        Track(uri: "spotify:track:t1", name: "Un", artists: "Artiste A", explicit: false, imageURL: "https://img/x", durationMs: 1000),
        Track(uri: "spotify:track:t2", name: "Deux", artists: "", explicit: true, imageURL: nil, durationMs: 2000, position: 1),
    ]))
}

@Test("chaque titre d'album garde sa durée pour l'afficher à droite de la ligne")
func trackDurations() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/albums/A/tracks?limit=50"] = (200, """
    {"items":[{"uri":"spotify:track:1","name":"Ouverture","duration_ms":201000,"artists":[]},{"uri":"spotify:track:2","name":"Sans durée","artists":[]}],"next":null}
    """)
    let tracks = try await api(transport).albumTracks(id: "A")
    #expect(tracks.map(\.durationMs) == [201000, nil])
}

@Test("un titre retiré de la playlist ne décale pas le rang du titre cliqué")
func removedTrackKeepsPositions() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/playlists/p2/items?limit=100"] = (200, """
    {"items":[
      {"item":{"uri":"spotify:track:a","name":"A","artists":[]}},
      {"item":null},
      {"item":{"uri":"spotify:track:d","name":"D","artists":[]}}
    ],"next":null}
    """)
    guard case .tracks(let tracks) = try await api(transport).playlistTracks(id: "p2") else {
        Issue.record("la playlist devrait être lisible")
        return
    }
    #expect(tracks.map(\.name) == ["A", "D"])
    #expect(tracks.map(\.position) == [0, 2])
}

@Test("une playlist suivie dont Spotify refuse les titres affiche « Liste des titres non disponible pour cette playlist »")
func followedPlaylistIsUnavailable() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/playlists/p9/items?limit=100"] = (403, #"{"error":{"status":403,"message":"Forbidden"}}"#)
    #expect(try await api(transport).playlistTracks(id: "p9") == .unavailable)
    #expect(PlaylistTracks.unavailableMessage == "Liste des titres non disponible pour cette playlist")
}

@Test("cliquer le 4e titre lance la playlist à ce rang sur l'appareil minispot")
func playsPlaylistAtIndex() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me/player/devices"] = (200, """
    {"devices":[{"id":"phone","name":"iPhone","is_active":true},{"id":"dev42","name":"minispot","is_active":false}]}
    """)
    transport.routes["PUT https://api.spotify.com/v1/me/player/play?device_id=dev42"] = (204, "")
    try await api(transport).play(contextURI: "spotify:playlist:p1", index: 3, deviceName: "minispot")
    let body = try #require(transport.sent.last?.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: AnyHashable])
    #expect(json == ["context_uri": "spotify:playlist:p1", "offset": ["position": 3] as [String: AnyHashable]])
}

@Test("cliquer un titre de la file lance la playlist à partir de ce titre sur l'appareil minispot")
func playsPlaylistFromTrack() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me/player/devices"] = (200, #"{"devices":[{"id":"dev42","name":"minispot"}]}"#)
    transport.routes["PUT https://api.spotify.com/v1/me/player/play?device_id=dev42"] = (204, "")
    try await api(transport).play(contextURI: "spotify:playlist:p1", fromTrack: "spotify:track:9", deviceName: "minispot")
    let body = try #require(transport.sent.last?.httpBody)
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: AnyHashable])
    #expect(json == ["context_uri": "spotify:playlist:p1", "offset": ["uri": "spotify:track:9"] as [String: AnyHashable]])
}

@Test("avec deux Mac sur le même compte, la lecture part sur le minispot de ce Mac, jamais sur l'autre")
func playsOnThisMacsMinispot() async throws {
    let salon = DeviceName.text(macName: "Salon")
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me/player/devices"] = (200, """
    {"devices":[{"id":"bureau1","name":"minispot · Bureau"},{"id":"salon2","name":"minispot · Salon"}]}
    """)
    transport.routes["PUT https://api.spotify.com/v1/me/player/play?device_id=salon2"] = (204, "")
    try await api(transport).play(contextURI: "spotify:playlist:p1", index: 3, deviceName: salon)
    try await api(transport).play(contextURI: "spotify:playlist:p1", fromTrack: "spotify:track:9", deviceName: salon)
    #expect(transport.sent.filter { $0.httpMethod == "PUT" }.map(\.url?.query) == ["device_id=salon2", "device_id=salon2"])
}

@Test("si Spotify ne voit pas encore ce Mac, rien ne joue sur l'autre et l'île le dit")
func otherMacNeverPlaysInstead() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me/player/devices"] = (200, #"{"devices":[{"id":"bureau1","name":"minispot · Bureau"}]}"#)
    transport.routes["PUT https://api.spotify.com/v1/me/player/play?device_id=bureau1"] = (204, "")
    let error = await #expect(throws: WebAPIError.self) {
        try await api(transport).play(contextURI: "spotify:playlist:p1", index: 3, deviceName: DeviceName.text(macName: "Salon"))
    }
    #expect(error?.message == "Spotify ne voit pas encore minispot ; réessaie dans quelques secondes")
    #expect(transport.sent.map(\.httpMethod) == ["GET"])
}

@Test("un compte gratuit reçoit « Spotify Premium est requis pour écouter avec minispot »")
func premiumRequired() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me/player/devices"] = (200, #"{"devices":[{"id":"dev42","name":"minispot"}]}"#)
    transport.routes["PUT https://api.spotify.com/v1/me/player/play?device_id=dev42"] = (403, #"{"error":{"status":403,"message":"Player command failed: Premium required","reason":"PREMIUM_REQUIRED"}}"#)
    await #expect(throws: WebAPIError.premiumRequired) {
        try await api(transport).play(contextURI: "spotify:playlist:p1", index: 0, deviceName: "minispot")
    }
    #expect(WebAPIError.premiumRequired.message == "Spotify Premium est requis pour écouter avec minispot")
}

@Test("le panneau de l'album liste ses titres")
func albumTracks() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/albums/A/tracks?limit=50"] = (200, """
    {"items":[{"uri":"spotify:track:1","name":"Ouverture","explicit":false,"artists":[{"name":"Artiste A"}]}],"next":null}
    """)
    #expect(try await api(transport).albumTracks(id: "A") == [
        Track(uri: "spotify:track:1", name: "Ouverture", artists: "Artiste A", explicit: false, imageURL: nil),
    ])
}

@Test("les sorties d'un artiste se filtrent et arrivent 10 par page")
func artistReleases() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/artists/A/albums?include_groups=single&limit=10&offset=10"] = (200, """
    {"items":[{"id":"s1","uri":"spotify:album:s1","name":"Single 1","album_type":"single","release_date":"2025-03-01","images":[{"url":"https://img/s1"}]}],
     "next":"https://api.spotify.com/v1/artists/A/albums?offset=20"}
    """)
    let page = try await api(transport).artistReleases(id: "A", filter: .singles, offset: 10)
    #expect(page.items == [Release(id: "s1", uri: "spotify:album:s1", name: "Single 1", year: "2025", imageURL: "https://img/s1", kind: "Single ou EP")])
    #expect(page.nextOffset == 20)
    #expect(ReleaseFilter.allCases.map(\.label) == ["Tout", "Albums", "Singles et EP", "Apparitions"])
}

@Test("la dernière page des sorties n'en annonce pas d'autre")
func lastReleasePage() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/artists/A/albums?include_groups=album,single,appears_on&limit=10&offset=0"] = (200, #"{"items":[],"next":null}"#)
    #expect(try await api(transport).artistReleases(id: "A", filter: .all, offset: 0).nextOffset == nil)
}

@Test("chaque sortie de l'artiste dit ce qu'elle est : Album, Single ou EP, Apparition, Compilation ; la page donne le total")
func releaseKinds() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/artists/A/albums?include_groups=album,single,appears_on&limit=10&offset=0"] = (200, """
    {"total":23,"items":[
      {"id":"1","uri":"spotify:album:1","name":"A","album_group":"album","album_type":"album","release_date":"2024-01-01"},
      {"id":"2","uri":"spotify:album:2","name":"B","album_group":"single","album_type":"single","release_date":"2023"},
      {"id":"3","uri":"spotify:album:3","name":"C","album_group":"appears_on","album_type":"album","release_date":"2022-05"},
      {"id":"4","uri":"spotify:album:4","name":"D","album_type":"compilation","release_date":"2021-05-01"}],"next":null}
    """)
    let page = try await api(transport).artistReleases(id: "A", filter: .all, offset: 0)
    #expect(page.items.map(\.kind) == ["Album", "Single ou EP", "Apparition", "Compilation"])
    #expect(page.total == 23)
}

@Test("l'en-tête de l'album montre sa pochette, son type, son artiste et son année")
func albumHeader() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/albums/A"] = (200, """
    {"name":"Variety","album_type":"album","release_date":"1984-04-25","artists":[{"name":"Mariya Takeuchi"},{"name":"Tatsuro Yamashita"}],"images":[{"url":"https://img/a"}]}
    """)
    let header = try await api(transport).albumHeader(id: "A")
    #expect(header == AlbumHeader(name: "Variety", kind: "Album", artists: "Mariya Takeuchi, Tatsuro Yamashita", year: "1984", imageURL: "https://img/a"))
}

@Test("l'en-tête de l'artiste montre sa photo")
func artistPhoto() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/artists/A"] = (200, #"{"name":"Rhys Lewis","images":[{"url":"https://img/r"}]}"#)
    #expect(try await api(transport).artistImage(id: "A") == "https://img/r")
}

@Test("chaque playlist donne son nombre de titres et dit si elle est suivie plutôt qu'à toi")
func playlistCountsAndFollowed() async throws {
    let transport = RoutedTransport()
    transport.routes["GET https://api.spotify.com/v1/me"] = (200, #"{"id":"moi"}"#)
    transport.routes["GET https://api.spotify.com/v1/me/playlists?limit=50"] = (200, """
    {"items":[
      {"id":"p1","uri":"spotify:playlist:p1","name":"À moi","owner":{"id":"moi"},"items":{"total":42}},
      {"id":"p2","uri":"spotify:playlist:p2","name":"Suivie","owner":{"id":"spotify"},"tracks":{"total":50}}],"next":null}
    """)
    let playlists = try await api(transport).playlists()
    #expect(playlists.map(\.trackCount) == [42, 50])
    #expect(playlists.map(\.followed) == [false, true])
}
