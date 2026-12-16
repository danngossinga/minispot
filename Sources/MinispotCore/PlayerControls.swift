public enum ControlKind: Sendable, Equatable {
    case playlists, shuffle, previous, playPause, next, `repeat`, queue, back15, forward15
}

public struct ControlButton: Sendable, Equatable {
    public var kind: ControlKind
    public var enabled: Bool
    public var label: String?
}

public struct PlayerControls: Sendable, Equatable {
    public var title = ""
    public var artist = ""
    public var context: String?
    public var remoteTag: String?
    public var listenHere = false
    public var explicitBadge = false
    public var canSeek = false
    public var buttons: [ControlButton] = []

    public init(player: PlayerState) {
        let item = player.item
        let actions = player.actions
        title = item?.kind == .ad ? "Publicité" : item?.name ?? ""
        artist = item?.creators.map(\.name).joined(separator: ", ") ?? ""
        explicitBadge = item?.explicit ?? false
        canSeek = actions.allows(.seek)
        if player.isActive {
            context = player.context?.name
        } else {
            remoteTag = "Autre appareil"
            listenHere = true
        }

        let isPlaying = player.status == .playing || player.status == .buffering
        let playPause = ControlButton(kind: .playPause, enabled: actions.allows(isPlaying ? .pause : .play), label: nil)
        if item?.kind == .episode {
            let seconds = (actions.seekStepMs ?? PlayerCommands.defaultStepMs) / 1000
            buttons = [
                ControlButton(kind: .playlists, enabled: true, label: nil),
                ControlButton(kind: .back15, enabled: actions.allows(.seekBackward), label: "−\(seconds) s"),
                playPause,
                ControlButton(kind: .forward15, enabled: actions.allows(.seekForward), label: "+\(seconds) s"),
                ControlButton(kind: .queue, enabled: true, label: nil),
            ]
        } else {
            buttons = [
                ControlButton(kind: .playlists, enabled: true, label: nil),
                ControlButton(kind: .shuffle, enabled: actions.allows(.shuffle), label: nil),
                ControlButton(kind: .previous, enabled: actions.allows(.skipPrev), label: nil),
                playPause,
                ControlButton(kind: .next, enabled: actions.allows(.skipNext), label: nil),
                ControlButton(kind: .repeat, enabled: actions.allows(.setRepeat), label: nil),
                ControlButton(kind: .queue, enabled: true, label: nil),
            ]
        }
    }

    public func button(_ kind: ControlKind) -> ControlButton? { buttons.first { $0.kind == kind } }
}

public enum PlayerCommands {
    static let defaultStepMs = 15_000

    public static func skip(_ kind: ControlKind, player: PlayerState, nowMs: Int) -> SoloistCommand? {
        let step = player.actions.seekStepMs ?? defaultStepMs
        let position = player.position(atMs: nowMs)
        switch kind {
        case .back15: return .seek(positionMs: max(0, position - step))
        case .forward15:
            let target = position + step
            return .seek(positionMs: player.item?.durationMs.map { min(target, $0) } ?? target)
        case .previous: return .skipPrev
        case .next: return .skipNext
        default: return nil
        }
    }

    public static func playPause(player: PlayerState) -> SoloistCommand {
        player.status == .playing || player.status == .buffering ? .pause : .play(uri: nil)
    }

    public static func nextRepeat(after mode: RepeatMode) -> RepeatMode {
        switch mode {
        case .off: .context
        case .context: .track
        case .track: .off
        }
    }
}

public enum VolumeAction: Sendable, Equatable {
    case setVolume(Int)
    case message(String)
}

public enum VolumeGesture {
    static let percentPerTick = 2.0

    public static func scroll(deltaY: Double, player: PlayerState) -> VolumeAction {
        guard player.isActive else { return .message("Le volume se règle sur l’autre appareil") }
        // From an odd volume (set from a phone), the first tick lands on the next even one.
        let start = (Double(player.volume) / percentPerTick).rounded(deltaY < 0 ? .up : .down)
        let target = (start + deltaY) * percentPerTick
        return .setVolume(Int(min(100, max(0, target.rounded()))))
    }
}

public struct QueueSection: Sendable, Equatable {
    public var title: String
    public var entries: [QueueEntry]
}

public struct QueueSections: Sendable, Equatable {
    public var upcoming: [QueueSection] = []
    public var played: QueueSection

    public init(queue: Queue, contextName: String?) {
        let groups: [(String, QueueSource)] = [
            ("Ajoutés par toi", .queue),
            (contextName.map { "Suite de \($0)" } ?? "Suite", .context),
            ("Lecture automatique", .autoplay),
        ]
        upcoming = groups.compactMap { title, source in
            let entries = queue.upcoming.filter { $0.source == source }
            return entries.isEmpty ? nil : QueueSection(title: title, entries: entries)
        }
        played = QueueSection(title: "Déjà joués", entries: queue.previous)
    }
}

public enum Toast {
    public static func addedToQueue(_ title: String) -> String { "« \(title) » ajouté à la file d’attente" }
}
