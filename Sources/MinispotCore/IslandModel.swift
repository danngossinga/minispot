import Foundation
import Observation

@MainActor
@Observable
public final class IslandModel {
    public private(set) var state: AppState
    public private(set) var panel: Panel?
    public private(set) var backTarget: Panel?
    public private(set) var hovering = false
    public var notchWidth: Double
    public var notchHeight = 30.0
    public var daysLeft: Int?
    public var updateFailed = false
    public var setupHeight = 250.0
    public var deviceName = DeviceName.text(macName: nil)
    /// Told each volume set or reported for this Mac, so it can be given back to Soloist at its next start.
    @ObservationIgnored public var onVolume: (Int) -> Void = { _ in }

    private let engine: PlaybackEngine
    @ObservationIgnored private let clock: () -> Double
    private var flash = FlashMessage()
    private var toastMessage: (text: String, until: Double)?
    private var ticks = 0
    private var volumeShownUntil: Double?
    private var remoteVolumeToldAt: Double?
    private var expiryFlashedFor: Int?
    /// The track last heard playing, so the next one can be announced; forgotten in a message state, so the first
    /// play after « Rien en lecture » keeps its word, even though Soloist still names the old track while idle.
    private var heardURI: String?
    /// The playlists panel as it was left (the list, or one playlist and the way back), reopened by the button.
    private var lastPlaylists: (panel: Panel, back: Panel?) = (.playlists, nil)

    static let toastDuration = 2.8
    static let remoteVolumeToastInterval = 3.0
    static let volumeGaugeDuration = 1.2

    public init(engine: PlaybackEngine, setupDone: Bool, notchWidth: Double, clock: @escaping () -> Double) {
        self.engine = engine
        self.notchWidth = notchWidth
        self.clock = clock
        state = AppState(setupDone: setupDone, soloist: .running, player: PlayerState())
    }

    public var layout: IslandLayout {
        _ = ticks
        let passing = flash.passing(at: clock())
        var word: String?, announcement: TrackAnnouncement?
        switch passing {
        case .word(let text): word = text
        case .track(let track): announcement = track
        case nil: break
        }
        return IslandLayout.resolve(mode: state.mode, hovering: hovering, panel: panel, flash: word, notchWidth: notchWidth,
                                    notchHeight: notchHeight, setupHeight: setupHeight, announcement: announcement)
    }

    public var toast: String? {
        _ = ticks
        guard let toastMessage, clock() < toastMessage.until else { return nil }
        return toastMessage.text
    }

    public var controls: PlayerControls { PlayerControls(player: state.player) }
    public var message: IslandMessage? { IslandMessage(mode: state.mode, deviceName: deviceName) }
    public var expiryBadge: String? { ExpiryBadge.text(daysLeft: daysLeft, updateFailed: updateFailed) }
    public var volumeGauge: Int? {
        _ = ticks
        guard let volumeShownUntil, clock() < volumeShownUntil else { return nil }
        return state.player.volume
    }

    public func tick() { ticks &+= 1 }

    /// How often the island should refresh, in seconds: a quarter second while something shown expires on time
    /// (a passing message, a toast, the volume gauge) or while the open island shows the progress bar and its
    /// times; once a second otherwise, which is enough for the collapsed progress ring.
    public var tickInterval: Double {
        let now = clock()
        let expiring = flash.isLive(at: now)
            || toastMessage.map { now < $0.until } == true
            || volumeShownUntil.map { now < $0 } == true
        return expiring || hovering || panel != nil ? 0.25 : 1
    }

    static let commandRefused = "Soloist a refusé la commande"

    public func receive(_ event: PlaybackEvent) {
        if case .error = event { show(Self.commandRefused) }
        mutate { $0.player.apply(event) }
        if state.player.isActive, let volume = event.volume { onVolume(volume) }
    }

    public func setSoloistHealth(_ health: SoloistHealth) {
        mutate { $0.soloist = health }
    }

    public func pointerEntered() { hovering = true }

    public func pointerExited() { hovering = false }

    public func show(_ message: String) {
        toastMessage = (message, clock() + Self.toastDuration)
    }

    public func closePanel() { setPanel(nil, back: nil) }

    /// Opens a panel from the player (a link or a button): there is nothing to go back to.
    public func open(_ target: Panel) { setPanel(target, back: nil) }

    /// Opens a panel from inside the current one (an album from an artist's releases, a playlist from
    /// the list): its header then leads back to where it came from.
    public func drillDown(_ target: Panel) { setPanel(target, back: panel) }

    public func goBack() { setPanel(backTarget, back: nil) }

    /// The artist link opens the artist's releases, or closes them when they are already open.
    public func openArtist(uri: SpotifyURI, name: String) {
        let target = Panel.artist(uri: uri, name: name)
        panel == target ? closePanel() : open(target)
    }

    /// The Playlists button stays pressed while the list or one of its playlists is open.
    public var playlistsOpen: Bool { panel.map(Self.isPlaylists) ?? false }

    /// Soloist reports how many days its version has left; in the last week the island says it once per count.
    public func reportDaysLeft(_ days: Int) {
        daysLeft = days
        // A fresh version resets the count: the next approach of its expiry is announced again.
        if days > ExpiryBadge.warningDays { expiryFlashedFor = nil }
        guard days <= ExpiryBadge.warningDays, expiryFlashedFor != days else { return }
        expiryFlashedFor = days
        flash.show("Mise à jour dans \(days) j", at: clock())
    }

    /// A passing message can show now: the island is not in setup, open on a panel, or hovered.
    public var showsNotices: Bool { state.mode != .configuration && panel == nil && !hovering }

    /// A newer minispot is published: the collapsed island says so, like the expiry notice.
    public func reportNewVersion(_ version: String) {
        flash.show("minispot \(version) disponible", at: clock())
    }

    public func tap(_ control: ControlKind) async {
        switch control {
        case .playlists:
            if playlistsOpen { closePanel() } else { setPanel(lastPlaylists.panel, back: lastPlaylists.back) }
            return
        case .queue: toggle(.queue); return
        default: break
        }
        guard state.acceptsPlaybackCommands, controls.button(control)?.enabled ?? false else { return }
        let player = state.player
        await run {
            switch control {
            case .playPause:
                if player.status == .playing || player.status == .buffering { try await engine.pause() }
                else { try await engine.play(context: nil, startAt: nil) }
            case .next: try await engine.next()
            case .previous: try await engine.previous()
            case .back15, .forward15:
                if case .seek(let target) = PlayerCommands.skip(control, player: player, nowMs: nowMs) {
                    try await engine.seek(to: target)
                }
            case .shuffle: try await engine.setShuffle(!player.options.shuffle)
            case .repeat: try await engine.setRepeat(PlayerCommands.nextRepeat(after: player.options.repeat))
            case .playlists, .queue: break
            }
        }
    }

    public func finishSetup() async {
        let action = SetupFinish.action(for: state.player)
        mutate { $0.setupDone = true }
        switch action {
        case .resume: await run { try await engine.play(context: nil, startAt: nil) }
        case .openPlaylists: open(.playlists)
        }
    }

    public func scroll(deltaY: Double) async {
        guard state.acceptsPlaybackCommands else { return }
        switch VolumeGesture.scroll(deltaY: deltaY, player: state.player) {
        case .setVolume(let volume):
            mutate { $0.player.apply(.volumeChanged(volume)) }
            volumeShownUntil = clock() + Self.volumeGaugeDuration
            onVolume(volume)
            await run { try await engine.setVolume(volume) }
        case .message(let text):
            // Only another device's playback explains the volume; a stopped or signed-out player just ignores it.
            guard state.mode == .remote else { return }
            let now = clock()
            if let told = remoteVolumeToldAt, now - told < Self.remoteVolumeToastInterval { return }
            remoteVolumeToldAt = now
            show(text)
        }
    }

    public func listenHere() async {
        guard state.acceptsPlaybackCommands else { return }
        await run { try await engine.activate() }
    }

    /// A queue row: a track added by hand plays alone; one from the playlist or album plays it from there.
    public func play(_ entry: QueueEntry) async {
        guard state.acceptsPlaybackCommands else { return }
        let context = state.player.context?.uri
        await run {
            guard entry.source == .context, let context else {
                return try await engine.play(context: entry.item.uri, startAt: nil)
            }
            do { try await engine.play(context: context, fromTrack: entry.item.uri) }
            // Starting inside a list goes through the Spotify account; without it, the track still plays alone.
            catch AuthError.signedOut { try await engine.play(context: entry.item.uri, startAt: nil) }
        }
    }

    public func play(context: SpotifyURI, index: Int?) async {
        guard state.acceptsPlaybackCommands else { return }
        await run { try await engine.play(context: context, startAt: index) }
    }

    public func seek(fraction: Double) async {
        guard state.acceptsPlaybackCommands, controls.canSeek, let duration = state.player.item?.durationMs else { return }
        let target = Int((Double(duration) * min(1, max(0, fraction))).rounded())
        await run { try await engine.seek(to: target) }
    }

    public func addToQueue(uri: SpotifyURI, name: String) async {
        guard state.acceptsPlaybackCommands else { return }
        await run {
            try await engine.addToQueue(uri)
            show(Toast.addedToQueue(name))
        }
    }

    /// The current time for the playback position. Reading it subscribes to the tick, so the progress
    /// ring and bar move on their own instead of waiting for something else to redraw them.
    public var nowMs: Int {
        _ = ticks
        return Int(Date().timeIntervalSince1970 * 1000)
    }

    private func toggle(_ target: Panel) {
        panel == target ? closePanel() : open(target)
    }

    /// The one place panels change. States that show a message keep the island at hover size with no
    /// panel, except « Rien en lecture », whose message leads to the playlists.
    private func setPanel(_ target: Panel?, back: Panel?) {
        guard target == nil || panelsAllowed else { return }
        panel = target
        backTarget = target == nil ? nil : back
        if let target, Self.isPlaylists(target) { lastPlaylists = (target, backTarget) }
    }

    private var panelsAllowed: Bool {
        IslandMessage(mode: state.mode) == nil || state.mode == .idle
    }

    private static func isPlaylists(_ panel: Panel) -> Bool {
        switch panel {
        case .playlists, .playlist: true
        default: false
        }
    }

    private func mutate(_ change: (inout AppState) -> Void) {
        let before = state.mode
        change(&state)
        flash.modeChanged(from: before, to: state.mode, at: clock())
        if let track = newTrack() { flash.announce(track, at: clock()) }
        if !panelsAllowed { panel = nil; backTarget = nil }
    }

    /// A track other than the one last heard is announced on the collapsed island, unless it is an ad or the island
    /// is open and already shows it. A track loading after a message state is not heard until it plays.
    private func newTrack() -> TrackAnnouncement? {
        let mode = state.mode
        guard mode != .configuration, IslandMessage(mode: mode) == nil, let item = state.player.item else {
            heardURI = nil
            return nil
        }
        guard let heard = heardURI else {
            if mode != .buffering { heardURI = item.uri }
            return nil
        }
        guard item.uri != heard else { return nil }
        heardURI = item.uri
        guard item.kind != .ad, !hovering, panel == nil else { return nil }
        return TrackAnnouncement(title: item.name, subtitle: item.creators.map(\.name).joined(separator: ", "))
    }

    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
        } catch let error as WebAPIError {
            show(error.message)
        } catch let error as AuthError {
            show(error.message)
        } catch {
            show(Self.commandRefused)
        }
    }
}
