import Foundation

public protocol AccessTokenProviding: Sendable {
    func accessToken() async throws -> String
}

extension SpotifyAuth: AccessTokenProviding {}

public struct Playlist: Sendable, Equatable, Identifiable {
    public var id: String
    public var uri: String
    public var name: String
    public var imageURL: String?
    public var trackCount: Int?
    /// Someone else's playlist that the account follows.
    public var followed = false

    public init(id: String, uri: String, name: String, imageURL: String?, trackCount: Int? = nil, followed: Bool = false) {
        self.id = id; self.uri = uri; self.name = name; self.imageURL = imageURL
        self.trackCount = trackCount; self.followed = followed
    }
}

public struct Track: Sendable, Equatable {
    public var uri: String
    public var name: String
    public var artists: String
    public var explicit: Bool
    public var imageURL: String?
    public var durationMs: Int?
    /// Rank in the playlist or album as Spotify counts it, unavailable entries included.
    public var position = 0
}

public enum PlaylistTracks: Sendable, Equatable {
    case tracks([Track])
    case unavailable
    public static let unavailableMessage = "Liste des titres non disponible pour cette playlist"
}

public struct Release: Sendable, Equatable {
    public var id: String
    public var uri: String
    public var name: String
    public var year: String
    public var imageURL: String?
    /// « Album », « Single ou EP », « Apparition » or « Compilation ».
    public var kind = ""
}

public struct ReleasePage: Sendable, Equatable {
    public var items: [Release]
    public var nextOffset: Int?
    public var total: Int?
}

public struct AlbumHeader: Sendable, Equatable {
    public var name: String
    public var kind: String
    public var artists: String
    public var year: String
    public var imageURL: String?
}

public enum ReleaseFilter: Sendable, Equatable, CaseIterable {
    case all, albums, singles, appearances
    public var label: String {
        switch self {
        case .all: "Tout"
        case .albums: "Albums"
        case .singles: "Singles et EP"
        case .appearances: "Apparitions"
        }
    }

    var includeGroups: String {
        switch self {
        case .all: "album,single,appears_on"
        case .albums: "album"
        case .singles: "single"
        case .appearances: "appears_on"
        }
    }
}

public enum WebAPIError: Error, Sendable, Equatable {
    case premiumRequired
    case deviceNotFound
    case http(Int, String)
    public var message: String {
        switch self {
        case .premiumRequired: "Spotify Premium est requis pour écouter avec minispot"
        case .deviceNotFound: "Spotify ne voit pas encore minispot ; réessaie dans quelques secondes"
        case .http(let status, let detail): "Spotify a répondu \(status) : \(detail)"
        }
    }
}

public struct WebAPI: Sendable {
    static let base = "https://api.spotify.com/v1"
    static let releasesPerPage = 10

    private let tokens: AccessTokenProviding
    private let transport: HTTPTransport

    public init(tokens: AccessTokenProviding, transport: HTTPTransport) {
        self.tokens = tokens; self.transport = transport
    }

    public func playlists() async throws -> [Playlist] {
        // Only to tell the account's own playlists from the followed ones; the list shows without it.
        let me = (try? await getJSON("\(Self.base)/me"))?["id"] as? String
        var playlists: [Playlist] = []
        var next: String? = "\(Self.base)/me/playlists?limit=50"
        while let url = next {
            let page = try await getJSON(url)
            playlists += (page["items"] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["id"] as? String, let uri = item["uri"] as? String else { return nil }
                let owner = (item["owner"] as? [String: Any])?["id"] as? String
                // Spotify renamed the playlist's « tracks » to « items »; either may come.
                let count = ((item["items"] ?? item["tracks"]) as? [String: Any])?["total"] as? Int
                return Playlist(id: id, uri: uri, name: item["name"] as? String ?? "", imageURL: Self.firstImage(item),
                                trackCount: count, followed: me != nil && owner != nil && owner != me)
            }
            next = page["next"] as? String
        }
        return playlists
    }

    public func playlistTracks(id: String) async throws -> PlaylistTracks {
        var tracks: [Track] = []
        var next: String? = "\(Self.base)/playlists/\(id)/items?limit=100"
        while let url = next {
            let page: [String: Any]
            do {
                page = try await getJSON(url)
            } catch WebAPIError.http(403, _) {
                return .unavailable
            }
            let offset = tracks.last.map { $0.position + 1 } ?? 0
            let entries = page["items"] as? [[String: Any]] ?? []
            let start = (page["offset"] as? Int) ?? offset
            tracks += entries.enumerated().compactMap { index, entry in
                (entry["item"] as? [String: Any] ?? entry["track"] as? [String: Any])
                    .flatMap(Self.track)
                    .map { var track = $0; track.position = start + index; return track }
            }
            next = page["next"] as? String
        }
        return .tracks(tracks)
    }

    public func albumTracks(id: String) async throws -> [Track] {
        var tracks: [Track] = []
        var next: String? = "\(Self.base)/albums/\(id)/tracks?limit=50"
        while let url = next {
            let page = try await getJSON(url)
            let start = (page["offset"] as? Int) ?? tracks.count
            tracks += (page["items"] as? [[String: Any]] ?? []).enumerated().compactMap { index, entry in
                Self.track(entry).map { var track = $0; track.position = start + index; return track }
            }
            next = page["next"] as? String
        }
        return tracks
    }

    public func artistReleases(id: String, filter: ReleaseFilter, offset: Int) async throws -> ReleasePage {
        let url = "\(Self.base)/artists/\(id)/albums?include_groups=\(filter.includeGroups)&limit=\(Self.releasesPerPage)&offset=\(offset)"
        let page = try await getJSON(url)
        let items = (page["items"] as? [[String: Any]] ?? []).compactMap { album -> Release? in
            guard let id = album["id"] as? String, let uri = album["uri"] as? String else { return nil }
            return Release(id: id, uri: uri, name: album["name"] as? String ?? "",
                           year: String((album["release_date"] as? String ?? "").prefix(4)), imageURL: Self.firstImage(album),
                           kind: Self.releaseKind(group: album["album_group"] as? String, type: album["album_type"] as? String))
        }
        let nextOffset = (page["next"] as? String).flatMap { URLComponents(string: $0)?.queryItems?.first { $0.name == "offset" }?.value }.flatMap(Int.init)
        return ReleasePage(items: items, nextOffset: nextOffset, total: page["total"] as? Int)
    }

    public func albumHeader(id: String) async throws -> AlbumHeader {
        let album = try await getJSON("\(Self.base)/albums/\(id)")
        let artists = (album["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return AlbumHeader(name: album["name"] as? String ?? "",
                           kind: Self.releaseKind(group: nil, type: album["album_type"] as? String),
                           artists: artists.joined(separator: ", "),
                           year: String((album["release_date"] as? String ?? "").prefix(4)),
                           imageURL: Self.firstImage(album))
    }

    public func artistImage(id: String) async throws -> String? {
        Self.firstImage(try await getJSON("\(Self.base)/artists/\(id)"))
    }

    /// An artist's release as the list names it: how it relates to the artist first (an appearance on someone
    /// else's record), then what kind of record it is.
    static func releaseKind(group: String?, type: String?) -> String {
        switch group ?? type {
        case "appears_on": "Apparition"
        case "single": "Single ou EP"
        case "compilation": "Compilation"
        default: (group != nil && type == "compilation") ? "Compilation" : "Album"
        }
    }

    public func play(contextURI: String, index: Int, deviceName: String) async throws {
        try await start(contextURI, offset: ["position": index], deviceName: deviceName)
    }

    public func play(contextURI: String, fromTrack track: String, deviceName: String) async throws {
        try await start(contextURI, offset: ["uri": track], deviceName: deviceName)
    }

    private func start(_ contextURI: String, offset: [String: Any], deviceName: String) async throws {
        let devices = try await getJSON("\(Self.base)/me/player/devices")["devices"] as? [[String: Any]] ?? []
        guard let device = devices.first(where: { $0["name"] as? String == deviceName })?["id"] as? String else {
            throw WebAPIError.deviceNotFound
        }
        let body = try JSONSerialization.data(withJSONObject: ["context_uri": contextURI, "offset": offset])
        _ = try await send("PUT", "\(Self.base)/me/player/play?device_id=\(device)", body: body)
    }

    private func getJSON(_ url: String) async throws -> [String: Any] {
        let data = try await send("GET", url, body: nil)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func send(_ method: String, _ url: String, body: Data?) async throws -> Data {
        guard let target = URL(string: url) else { throw WebAPIError.http(0, url) }
        var request = URLRequest(url: target)
        request.httpMethod = method
        request.setValue("Bearer \(try await tokens.accessToken())", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await transport.send(request)
        guard (200..<300).contains(status) else {
            let error = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? [String: Any]
            if status == 403, error?["reason"] as? String == "PREMIUM_REQUIRED" { throw WebAPIError.premiumRequired }
            throw WebAPIError.http(status, error?["message"] as? String ?? "")
        }
        return data
    }

    static func firstImage(_ object: [String: Any]) -> String? {
        (object["images"] as? [[String: Any]])?.first?["url"] as? String
    }

    static func track(_ object: [String: Any]) -> Track? {
        guard let uri = object["uri"] as? String else { return nil }
        let artists = (object["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return Track(uri: uri, name: object["name"] as? String ?? "", artists: artists.joined(separator: ", "),
                     explicit: object["explicit"] as? Bool ?? false,
                     imageURL: (object["album"] as? [String: Any]).flatMap(firstImage),
                     durationMs: object["duration_ms"] as? Int)
    }
}
