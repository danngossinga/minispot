public enum Panel: Sendable, Equatable {
    case playlists, queue
    case playlist(Playlist)
    case album(uri: SpotifyURI, name: String, imageURL: String?)
    case artist(uri: SpotifyURI, name: String)
}

public struct IslandSize: Sendable, Equatable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
}

public enum IslandShape: Sendable, Equatable {
    case collapsed, hover, expanded, ear, setup
    case flash(String)
    case announce(TrackAnnouncement)
}

/// The new track, as the collapsed island announces it below the notch.
public struct TrackAnnouncement: Sendable, Hashable {
    public var title: String
    public var subtitle: String
    public init(title: String, subtitle: String) { self.title = title; self.subtitle = subtitle }
}

public struct IslandLayout: Sendable, Equatable {
    public var shape: IslandShape
    public var size: IslandSize
    /// Bottom corner radius, as the prototype draws each shape.
    public var radius: Double {
        switch shape {
        case .collapsed, .ear, .flash, .announce: 9
        case .hover: 20
        case .expanded, .setup: 22
        }
    }

    public static let collapsedHeight = 30.0
    static let earMargin = 18.0
    static let flashCharWidth = 7.0
    /// How far the collapsed island drops to show a new track's title and artist.
    static let announcementDrop = 38.0

    public static func resolve(mode: IslandMode, hovering: Bool, panel: Panel?, flash: String?, notchWidth: Double,
                               notchHeight: Double = 30, setupHeight: Double = 250,
                               announcement: TrackAnnouncement? = nil) -> IslandLayout {
        // The prototype was drawn under a 30 pt notch; a taller notch pushes everything down by the difference.
        let extra = max(0, notchHeight - collapsedHeight)
        let strip = collapsedHeight + extra
        // 36 pt past each side of the notch: room for the ring and the bars, while hiding as few menu bar icons as
        // possible (the menu bar has no way to make room for a window).
        let collapsedWidth = max(257, notchWidth + 2 * 36)
        if mode == .configuration {
            return IslandLayout(shape: .setup, size: IslandSize(width: 336, height: setupHeight))
        }
        if panel != nil {
            return IslandLayout(shape: .expanded, size: IslandSize(width: 336, height: 372 + extra))
        }
        if hovering {
            return IslandLayout(shape: .hover, size: IslandSize(width: 336, height: 168 + extra))
        }
        if let flash {
            let side = Double(flash.count) * flashCharWidth + 26
            return IslandLayout(shape: .flash(flash), size: IslandSize(width: max(300, notchWidth + 2 * side), height: strip))
        }
        if let announcement {
            return IslandLayout(shape: .announce(announcement), size: IslandSize(width: collapsedWidth, height: strip + announcementDrop))
        }
        if mode == .idle || mode == .notConnected {
            return IslandLayout(shape: .ear, size: IslandSize(width: max(220, notchWidth + 2 * earMargin), height: strip))
        }
        return IslandLayout(shape: .collapsed, size: IslandSize(width: collapsedWidth, height: strip))
    }
}

/// What the collapsed island shows in passing: a state's word, or the new track dropping below the notch.
public enum Passing: Sendable, Equatable {
    case word(String)
    case track(TrackAnnouncement)
}

/// The passing message on the collapsed island. A state's word or a new track shows at once and replaces the one
/// before; a notice (« Mise à jour dans 5 j ») waits for it to finish, so a change that follows the notice closely
/// does not wipe it out. Notices due together show one after the other.
public struct FlashMessage: Sendable, Equatable {
    public static let duration = 2.5
    public static let announcementDuration = 3.0
    /// Between two tracks, « Chargement… » only shows once the new track has been loading this long.
    public static let slowLoad = 2.0
    private var current: (passing: Passing, from: Double, until: Double)?
    private var notice: Notice?
    private var announcedAt: Double?
    private var loadingSince: Double?
    private var loadingWordFrom: Double?

    public init() {}

    public mutating func modeChanged(from old: IslandMode, to new: IslandMode, at time: Double) {
        guard old != new else { return }
        let loadedSlowly = loadingSince.map { time > $0 + Self.slowLoad } ?? false
        if old == .buffering { loadingSince = nil; cancelLoadingWord(at: time) }
        if new == .buffering { loadingSince = time }
        // Between two tracks the announcement stands for « Chargement… » and « Lecture »; Soloist may send the new
        // track before or after it starts loading, so both orders end the same way.
        if betweenTracks(at: time) {
            if new == .buffering { deferLoadingWord(to: time + Self.slowLoad, at: time); return }
            if new == .playing || new == .episode, !loadedSlowly, case .track = current?.passing { return }
        }
        guard let word = new.flashWord else { return }
        start(.word(word), at: time, for: Self.duration)
    }

    public mutating func announce(_ track: TrackAnnouncement, at time: Double) {
        announcedAt = time
        start(.track(track), at: time, for: Self.announcementDuration)
        if let loadingSince { deferLoadingWord(to: loadingSince + Self.slowLoad, at: time) }
    }

    public mutating func show(_ word: String, at time: Double) {
        if let notice, time < notice.until {
            self.notice?.words.append(word)
            return
        }
        notice = Notice(words: [word], from: max(time, current.map { $0.until } ?? time,
                                                 loadingWordFrom.map { $0 + Self.duration } ?? time))
    }

    public func passing(at time: Double) -> Passing? {
        if let from = loadingWordFrom, time > from, time < from + Self.duration, (current?.from ?? -.infinity) < from {
            return .word(IslandMode.buffering.flashWord ?? "")
        }
        if let current, time < current.until { return current.passing }
        if let notice, time >= notice.from, time < notice.until {
            return .word(notice.words[Int((time - notice.from) / Self.duration)])
        }
        return nil
    }

    public func word(at time: Double) -> String? {
        if case .word(let word) = passing(at: time) { return word }
        return nil
    }

    /// Something shows now, or « Chargement… » is due soon: the island must refresh on time.
    public func isLive(at time: Double) -> Bool {
        passing(at: time) != nil || loadingWordFrom.map { time < $0 + Self.duration } == true
    }

    private func betweenTracks(at time: Double) -> Bool {
        announcedAt.map { time < $0 + Self.announcementDuration } ?? false
    }

    /// « Chargement… » once the new track has loaded too long; a notice due meanwhile waits for it. Notices
    /// already shown in full by `time` are dropped, or they would hold a later one under the announcement.
    private mutating func deferLoadingWord(to from: Double, at time: Double) {
        loadingWordFrom = from
        if let notice, notice.from < from + Self.duration, notice.until > from {
            self.notice = Notice(words: notice.unshown(at: time), from: from + Self.duration)
        }
    }

    /// The track has loaded: a notice that was waiting only for « Chargement… » shows once the words before it end.
    private mutating func cancelLoadingWord(at time: Double) {
        guard let from = loadingWordFrom else { return }
        loadingWordFrom = nil
        if let notice, notice.from == from + Self.duration, time < from {
            self.notice?.from = max(time, current.map { $0.until } ?? time)
        }
    }

    private mutating func start(_ passing: Passing, at time: Double, for length: Double) {
        current = (passing, time, time + length)
        if let notice, time < notice.until { self.notice = Notice(words: notice.unshown(at: time), from: time + length) }
    }

    /// Notices shown back to back from `from`, each for the usual duration.
    private struct Notice: Equatable {
        var words: [String]
        var from: Double
        var until: Double { from + FlashMessage.duration * Double(words.count) }

        /// The notices not yet shown in full by `time`: one cut short shows again from its start.
        func unshown(at time: Double) -> [String] {
            Array(words.dropFirst(time > from ? Int((time - from) / FlashMessage.duration) : 0))
        }
    }

    public static func == (a: FlashMessage, b: FlashMessage) -> Bool {
        a.current?.passing == b.current?.passing && a.current?.from == b.current?.from && a.current?.until == b.current?.until
            && a.notice == b.notice && a.announcedAt == b.announcedAt
            && a.loadingSince == b.loadingSince && a.loadingWordFrom == b.loadingWordFrom
    }
}
