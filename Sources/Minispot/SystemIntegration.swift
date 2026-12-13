import AppKit
import Carbon.HIToolbox
import CoreImage
import MediaPlayer
import MinispotCore

/// Feeds « À l'écoute » and receives the media keys.
@MainActor
final class NowPlaying {
    private weak var controller: AppController?
    private var artworkURL: String?
    private var artwork: MPMediaItemArtwork?

    func install(controller: AppController) {
        self.controller = controller
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.tap(.playPause) ?? .commandFailed }
        center.playCommand.addTarget { [weak self] _ in self?.tapIf(paused: true) ?? .commandFailed }
        center.pauseCommand.addTarget { [weak self] _ in self?.tapIf(paused: false) ?? .commandFailed }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.tap(.next) ?? .commandFailed }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.tap(.previous) ?? .commandFailed }
    }

    private func tap(_ kind: MinispotCore.ControlKind) -> MPRemoteCommandHandlerStatus {
        guard let island = controller?.island else { return .commandFailed }
        Task { await island.tap(kind) }
        return .success
    }

    private func tapIf(paused wantsPlay: Bool) -> MPRemoteCommandHandlerStatus {
        guard let island = controller?.island else { return .commandFailed }
        let playing = island.state.player.status == .playing
        if playing != wantsPlay { return .success }
        return tap(.playPause)
    }

    func update(from island: IslandModel) {
        let player = island.state.player
        let center = MPNowPlayingInfoCenter.default()
        guard let item = player.item, island.state.setupDone else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: PlayerControls(player: player).title,
            MPMediaItemPropertyArtist: item.creators.map(\.name).joined(separator: ", "),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(player.position(atMs: island.nowMs)) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: player.status == .playing ? 1.0 : 0.0,
        ]
        if let album = item.parentName { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = item.durationMs { info[MPMediaItemPropertyPlaybackDuration] = Double(duration) / 1000 }
        if let artwork, artworkURL == item.coverURL { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = player.status == .playing ? .playing : .paused
        if item.coverURL != artworkURL { loadArtwork(item.coverURL, island: island) }
    }

    private func loadArtwork(_ cover: String?, island: IslandModel) {
        artworkURL = cover
        artwork = nil
        guard let cover, let url = URL(string: cover) else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data),
                  artworkURL == cover else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            update(from: island)
        }
    }
}

/// Global shortcuts through Carbon hot keys, which macOS grants without Accessibility access.
@MainActor
final class HotKeys {
    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?
    fileprivate static weak var controller: AppController?
    private static let bindings: [(UInt32, MinispotCore.ControlKind)] = [
        (UInt32(kVK_Space), .playPause), (UInt32(kVK_RightArrow), .next), (UInt32(kVK_LeftArrow), .previous),
    ]

    func register(controller: AppController) {
        guard refs.isEmpty else { return }
        Self.controller = controller
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let index = Int(id.id)
            Task { @MainActor in
                guard HotKeys.bindings.indices.contains(index), let island = HotKeys.controller?.island else { return }
                await island.tap(HotKeys.bindings[index].1)
            }
            return noErr
        }, 1, &spec, nil, &handler)
        for (index, binding) in Self.bindings.enumerated() {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(binding.0, UInt32(controlKey | optionKey), EventHotKeyID(signature: OSType(0x6D6E7370), id: UInt32(index)),
                                GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
        }
    }
}

extension NSImage {
    /// The cover's average colour, lifted so it reads on the black island.
    func accentColor() -> NSColor? {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cgImage)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
              let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let average = NSColor(calibratedRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return NSColor(calibratedHue: hue, saturation: max(saturation, 0.45), brightness: max(brightness, 0.75), alpha: 1)
    }
}
