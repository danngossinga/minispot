import AppKit
import MinispotCore
import SwiftUI

// The « états » mode, started with `--etats`: the island runs on a pretend player and pretend Spotify lists,
// so every state can be looked at and clicked without Soloist, without the Spotify account, and without
// touching the user's settings. A small window picks the state.

enum Demo {
    static var isOn: Bool { CommandLine.arguments.contains("--etats") }
}

/// What the pretend player is doing. Each scene is one row of the picker.
enum DemoScene: String, CaseIterable, Identifiable {
    case playing = "Lecture"
    case paused = "Pause"
    case buffering = "Chargement"
    case remote = "Sur un autre appareil"
    case ad = "Publicité"
    case episode = "Balado"
    case longTitle = "Titre et artistes très longs"
    case idle = "Rien en lecture"
    case notConnected = "Pas connecté"
    case expiring = "Soloist expire dans 5 jours"
    case updateFailed = "Mise à jour ratée (3 jours)"
    case expired = "Soloist expiré"
    case stopped = "Soloist arrêté"
    case newVersion = "minispot 0.2.0 disponible"

    var id: String { rawValue }
}

/// Spotify-shaped catalogue the pretend player and the pretend Web API share. Covers are coloured squares
/// drawn at launch into the caches folder, so nothing is downloaded.
enum DemoCatalog {
    struct Song { let name: String; let artists: [String]; let album: String; let ms: Int; let explicit: Bool; let hue: Double }

    static let songs: [Song] = [
        Song(name: "Plastic Love", artists: ["Mariya Takeuchi"], album: "Variety", ms: 293_000, explicit: false, hue: 0.95),
        Song(name: "July (feat. Leon Bridges)", artists: ["Noah Cyrus", "Leon Bridges"], album: "The End of Everything", ms: 156_000, explicit: false, hue: 0.08),
        Song(name: "Bitter Pill", artists: ["Christian Kuria", "Jack Dine", "Braxton Cook"], album: "Borderline", ms: 201_000, explicit: true, hue: 0.55),
        Song(name: "Love from NGC 7318", artists: ["Barnes Blvd.", "Tanerélle"], album: "Love from NGC 7318", ms: 188_000, explicit: false, hue: 0.72),
        Song(name: "Hold On To Happiness", artists: ["Rhys Lewis"], album: "Corner of My Mind", ms: 214_000, explicit: false, hue: 0.33),
        Song(name: "I Don’t Miss You", artists: ["Rhys Lewis"], album: "Corner of My Mind", ms: 199_000, explicit: false, hue: 0.33),
        Song(name: "Midnight Pretenders", artists: ["Tomoko Aran"], album: "Fuyü-Kükan", ms: 268_000, explicit: false, hue: 0.62),
        Song(name: "Stay With Me", artists: ["Miki Matsubara"], album: "Pocket Park", ms: 312_000, explicit: false, hue: 0.12),
    ]
    static let long = Song(name: "Une chanson au titre vraiment beaucoup trop long pour tenir dans l’île (version longue remastérisée)",
                           artists: ["Christian Kuria", "Jack Dine", "Braxton Cook", "Barnes Blvd.", "Tanerélle"],
                           album: "Une compilation dont le nom est lui aussi beaucoup trop long", ms: 245_000, explicit: true, hue: 0.45)
    static let playlistNames = ["Work Mood Vol. 8", "City Pop du dimanche", "Courir 10 km", "Découvertes de la semaine",
                                "Focus profond", "Soirée chez Marie", "Rap québécois", "Vieux succès"]
    static let artistURI = "spotify:artist:demo-artist"

    static func cover(_ hue: Double) -> String {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("minispot/demo", isDirectory: true)
        let file = folder.appendingPathComponent("cover-\(Int(hue * 1000)).png")
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let image = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { rect in
                NSGradient(starting: NSColor(hue: hue, saturation: 0.75, brightness: 0.9, alpha: 1),
                           ending: NSColor(hue: hue, saturation: 0.9, brightness: 0.35, alpha: 1))?.draw(in: rect, angle: -45)
                return true
            }
            if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: file)
            }
        }
        return file.absoluteString
    }

    static func uri(_ song: Song) -> String { "spotify:track:demo-\(song.name.hashValue.magnitude)" }

    static func soloistEntity(_ song: Song, kind: String = "track") -> [String: Any] {
        [
            "uri": kind == "ad" ? "spotify:ad:demo" : kind == "episode" ? "spotify:episode:demo" : uri(song),
            "entity_type": kind,
            "decorations": [
                "identity": ["name": song.name],
                "visual_identity": ["cover": [["size": "large", "url": cover(song.hue)]]],
                "parent": ["entity": ["uri": "spotify:album:demo-\(song.album.hashValue.magnitude)", "decorations": ["identity": ["name": song.album]]]],
                "creators": song.artists.map { ["entity": ["uri": artistURI, "decorations": ["identity": ["name": $0]]]] },
                "playback": ["duration_ms": song.ms, "content_ratings": song.explicit ? ["explicit"] : []],
            ] as [String: Any],
        ]
    }

    static func webTrack(_ song: Song) -> [String: Any] {
        ["uri": uri(song), "name": song.name, "explicit": song.explicit, "duration_ms": song.ms,
         "artists": song.artists.map { ["name": $0, "uri": artistURI] },
         "album": ["name": song.album, "images": [["url": cover(song.hue)]]]]
    }
}

/// The pretend Soloist: answers commands the way the real one would, by sending back state events.
final class DemoEngine: PlaybackEngine, @unchecked Sendable {
    let events: AsyncStream<PlaybackEvent>
    private let continuation: AsyncStream<PlaybackEvent>.Continuation
    var freeAccount = false
    private var song = DemoCatalog.songs[0]
    private var kind = "track"
    private var status = "playing"
    private var positionMs = 78_000
    private var anchorTime = 0
    private var active = true
    private var volume = 60
    private var shuffle = false
    private var repeatMode = "off"
    private var actions: [String: Any] = [:]
    private var added: [DemoCatalog.Song] = []

    init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    private var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

    func show(_ scene: DemoScene) {
        kind = "track"; song = DemoCatalog.songs[0]; status = "playing"; active = true; positionMs = 78_000
        actions = Self.trackActions
        switch scene {
        case .paused: status = "paused"
        case .buffering: status = "buffering"
        case .remote: active = false
        case .ad:
            kind = "ad"; positionMs = 4_000
            song = .init(name: "Publicité", artists: ["Spotify"], album: "", ms: 30_000, explicit: false, hue: 0)
            actions = ["pause": [:], "resume": [:]]
        case .episode:
            kind = "episode"
            song = .init(name: "Épisode 142 : la ville la nuit", artists: ["Les Années lumière"], album: "Les Années lumière", ms: 2_520_000, explicit: false, hue: 0.8)
            actions = ["pause": [:], "resume": [:], "seek": [:], "seek_forward": ["step_ms": 15_000], "seek_backward": ["step_ms": 15_000], "set_volume": [:]]
        case .longTitle: song = DemoCatalog.long
        case .idle: status = "idle"
        default: break
        }
        send(["type": "auth_state", "logged_in": scene != .notConnected, "is_active": active])
        sendState()
        sendQueue()
    }

    private static let trackActions: [String: Any] = [
        "pause": [:], "resume": [:], "skip_next": [:], "skip_prev": [:], "seek": [:], "set_shuffle": [:],
        "set_repeat_context": [:], "set_repeat_track": [:], "set_volume": [:], "add_to_queue": [:],
    ]

    private func sendState() {
        anchorTime = now
        var state: [String: Any] = [
            "type": "playback_state", "status": status, "is_active": active, "volume": volume,
            "position": ["position_ms": positionMs, "timestamp_ms": anchorTime, "speed": status == "playing" ? 1 : 0],
            "options": ["shuffle": shuffle, "repeat": repeatMode],
            "available_actions": actions,
        ]
        if status != "idle" {
            state["item"] = DemoCatalog.soloistEntity(song, kind: kind)
            state["context"] = ["uri": "spotify:playlist:demo-0", "entity_type": "playlist",
                                "decorations": ["identity": ["name": DemoCatalog.playlistNames[0]],
                                                "visual_identity": ["cover": [["size": "large", "url": DemoCatalog.cover(0.6)]]]]]
        }
        send(state)
    }

    private func sendQueue() {
        let upcoming = added.map { ["uid": UUID().uuidString, "source": "queue", "item": DemoCatalog.soloistEntity($0)] as [String: Any] }
            + DemoCatalog.songs.dropFirst().map { ["uid": UUID().uuidString, "source": "context", "item": DemoCatalog.soloistEntity($0)] as [String: Any] }
            + [["uid": "auto", "source": "autoplay", "item": DemoCatalog.soloistEntity(DemoCatalog.long)]]
        let previous = DemoCatalog.songs.prefix(3).reversed().map { ["uid": UUID().uuidString, "source": "context", "item": DemoCatalog.soloistEntity($0)] as [String: Any] }
        send(["type": "queue_changed", "upcoming": upcoming, "previous": Array(previous)])
    }

    private func send(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        continuation.yield(SoloistWire.event(from: data))
    }

    private func currentPosition() -> Int {
        status == "playing" ? positionMs + (now - anchorTime) : positionMs
    }

    /// The pretend Soloist came back (restarted, or updated): playing again.
    @MainActor func recover(_ island: IslandModel) {
        island.setSoloistHealth(.running)
        show(.playing)
    }

    func resendQueue() { sendQueue() }

    func start() async throws {}
    func stop() async {}

    func play(context: SpotifyURI?, startAt index: Int?) async throws {
        if freeAccount { throw WebAPIError.premiumRequired }
        if let context, let alone = (DemoCatalog.songs + [DemoCatalog.long]).first(where: { DemoCatalog.uri($0) == context }) {
            song = alone; kind = "track"; actions = Self.trackActions; positionMs = 0
        } else if context != nil {
            song = DemoCatalog.songs[(index ?? (shuffle ? Int.random(in: 0..<DemoCatalog.songs.count) : 0)) % DemoCatalog.songs.count]
            kind = "track"; actions = Self.trackActions; positionMs = 0
        } else {
            positionMs = currentPosition()
        }
        status = "playing"; active = true
        sendState()
    }

    func play(context: SpotifyURI, fromTrack track: SpotifyURI) async throws {
        if freeAccount { throw WebAPIError.premiumRequired }
        song = (DemoCatalog.songs + [DemoCatalog.long]).first { DemoCatalog.uri($0) == track } ?? song
        kind = "track"; actions = Self.trackActions; positionMs = 0; status = "playing"; active = true
        sendState()
    }

    func pause() async throws { positionMs = currentPosition(); status = "paused"; sendState() }

    func next() async throws { step(1) }
    func previous() async throws { step(-1) }

    private func step(_ by: Int) {
        let songs = DemoCatalog.songs
        let index = songs.firstIndex { $0.name == song.name } ?? 0
        song = songs[(index + by + songs.count) % songs.count]
        positionMs = 0
        sendState()
    }

    /// The next song as a track ending would bring it: loading for `loading` seconds, then playing.
    func nextSong(loading: Double) {
        kind = "track"; actions = Self.trackActions; active = true
        let songs = DemoCatalog.songs
        let index = songs.firstIndex { $0.name == song.name } ?? 0
        song = songs[(index + 1) % songs.count]
        positionMs = 0; status = "buffering"
        sendState()
        DispatchQueue.main.asyncAfter(deadline: .now() + loading) { [self] in
            positionMs = 0; status = "playing"
            sendState()
        }
    }

    func seek(to ms: Int) async throws { positionMs = ms; sendState() }

    func setVolume(_ percent: Int) async throws {
        volume = percent
        send(["type": "volume_changed", "volume": percent])
    }

    func setShuffle(_ on: Bool) async throws {
        shuffle = on
        send(["type": "options_changed", "options": ["shuffle": shuffle, "repeat": repeatMode]])
    }

    func setRepeat(_ mode: RepeatMode) async throws {
        repeatMode = mode.rawValue
        send(["type": "options_changed", "options": ["shuffle": shuffle, "repeat": repeatMode]])
    }

    func addToQueue(_ track: SpotifyURI) async throws {
        if let song = (DemoCatalog.songs + [DemoCatalog.long]).first(where: { DemoCatalog.uri($0) == track }) { added.append(song) }
        sendQueue()
    }

    func activate() async throws { active = true; sendState() }
}

struct DemoTokens: AccessTokenProviding {
    func accessToken() async throws -> String { "demo" }
}

/// The pretend Web API: playlists, a playlist's titles, an album's titles and an artist's releases.
struct DemoTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        try await Task.sleep(for: .milliseconds(250))
        let url = request.url?.absoluteString ?? ""
        let query = URLComponents(string: url)?.queryItems ?? []
        let body: [String: Any]
        let path = URL(string: url)?.path ?? ""
        if path == "/v1/me" {
            body = ["id": "demo-moi"]
        } else if url.contains("/me/playlists") {
            body = ["items": DemoCatalog.playlistNames.enumerated().map { index, name in
                ["id": "demo-\(index)", "uri": "spotify:playlist:demo-\(index)", "name": name,
                 "owner": ["id": index % 3 == 2 ? "spotify" : "demo-moi"],
                 "images": [["url": DemoCatalog.cover(Double(index) / 8)]], "items": ["total": 20 + index * 7]] as [String: Any]
            }]
        } else if path.hasPrefix("/v1/albums/") && !path.hasSuffix("/tracks") {
            let song = DemoCatalog.songs[0]
            body = ["name": song.album, "album_type": "album", "release_date": "1984-04-25",
                    "artists": song.artists.map { ["name": $0] }, "images": [["url": DemoCatalog.cover(song.hue)]]]
        } else if path.hasPrefix("/v1/artists/") && !path.hasSuffix("/albums") {
            body = ["name": DemoCatalog.songs[0].artists[0], "images": [["url": DemoCatalog.cover(0.9)]]]
        } else if url.contains("/playlists/") {
            let songs = (0..<3).flatMap { _ in DemoCatalog.songs } + [DemoCatalog.long]
            body = ["offset": 0, "items": songs.map { ["item": DemoCatalog.webTrack($0)] }]
        } else if url.contains("/albums/") && url.contains("/tracks") {
            body = ["offset": 0, "items": DemoCatalog.songs.map(DemoCatalog.webTrack)]
        } else if url.contains("/artists/") {
            let offset = Int(query.first { $0.name == "offset" }?.value ?? "0") ?? 0
            let total = 23
            let groups = ["album", "single", "appears_on"]
            let items = (offset..<min(total, offset + 10)).map { index -> [String: Any] in
                let year = 2024 - index / 2
                let type = index % 3 == 1 ? "single" : "album"
                let image: [String: Any] = ["url": DemoCatalog.cover(Double(index % 10) / 10)]
                var release: [String: Any] = ["id": "demo-r\(index)", "uri": "spotify:album:demo-r\(index)"]
                release["name"] = "Sortie numéro \(index + 1)"
                release["release_date"] = "\(year)-03-01"
                release["album_group"] = groups[index % 3]
                release["album_type"] = type
                release["images"] = [image]
                return release
            }
            var page: [String: Any] = ["items": items, "total": total]
            if offset + 10 < total { page["next"] = "https://api.spotify.com/v1/artists/x/albums?offset=\(offset + 10)" }
            body = page
        } else {
            body = [:]
        }
        return (try JSONSerialization.data(withJSONObject: body), 200)
    }
}

/// The picker: one button per state, plus the free-account switch.
struct DemoPicker: View {
    let controller: AppController
    let engine: DemoEngine
    @State private var current: DemoScene = .playing
    @State private var free = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("États de minispot").font(.headline).padding(.bottom, 4)
            ForEach(DemoScene.allCases) { scene in
                Button { show(scene) } label: {
                    HStack {
                        Image(systemName: current == scene ? "largecircle.fill.circle" : "circle")
                        Text(scene.rawValue)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider().padding(.vertical, 4)
            Text("Changement de titre, île repliée").font(.caption).foregroundStyle(.secondary)
            Button("Titre suivant") { engine.nextSong(loading: 0.4) }
            Button("Titre suivant, chargement de 3 s") { engine.nextSong(loading: 3) }
            Divider().padding(.vertical, 4)
            Toggle("Compte gratuit (lecture refusée)", isOn: $free)
                .onChange(of: free) { engine.freeAccount = free }
            Text("Faux lecteur : ni Soloist, ni ton compte Spotify, ni tes réglages ne sont touchés. Le minispot normal est fermé pendant ce temps.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 260)
        .onAppear { show(.playing) }
    }

    private static let pretendRelease = MinispotRelease(version: AppVersion("0.2.0")!,
                                                        page: URL(string: "https://github.com/danngossinga/minispot/releases")!, zip: nil)

    private func show(_ scene: DemoScene) {
        current = scene
        let island = controller.island
        island.setSoloistHealth(scene == .expired ? .expired : scene == .stopped ? .stopped : .running)
        island.reportDaysLeft(90)
        island.daysLeft = scene == .updateFailed ? 3 : nil
        if scene == .expiring { island.reportDaysLeft(5) }
        island.updateFailed = scene == .updateFailed
        engine.show(scene)
        controller.minispot.pretend(scene == .newVersion ? Self.pretendRelease : nil)
    }
}
