import Foundation
import Testing
@testable import MinispotCore

private func event(_ json: String) -> PlaybackEvent {
    SoloistWire.event(from: Data(json.utf8))
}

private let fullSnapshot = """
{"type":"playback_state","status":"playing",
 "item":{"uri":"spotify:track:2JRo0gjbX4GrCqBYdRohoo","entity_type":"track","decorations":{
   "identity":{"name":"My Song"},
   "visual_identity":{"cover":[{"url":"https://i.scdn.co/image/small","size":"small"},{"url":"https://i.scdn.co/image/large","size":"large"}]},
   "parent":{"entity":{"uri":"spotify:album:4aawyAB9vmqN3uQ7FjRGTy","entity_type":"album","decorations":{"identity":{"name":"Album Name"}}}},
   "creators":[{"entity":{"uri":"spotify:artist:9","entity_type":"artist","decorations":{"identity":{"name":"Artist Name"}}}}],
   "playback":{"duration_ms":210000,"content_ratings":["explicit"]}}},
 "context":{"uri":"spotify:playlist:37i9","entity_type":"playlist","decorations":{"identity":{"name":"Today's Top Hits"}}},
 "position":{"position_ms":45000,"timestamp_ms":1747654321000,"speed":1.0},
 "volume":65,"is_active":true,
 "options":{"shuffle":false,"repeat":"context","playback_speed":1.0,"modes":{}},
 "available_actions":{"pause":{},"seek":{},"seek_forward":{"step_ms":15000},"seek_backward":{"step_ms":15000}}}
"""

@Test("un instantané de lecture complet devient l'état du lecteur")
func playbackSnapshot() {
    var player = PlayerState()
    player.apply(event(fullSnapshot))
    #expect(player.status == .playing)
    #expect(player.isActive)
    #expect(player.volume == 65)
    #expect(player.options == PlaybackOptions(shuffle: false, repeat: .context))
    #expect(player.item == Entity(
        uri: "spotify:track:2JRo0gjbX4GrCqBYdRohoo", kind: .track, name: "My Song",
        coverURL: "https://i.scdn.co/image/large", parentName: "Album Name",
        parentURI: "spotify:album:4aawyAB9vmqN3uQ7FjRGTy",
        creators: [.init(uri: "spotify:artist:9", name: "Artist Name")],
        durationMs: 210000, explicit: true))
    #expect(player.context?.name == "Today's Top Hits")
    #expect(player.actions.allows(.pause))
    #expect(player.actions.allows(.skipNext) == false)
    #expect(player.actions.seekStepMs == 15000)
}

@Test("la position s'interpole à partir de l'ancre envoyée par Soloist")
func positionInterpolation() {
    var player = PlayerState()
    player.apply(event(fullSnapshot))
    #expect(player.position(atMs: 1747654323500) == 47500)
    player.apply(event(#"{"type":"position_sync","position":{"position_ms":30000,"timestamp_ms":1000,"speed":0}}"#))
    #expect(player.position(atMs: 9000) == 30000)
    player.apply(event(#"{"type":"position_sync","position":{"position_ms":209000,"timestamp_ms":1000,"speed":1}}"#))
    #expect(player.position(atMs: 5000) == 210000)
}

@Test("les événements partiels mettent à jour l'état sans effacer le reste")
func granularEvents() {
    var player = PlayerState()
    player.apply(event(fullSnapshot))
    player.apply(event(#"{"type":"playback_changed","status":"paused"}"#))
    player.apply(event(#"{"type":"volume_changed","volume":42}"#))
    player.apply(event(#"{"type":"device_changed","is_active":false,"device_name":"minispot"}"#))
    player.apply(event(#"{"type":"options_changed","options":{"shuffle":true,"repeat":"track"}}"#))
    player.apply(event(#"{"type":"track_changed","item":{"uri":"spotify:episode:7","entity_type":"episode","decorations":{"identity":{"name":"Épisode 12"}}}}"#))
    #expect(player.status == .paused)
    #expect(player.volume == 42)
    #expect(player.isActive == false)
    #expect(player.options == PlaybackOptions(shuffle: true, repeat: .track))
    #expect(player.item?.name == "Épisode 12")
    #expect(player.item?.kind == .episode)
    #expect(player.context?.name == "Today's Top Hits")
}

@Test("l'état de connexion suit auth_state")
func authState() {
    var player = PlayerState()
    player.apply(event(#"{"type":"auth_state","logged_in":true,"is_active":false,"device_name":"minispot"}"#))
    #expect(player.loggedIn)
    #expect(player.isActive == false)
    player.apply(event(#"{"type":"auth_state","logged_in":false,"is_active":false,"device_name":"minispot"}"#))
    #expect(player.loggedIn == false)
}

@Test("la file d'attente garde les titres joués et à venir avec leur provenance")
func queue() {
    var player = PlayerState()
    player.apply(event("""
    {"type":"queue_changed",
     "previous":[{"uid":"a","source":"context","item":{"uri":"spotify:track:a","entity_type":"track","decorations":{}}}],
     "upcoming":[{"uid":"b","source":"queue","item":{"uri":"spotify:track:b","entity_type":"track","decorations":{"identity":{"name":"Next Song"}}}},
                 {"uid":"c","source":"autoplay","item":{"uri":"spotify:track:c","entity_type":"track","decorations":{"identity":{"name":"Radio"}}}}]}
    """))
    #expect(player.queue.previous.map(\.item.uri) == ["spotify:track:a"])
    #expect(player.queue.upcoming.map(\.source) == [.queue, .autoplay])
    #expect(player.queue.upcoming.first?.item.name == "Next Song")
}

@Test("un événement inconnu ou mal formé est ignoré sans planter")
func unknownEvents() {
    #expect(event(#"{"type":"something_new","x":1}"#) == .ignored)
    #expect(event("pas du json") == .ignored)
    #expect(event(#"{"type":"track_changed","item":{"entity_type":"mystery"}}"#) == .ignored)
}

@Test("les commandes partent dans le format JSON de Soloist")
func commandEncoding() throws {
    func json(_ command: SoloistCommand) throws -> [String: AnyHashable] {
        let object = try JSONSerialization.jsonObject(with: command.encoded())
        return try #require(object as? [String: AnyHashable])
    }
    #expect(try json(.play(uri: nil)) == ["type": "command", "command": "play"])
    #expect(try json(.play(uri: "spotify:album:1")) == ["type": "command", "command": "play", "uri": "spotify:album:1"])
    #expect(try json(.seek(positionMs: 30000)) == ["type": "command", "command": "seek", "position_ms": 30000])
    #expect(try json(.setVolume(50)) == ["type": "command", "command": "set_volume", "volume": 50])
    #expect(try json(.setShuffle(true)) == ["type": "command", "command": "set_shuffle", "enabled": true])
    #expect(try json(.addToQueue(uri: "spotify:track:6")) == ["type": "command", "command": "add_to_queue", "uri": "spotify:track:6"])
    #expect(try json(.getQueue(limit: 50)) == ["type": "command", "command": "get_queue", "limit": 50])
    #expect(try json(.activate) == ["type": "command", "command": "activate"])
}

@Test("un mode de répétition devient les deux commandes dans l'ordre de la doc")
func repeatSequence() {
    #expect(SoloistCommand.repeatMode(.off) == [.setRepeatTrack(false), .setRepeatContext(false)])
    #expect(SoloistCommand.repeatMode(.context) == [.setRepeatTrack(false), .setRepeatContext(true)])
    #expect(SoloistCommand.repeatMode(.track) == [.setRepeatContext(false), .setRepeatTrack(true)])
}
