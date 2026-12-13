public typealias SpotifyURI = String

public protocol PlaybackEngine: AnyObject, Sendable {
    var events: AsyncStream<PlaybackEvent> { get }
    func start() async throws
    func stop() async
    func play(context: SpotifyURI?, startAt index: Int?) async throws
    /// Plays a playlist or album starting at one of its tracks.
    func play(context: SpotifyURI, fromTrack track: SpotifyURI) async throws
    func pause() async throws
    func next() async throws
    func previous() async throws
    func seek(to ms: Int) async throws
    func setVolume(_ percent: Int) async throws
    func setShuffle(_ on: Bool) async throws
    func setRepeat(_ mode: RepeatMode) async throws
    func addToQueue(_ track: SpotifyURI) async throws
    func activate() async throws
}

/// Where a playlist or album starts when minispot asks Spotify to play it.
public enum PlayOffset: Sendable, Equatable {
    case index(Int)
    case track(SpotifyURI)
}
