public enum PlaybackStatus: String, Sendable, Equatable {
    case playing, paused, buffering, idle
}

public enum SoloistHealth: Sendable, Equatable {
    case running, stopped, expired
}

public struct PlayerState: Sendable, Equatable {
    public var loggedIn = false
    public var isActive = false
    public var status: PlaybackStatus = .idle
    public var item: Entity?
    public var context: Entity?
    public var anchor: PositionAnchor?
    public var volume = 40
    public var options = PlaybackOptions(shuffle: false, repeat: .off)
    public var actions = AvailableActions()
    public var queue = Queue()
    public init() {}

    public mutating func apply(_ event: PlaybackEvent) {
        switch event {
        case .authState(let loggedIn, let active):
            self.loggedIn = loggedIn
            isActive = active
        case .playbackState(let snapshot):
            status = snapshot.status
            item = snapshot.item
            context = snapshot.context
            anchor = snapshot.position ?? anchor
            volume = snapshot.volume ?? volume
            isActive = snapshot.isActive ?? isActive
            options = snapshot.options ?? options
            actions = snapshot.actions
        case .trackChanged(let entity): item = entity
        case .playbackChanged(let newStatus): status = newStatus
        case .volumeChanged(let level): volume = level
        case .deviceChanged(let active): isActive = active
        case .contextChanged(let entity): context = entity
        case .optionsChanged(let newOptions): options = newOptions
        case .positionSync(let newAnchor): anchor = newAnchor
        case .queueChanged(let newQueue): queue = newQueue
        case .commandResult, .error, .ignored: break
        }
    }

    public func position(atMs now: Int) -> Int {
        guard let anchor else { return 0 }
        let elapsed = Double(max(0, now - anchor.timestampMs)) * anchor.speed
        let position = anchor.positionMs + Int(elapsed)
        guard let duration = item?.durationMs else { return position }
        return min(position, duration)
    }
}

public enum IslandMode: Sendable, Equatable {
    case configuration, stopped, expired, notConnected, remote, idle, buffering, ad, episode, paused, playing

    public var flashWord: String? {
        switch self {
        case .configuration: nil
        case .stopped: "Lecteur arrêté"
        case .expired: "Mise à jour requise"
        case .notConnected: "Pas connecté"
        case .remote: "Sur un autre appareil"
        case .idle: "Rien en lecture"
        case .buffering: "Chargement…"
        case .ad: "Pub"
        case .episode: "Balado"
        case .paused: "En pause"
        case .playing: "Lecture"
        }
    }
}

public struct AppState: Sendable, Equatable {
    public var setupDone: Bool
    public var soloist: SoloistHealth
    public var player: PlayerState

    public init(setupDone: Bool, soloist: SoloistHealth, player: PlayerState) {
        self.setupDone = setupDone; self.soloist = soloist; self.player = player
    }

    public var acceptsPlaybackCommands: Bool { setupDone }

    public var mode: IslandMode {
        if !setupDone { return .configuration }
        switch soloist {
        case .stopped: return .stopped
        case .expired: return .expired
        case .running: break
        }
        if !player.loggedIn { return .notConnected }
        if !player.isActive { return .remote }
        if player.status == .idle { return .idle }
        if player.status == .buffering { return .buffering }
        if player.item?.kind == .ad { return .ad }
        if player.item?.kind == .episode { return .episode }
        return player.status == .paused ? .paused : .playing
    }
}
