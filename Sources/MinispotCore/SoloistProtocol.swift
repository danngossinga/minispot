import Foundation

public enum RepeatMode: String, Sendable, Equatable { case off, context, track }

public struct PlaybackOptions: Sendable, Equatable {
    public var shuffle: Bool
    public var `repeat`: RepeatMode
    public init(shuffle: Bool, repeat: RepeatMode) { self.shuffle = shuffle; self.repeat = `repeat` }
}

public enum PlayerAction: String, Sendable, CaseIterable {
    case pause, resume, play, skipNext = "skip_next", skipPrev = "skip_prev", seek
    case seekForward = "seek_forward", seekBackward = "seek_backward"
    case shuffle, setRepeat = "set_repeat", addToQueue = "add_to_queue"
}

public struct AvailableActions: Sendable, Equatable {
    public var keys: Set<String> = []
    public var seekStepMs: Int?
    public init(keys: Set<String> = [], seekStepMs: Int? = nil) { self.keys = keys; self.seekStepMs = seekStepMs }
    public func allows(_ action: PlayerAction) -> Bool { keys.contains(action.rawValue) }
}

public struct PositionAnchor: Sendable, Equatable {
    public var positionMs: Int
    public var timestampMs: Int
    public var speed: Double
}

public enum QueueSource: String, Sendable, Equatable { case context, queue, autoplay }

public struct QueueEntry: Sendable, Equatable {
    public var uid: String
    public var source: QueueSource
    public var item: Entity
}

public struct Queue: Sendable, Equatable {
    public var previous: [QueueEntry] = []
    public var upcoming: [QueueEntry] = []
    public init(previous: [QueueEntry] = [], upcoming: [QueueEntry] = []) { self.previous = previous; self.upcoming = upcoming }
}

public struct PlaybackSnapshot: Sendable, Equatable {
    public var status: PlaybackStatus
    public var item: Entity?
    public var context: Entity?
    public var position: PositionAnchor?
    public var volume: Int?
    public var isActive: Bool?
    public var options: PlaybackOptions?
    public var actions: AvailableActions
}

public enum PlaybackEvent: Sendable, Equatable {
    case authState(loggedIn: Bool, isActive: Bool)
    case playbackState(PlaybackSnapshot)
    case trackChanged(Entity)
    case playbackChanged(PlaybackStatus)
    case volumeChanged(Int)
    case deviceChanged(isActive: Bool)
    case contextChanged(Entity)
    case optionsChanged(PlaybackOptions)
    case positionSync(PositionAnchor)
    case queueChanged(Queue)
    case commandResult(String)
    case error(String)
    case ignored

    public var volume: Int? {
        switch self {
        case .volumeChanged(let level): level
        case .playbackState(let snapshot): snapshot.volume
        default: nil
        }
    }
}

public enum SoloistWire {
    public static func event(from data: Data) -> PlaybackEvent {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return .ignored }
        switch type {
        case "auth_state":
            return .authState(loggedIn: json["logged_in"] as? Bool ?? false, isActive: json["is_active"] as? Bool ?? false)
        case "playback_state":
            return .playbackState(PlaybackSnapshot(
                status: PlaybackStatus(wire: json["status"]),
                item: Entity.present(json["item"]),
                context: Entity.present(json["context"]),
                position: (json["position"] as? [String: Any]).flatMap(PositionAnchor.init(wire:)),
                volume: json["volume"] as? Int,
                isActive: json["is_active"] as? Bool,
                options: (json["options"] as? [String: Any]).map(PlaybackOptions.init(wire:)),
                actions: AvailableActions(wire: json["available_actions"] as? [String: Any] ?? [:])))
        case "track_changed":
            guard let item = Entity.present(json["item"]) else { return .ignored }
            return .trackChanged(item)
        case "playback_changed":
            return .playbackChanged(PlaybackStatus(wire: json["status"]))
        case "volume_changed":
            guard let volume = json["volume"] as? Int else { return .ignored }
            return .volumeChanged(volume)
        case "device_changed":
            return .deviceChanged(isActive: json["is_active"] as? Bool ?? false)
        case "context_changed":
            guard let context = Entity.present(json["context"]) else { return .ignored }
            return .contextChanged(context)
        case "options_changed":
            guard let options = json["options"] as? [String: Any] else { return .ignored }
            return .optionsChanged(PlaybackOptions(wire: options))
        case "position_sync":
            guard let anchor = (json["position"] as? [String: Any]).flatMap(PositionAnchor.init(wire:)) else { return .ignored }
            return .positionSync(anchor)
        case "queue_changed":
            return .queueChanged(Queue(previous: QueueEntry.list(json["previous"]), upcoming: QueueEntry.list(json["upcoming"])))
        case "command_result":
            return .commandResult(json["command"] as? String ?? "")
        case "error":
            return .error(json["message"] as? String ?? "")
        default:
            return .ignored
        }
    }
}

extension PlaybackStatus {
    init(wire: Any?) {
        self = (wire as? String).flatMap(PlaybackStatus.init(rawValue:)) ?? .idle
    }
}

extension PlaybackOptions {
    init(wire: [String: Any]) {
        self.init(shuffle: wire["shuffle"] as? Bool ?? false,
                  repeat: (wire["repeat"] as? String).flatMap(RepeatMode.init(rawValue:)) ?? .off)
    }
}

extension PositionAnchor {
    init?(wire: [String: Any]) {
        guard let position = wire["position_ms"] as? Int, let timestamp = wire["timestamp_ms"] as? Int else { return nil }
        self.init(positionMs: position, timestampMs: timestamp, speed: (wire["speed"] as? NSNumber)?.doubleValue ?? 0)
    }
}

extension AvailableActions {
    init(wire: [String: Any]) {
        let step = (wire["seek_forward"] as? [String: Any])?["step_ms"] as? Int
            ?? (wire["seek_backward"] as? [String: Any])?["step_ms"] as? Int
        self.init(keys: Set(wire.keys), seekStepMs: step)
    }
}

extension QueueEntry {
    static func list(_ wire: Any?) -> [QueueEntry] {
        (wire as? [[String: Any]] ?? []).compactMap { entry in
            guard let item = entry["item"] as? [String: Any] else { return nil }
            let entity = Entity(wire: item)
            return QueueEntry(uid: entry["uid"] as? String ?? entity.uri,
                              source: (entry["source"] as? String).flatMap(QueueSource.init(rawValue:)) ?? .context,
                              item: entity)
        }
    }
}

extension Entity {
    static let coverPreference = ["large", "default", "xlarge", "small"]

    /// Soloist sends an entity with an empty URI when there is nothing; treat it as absent.
    static func present(_ wire: Any?) -> Entity? {
        guard let json = wire as? [String: Any] else { return nil }
        let entity = Entity(wire: json)
        return entity.uri.isEmpty ? nil : entity
    }

    init(wire: [String: Any]) {
        let decorations = wire["decorations"] as? [String: Any] ?? [:]
        let name = (decorations["identity"] as? [String: Any])?["name"] as? String ?? ""
        let covers = (decorations["visual_identity"] as? [String: Any])?["cover"] as? [[String: Any]] ?? []
        let cover = Self.coverPreference.lazy.compactMap { size in covers.first { $0["size"] as? String == size }?["url"] as? String }.first
            ?? covers.first?["url"] as? String
        let parent = ((decorations["parent"] as? [String: Any])?["entity"] as? [String: Any]).map(Entity.init(wire:))
        let creators = (decorations["creators"] as? [[String: Any]] ?? []).compactMap { creator -> Creator? in
            guard let entity = creator["entity"] as? [String: Any] else { return nil }
            let decoded = Entity(wire: entity)
            return Creator(uri: decoded.uri.isEmpty ? nil : decoded.uri, name: decoded.name)
        }
        let playback = decorations["playback"] as? [String: Any] ?? [:]
        self.init(uri: wire["uri"] as? String ?? "",
                  kind: (wire["entity_type"] as? String).flatMap(EntityKind.init(rawValue:)) ?? .unknown,
                  name: name, coverURL: cover, parentName: parent?.name,
                  parentURI: parent.flatMap { $0.uri.isEmpty ? nil : $0.uri },
                  creators: creators, durationMs: playback["duration_ms"] as? Int,
                  explicit: (playback["content_ratings"] as? [String] ?? []).contains("explicit"))
    }
}

public enum SoloistCommand: Sendable, Equatable {
    case getAuthState, getState
    case getQueue(limit: Int)
    case play(uri: String?)
    case pause, skipNext, skipPrev
    case seek(positionMs: Int)
    case setVolume(Int)
    case setShuffle(Bool)
    case setRepeatContext(Bool)
    case setRepeatTrack(Bool)
    case addToQueue(uri: String)
    case activate, deactivate

    public func encoded() -> Data {
        var body: [String: Any] = ["type": "command"]
        switch self {
        case .getAuthState: body["command"] = "get_auth_state"
        case .getState: body["command"] = "get_state"
        case .getQueue(let limit): body["command"] = "get_queue"; body["limit"] = limit
        case .play(let uri): body["command"] = "play"; if let uri { body["uri"] = uri }
        case .pause: body["command"] = "pause"
        case .skipNext: body["command"] = "skip_next"
        case .skipPrev: body["command"] = "skip_prev"
        case .seek(let position): body["command"] = "seek"; body["position_ms"] = position
        case .setVolume(let volume): body["command"] = "set_volume"; body["volume"] = volume
        case .setShuffle(let on): body["command"] = "set_shuffle"; body["enabled"] = on
        case .setRepeatContext(let on): body["command"] = "set_repeat_context"; body["enabled"] = on
        case .setRepeatTrack(let on): body["command"] = "set_repeat_track"; body["enabled"] = on
        case .addToQueue(let uri): body["command"] = "add_to_queue"; body["uri"] = uri
        case .activate: body["command"] = "activate"
        case .deactivate: body["command"] = "deactivate"
        }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    public static func repeatMode(_ mode: RepeatMode) -> [SoloistCommand] {
        switch mode {
        case .off: [.setRepeatTrack(false), .setRepeatContext(false)]
        case .context: [.setRepeatTrack(false), .setRepeatContext(true)]
        case .track: [.setRepeatContext(false), .setRepeatTrack(true)]
        }
    }
}
