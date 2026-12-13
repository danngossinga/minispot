import AppKit
import MinispotCore
import SwiftUI

// Geometry and colours come from the approved prototype, drawn under a 30 pt notch.
// Every vertical position adds `dy`, the extra height of this Mac's notch.

extension Animation {
    static let island = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.34)
}

enum Palette {
    /// The island's grey text, tinted with the cover's hue like the light accent.
    @MainActor static var muted: Color { AppController.shared?.mutedColor ?? baseMuted }
    static let baseMuted = Color(red: 0x9e / 255, green: 0x9f / 255, blue: 0xb3 / 255)
    static let grey = Color(red: 0x8d / 255, green: 0x8e / 255, blue: 0xa0 / 255)
    static let amber = Color(red: 1, green: 0xb3 / 255, blue: 0x40 / 255)
    static let red = Color(red: 1, green: 0x5a / 255, blue: 0x4f / 255)
    static let track = Color(red: 0x26 / 255, green: 0x26 / 255, blue: 0x2c / 255)
    static let well = Color(red: 0x2a / 255, green: 0x2a / 255, blue: 0x30 / 255)
    static let glyphBox = Color(red: 0x1c / 255, green: 0x1c / 255, blue: 0x22 / 255)
    static let pressed = Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x1a / 255)
    static let card = Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x1b / 255)
    static let soft = Color(red: 0xb4 / 255, green: 0xb5 / 255, blue: 0xc0 / 255)
    static let divider = Color(red: 0x1c / 255, green: 0x1c / 255, blue: 0x22 / 255)
    static let rowHover = Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x14 / 255)
}

private struct IslandShapesKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var islandShapes: Namespace.ID? {
        get { self[IslandShapesKey.self] }
        set { self[IslandShapesKey.self] = newValue }
    }
}

/// Ties a piece (the cover, the bars) across the island's shapes so it slides and grows from one to the next
/// instead of fading out and back in.
private struct IslandMatched: ViewModifier {
    let id: String
    @Environment(\.islandShapes) private var shapes
    func body(content: Content) -> some View {
        if let shapes { content.matchedGeometryEffect(id: id, in: shapes) } else { content }
    }
}

extension View {
    func islandMatched(_ id: String) -> some View { modifier(IslandMatched(id: id)) }

    /// Places a view at a prototype position: x from the left, y from the top.
    func at(_ x: CGFloat, _ y: CGFloat) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, x).padding(.top, y)
    }

    /// Places a view at a prototype position measured from the right edge.
    func atRight(_ right: CGFloat, _ y: CGFloat) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.trailing, right).padding(.top, y)
    }
}

struct IslandRoot: View {
    let controller: AppController
    @Namespace private var shapes
    private var island: IslandModel { controller.island }

    var body: some View {
        let layout = island.layout
        // The ears meet the screen's top edge like the notch's own shoulders. In a full-screen app they fall
        // inside the black strip around the notch and vanish, so they stay drawn: nothing pops in on a space switch.
        let outline = IslandOutline(ear: IslandOutline.earRadius, earTop: 0, bottomRadius: layout.radius)
        VStack(spacing: 8) {
            // The content is laid out in the island's own width; the outline, ears included, is drawn
            // behind it and must not widen that layout.
            ZStack(alignment: .top) {
                content(layout.shape)
                    .transition(.opacity.combined(with: .offset(y: 5)))
                    .id(contentKey(layout.shape))
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .top)
            .background {
                outline.fill(Color.black)
                    .frame(width: layout.size.width + 2 * outline.ear, height: layout.size.height)
            }
            .mask {
                outline.frame(width: layout.size.width + 2 * outline.ear, height: layout.size.height)
            }
            .background {
                // The prototype's 0 14 24 -10 shadow: soft, below the island, not around it.
                outline.fill(Color.black)
                    .frame(width: layout.size.width + 2 * outline.ear, height: layout.size.height)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 9)
            }
            .environment(\.islandShapes, shapes)
            .animation(.island, value: layout)
            .environment(\.colorScheme, .dark)

            if let toast = island.toast {
                Text(toast)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 20 / 255, green: 20 / 255, blue: 24 / 255).opacity(0.92)))
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: island.toast)
        .frame(width: IslandWindow.canvas.width, height: IslandWindow.canvas.height, alignment: .top)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(island.tickInterval))
                island.tick()
            }
        }
    }

    private func contentKey(_ shape: IslandShape) -> String {
        switch shape {
        case .collapsed, .announce: "collapsed"
        case .ear: "ear"
        case .flash: "flash"
        case .hover: "hover"
        case .expanded: "expanded"
        case .setup: "setup"
        }
    }

    private static func announcement(in shape: IslandShape) -> TrackAnnouncement? {
        if case .announce(let track) = shape { return track }
        return nil
    }

    @ViewBuilder
    private func content(_ shape: IslandShape) -> some View {
        switch shape {
        // One branch for both, so the ring, the cover and the bars stay put while the new track drops below them.
        case .collapsed, .announce: CollapsedView(controller: controller, announcement: Self.announcement(in: shape))
        case .ear: EarView(controller: controller)
        case .flash(let word): FlashView(controller: controller, word: word)
        case .hover: HoverView(controller: controller)
        case .setup: WizardView(controller: controller)
        case .expanded: ExpandedView(controller: controller)
        }
    }
}

extension AppController {
    var dy: CGFloat { CGFloat(max(0, island.notchHeight - IslandLayout.collapsedHeight)) }
    private var playingAd: Bool { island.state.mode == .ad }
    /// The accent drawn from the cover; an ad has no cover worth drawing from, so it stays a light grey.
    var accentColor: Color { playingAd ? Color(red: 0xd4 / 255, green: 0xd4 / 255, blue: 0xdc / 255) : Color(nsColor: accent) }
    /// The accent for text (the title playing in a list): the same hue, lighter.
    var accentText: Color { playingAd ? Color(red: 0xe4 / 255, green: 0xe4 / 255, blue: 0xea / 255) : Self.hsl(accent, saturation: 0.85, lightness: 0.74) }
    /// The grey text: tinted by the cover once something plays, the plain grey before (setup, nothing yet).
    var mutedColor: Color {
        if playingAd { return Color(red: 0xa4 / 255, green: 0xa4 / 255, blue: 0xae / 255) }
        if island.state.mode == .configuration || island.state.player.item == nil { return Palette.baseMuted }
        return Self.hsl(accent, saturation: 0.12, lightness: 0.66)
    }

    /// A colour of the accent's hue at the given HSL saturation and lightness.
    static func hsl(_ color: NSColor, saturation: CGFloat, lightness: CGFloat) -> Color {
        let hue = color.usingColorSpace(.deviceRGB)?.hueComponent ?? 0
        let value = lightness + saturation * min(lightness, 1 - lightness)
        let hsbSaturation = value == 0 ? 0 : 2 * (1 - lightness / value)
        return Color(hue: hue, saturation: hsbSaturation, brightness: value)
    }
}

// MARK: - Collapsed shapes

/// 257 × 30 under a 185 pt notch (36 pt each side): round cover inside its progress ring on the left wing, equalizer on the right wing. When Soloist
/// has stopped or expired, a tile with the state's glyph takes the cover's place, with no ring and no bars; on
/// another device, a small amber phone takes the bars' place.
struct CollapsedView: View {
    let controller: AppController
    var announcement: TrackAnnouncement?
    var body: some View {
        let island = controller.island
        let dy = controller.dy
        let message = IslandMessage(mode: island.state.mode)
        ZStack {
            if let message {
                GlyphBox(glyph: message.glyph, color: .white, size: 17).at(14, 6.5 + dy)
            } else {
                ProgressRing(controller: controller).frame(width: 23, height: 23).at(11, 3.5 + dy)
                Cover(url: island.state.player.item?.coverURL, size: 17, kind: island.state.player.item?.kind, radius: 8.5)
                    .islandMatched("cover").at(14, 6.5 + dy)
            }
            if let volume = island.volumeGauge {
                VolumeGauge(volume: volume, showsNumber: false, compact: true).transition(.opacity).atRight(11, 7 + dy)
            } else if island.state.mode == .remote {
                Image(systemName: "iphone").font(.system(size: 14)).foregroundStyle(Palette.amber).atRight(11, 8 + dy)
            } else if message == nil {
                EqualizerFor(controller: controller).islandMatched("equalizer").atRight(11, 8 + dy)
            }
            if let announcement {
                AnnouncementText(track: announcement).id(announcement).at(14, 33 + dy).padding(.trailing, 14)
            }
        }
        .animation(.easeOut(duration: 0.15), value: island.volumeGauge == nil)
    }
}

/// The new track under the strip: its title in white over its artist in grey, shown once the island has started
/// to drop.
private struct AnnouncementText: View {
    let track: TrackAnnouncement
    @State private var shown = false
    var body: some View {
        VStack(spacing: 1) {
            Text(track.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Text(track.subtitle).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
        }
        .lineLimit(1).truncationMode(.tail)
        .frame(maxWidth: .infinity)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.2).delay(0.12)) { shown = true } }
    }
}

/// Nothing playing or not connected: a 220 pt island with a grey glyph left of the notch.
struct EarView: View {
    let controller: AppController
    var body: some View {
        Image(systemName: IslandMessage(mode: controller.island.state.mode)?.glyph ?? "music.note")
            .font(.system(size: 13))
            .foregroundStyle(Palette.grey)
            .frame(width: 18, height: 18)
            .at(7, 6 + controller.dy)
    }
}

/// The passing message: the island widens for 2.5 s to show the new state's word on the right wing.
struct FlashView: View {
    let controller: AppController
    let word: String
    var body: some View {
        let island = controller.island
        let dy = controller.dy
        ZStack {
            if let message = IslandMessage(mode: island.state.mode) {
                GlyphBox(glyph: message.glyph, color: .white, size: 17).at(14, 6.5 + dy)
            } else {
                ProgressRing(controller: controller).frame(width: 23, height: 23).at(11, 3.5 + dy)
                Cover(url: island.state.player.item?.coverURL, size: 17, kind: island.state.player.item?.kind, radius: 8.5).at(14, 6.5 + dy)
            }
            FlashWord(word: word).atRight(12, 7 + dy)
        }
    }
}

/// The passing message's word appears once the island has started to widen.
private struct FlashWord: View {
    let word: String
    @State private var shown = false
    var body: some View {
        Text(word).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(.easeOut(duration: 0.2).delay(0.18)) { shown = true } }
            .id(word)
    }
}

struct ExpiryBadgeView: View {
    let text: String
    let days: Int
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.down.circle.fill").font(.system(size: 11))
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Color(red: 1, green: 0xc7 / 255, blue: 0x6b / 255))
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(Color(red: 0x3a / 255, green: 0x2a / 255, blue: 0x08 / 255)))
        .help(ExpiryBadge.tooltip(daysLeft: days) + ". Cliquer pour le mettre à jour.")
    }
}

// MARK: - Hover

/// 336 × 168: the player, or the state's message with its action.
struct HoverView: View {
    let controller: AppController
    var body: some View {
        let message = controller.island.message
        ZStack {
            if let message {
                MessageLayer(controller: controller, message: message)
            } else {
                PlayerLayer(controller: controller)
            }
        }
        .id(message?.title ?? "player")
        .transition(.opacity.combined(with: .offset(y: 5)))
        .animation(.easeOut(duration: 0.25), value: message?.title)
    }
}

struct MessageLayer: View {
    let controller: AppController
    let message: IslandMessage
    var body: some View {
        let dy = controller.dy
        ZStack {
            GlyphBox(glyph: message.glyph, color: .white).islandMatched("cover").at(25, 44 + dy)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Text(message.text).font(.system(size: 12)).foregroundStyle(Palette.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(.trailing, 25)
            .at(76, 45 + dy)
            Group {
                if let action = message.action {
                    Button(action.label) { controller.perform(action) }.buttonStyle(PillButtonStyle(fill: .white))
                } else {
                    WaitingLabel(text: "En attente de Spotify…", accent: controller.accentColor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.horizontal, 25).padding(.bottom, 16)
            ExpirySlot(controller: controller)
        }
    }
}

/// The player block the hover and expanded shapes share: cover, title, « artist · context »,
/// progress and controls, at the prototype's positions.
struct PlayerLayer: View {
    let controller: AppController
    var body: some View {
        let island = controller.island
        let player = island.state.player
        let controls = island.controls
        let dy = controller.dy
        ZStack {
            Cover(url: player.item?.coverURL, size: 39, kind: player.item?.kind, radius: 8).islandMatched("cover").at(25, 44 + dy)
            // Title and what sits at its right share one row: the right-hand piece keeps its size and the
            // title and « artist · context » lines truncate first, so a wide pill never covers the text.
            HStack(alignment: .top, spacing: 10) {
                TitleBlock(controller: controller).frame(maxWidth: .infinity, alignment: .leading)
                if controls.listenHere {
                    Button("Écouter ici") { Task { await island.listenHere() } }
                        .buttonStyle(HereButtonStyle())
                        .help("Faire jouer la musique sur ce Mac")
                        .fixedSize()
                        .padding(.top, 3)
                } else {
                    EqualizerFor(controller: controller).islandMatched("equalizer").padding(.top, 10)
                }
            }
            .padding(.trailing, 25)
            .at(76, 47 + dy)
            if !controls.listenHere, let volume = island.volumeGauge {
                VolumeGauge(volume: volume, showsNumber: true).transition(.opacity).atRight(25, 8 + dy)
            }
            ProgressRow(controller: controller).padding(.trailing, 25).at(25, 96 + dy)
            ControlRow(controller: controller, controls: controls).padding(.trailing, 25).at(25, 116 + dy)
            if !controls.listenHere { ExpirySlot(controller: controller) }
        }
        .animation(.easeOut(duration: 0.15), value: island.volumeGauge == nil)
    }
}

/// The amber « 5 j » pill at the top right of the open island, which retries the update.
private struct ExpirySlot: View {
    let controller: AppController
    var body: some View {
        if let badge = controller.island.expiryBadge {
            Button { controller.retryUpdate() } label: {
                ExpiryBadgeView(text: badge, days: controller.island.daysLeft ?? 0)
            }
            .buttonStyle(.plain)
            .atRight(12, 5 + controller.dy)
        }
    }
}

private struct TitleBlock: View {
    let controller: AppController
    var body: some View {
        let island = controller.island
        let player = island.state.player
        let controls = island.controls
        let episode = player.item?.kind == .episode
        VStack(alignment: .leading, spacing: 1) {
            if episode {
                HoverMarquee(text: controls.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            } else {
                LinkText(text: controls.title, help: "Voir l’album") { openAlbum(player) }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            }
            SubtitleRow {
                if controls.explicitBadge { ExplicitBadge() }
                if episode {
                    HoverMarquee(text: "\(controls.artist) · Balado").subtitlePart(.context)
                } else {
                    LinkText(text: controls.artist, help: "Voir les sorties de l’artiste") { openArtist(player) }
                        .subtitlePart(.artist)
                    if let tag = controls.remoteTag {
                        Text("·")
                        HStack(spacing: 3) {
                            Image(systemName: "iphone").font(.system(size: 11))
                            Text(tag)
                        }
                        .foregroundStyle(Palette.amber).lineLimit(1).fixedSize()
                    } else if let context = controls.context {
                        Text("·")
                        LinkText(text: context, help: contextHelp(player)) { openContext(player) }
                            .subtitlePart(.context)
                    }
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.muted)
        }
    }

    private func contextHelp(_ player: PlayerState) -> String {
        guard let context = player.context else { return "" }
        return switch context.kind {
        case .album: "Lecture depuis l’album \(context.name)"
        case .playlist: "Lecture depuis la playlist \(context.name)"
        case .artist: "Lecture depuis l’artiste \(context.name)"
        default: ""
        }
    }

    private func openAlbum(_ player: PlayerState) {
        guard let uri = player.item?.parentURI, player.item?.kind == .track else { return }
        controller.island.open(.album(uri: uri, name: player.item?.parentName ?? "", imageURL: player.item?.coverURL))
    }

    private func openArtist(_ player: PlayerState) {
        guard let artist = player.item?.creators.first, let uri = artist.uri, player.item?.kind == .track else { return }
        controller.island.openArtist(uri: uri, name: artist.name)
    }

    private func openContext(_ player: PlayerState) {
        guard let context = player.context else { return }
        switch context.kind {
        case .playlist:
            let id = String(context.uri.split(separator: ":").last ?? "")
            controller.island.open(.playlist(Playlist(id: id, uri: context.uri, name: context.name, imageURL: context.coverURL)))
        case .album:
            controller.island.open(.album(uri: context.uri, name: context.name, imageURL: context.coverURL))
        case .artist:
            controller.island.open(.artist(uri: context.uri, name: context.name))
        default:
            break
        }
    }
}

/// A link in the player: plain text that underlines under the pointer, and scrolls to show its end when it
/// is too long for its place.
struct LinkText: View {
    let text: String
    let help: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            MarqueeText(text: text, active: hovering, underline: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// One line of text that truncates like any other; under the pointer, if it is cut, it slides left to its end
/// and back, at 30 pt a second, until the pointer leaves.
struct MarqueeText: View {
    let text: String
    let active: Bool
    var underline = false
    @State private var fullWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    static let speed: CGFloat = 30

    private var overflow: CGFloat { max(0, fullWidth - boxWidth) }
    private var scrolling: Bool { active && overflow > 1 }

    var body: some View {
        // The hidden copy gives the place a truncated line would take; the visible one sits on top of it.
        Text(text).underline(underline).lineLimit(1).opacity(0)
            .overlay(alignment: .leading) {
                if scrolling {
                    Text(text).underline(underline).lineLimit(1).fixedSize().offset(x: offset)
                } else {
                    Text(text).underline(underline).lineLimit(1)
                }
            }
            .clipped()
            .background(alignment: .leading) {
                Text(text).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .onChange(of: scrolling) { slide() }
    }

    private func slide() {
        if scrolling {
            offset = 0
            withAnimation(.linear(duration: Double(overflow / Self.speed)).delay(0.4).repeatForever(autoreverses: true)) {
                offset = -overflow
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { offset = 0 }
        }
    }
}

/// Plain text that scrolls the same way under the pointer: an episode's title, which opens nothing.
struct HoverMarquee: View {
    let text: String
    @State private var hovering = false
    var body: some View {
        MarqueeText(text: text, active: hovering).onHover { hovering = $0 }
    }
}

/// « E · artist · context » under the title: the artist takes what it needs up to 60 % of the row, and the
/// context gets the rest.
struct SubtitleRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        SubtitleLayout { content }
    }
}

enum SubtitlePart: LayoutValueKey {
    static let defaultValue: Kind = .fixed
    enum Kind { case fixed, artist, context }
}

extension View {
    func subtitlePart(_ kind: SubtitlePart.Kind) -> some View { layoutValue(key: SubtitlePart.self, value: kind) }
}

/// Lays the subtitle out like the prototype's flex row: fixed pieces (badge, dots, remote tag) at their size,
/// the artist up to 60 % of the width, the context in what is left; both truncate.
struct SubtitleLayout: Layout {
    let spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = self.widths(proposal.width, subviews)
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        let total = widths.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1))
        return CGSize(width: proposal.width ?? total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(bounds.width, subviews)) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func widths(_ available: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard let available else { return ideal }
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        let fixed = zip(subviews, ideal).filter { $0.0[SubtitlePart.self] == .fixed }.map(\.1).reduce(0, +)
        var room = max(0, available - gaps - fixed)
        var widths = ideal
        if let artist = subviews.firstIndex(where: { $0[SubtitlePart.self] == .artist }) {
            widths[artist] = min(ideal[artist], room, available * 0.6)
            room -= widths[artist]
        }
        if let context = subviews.firstIndex(where: { $0[SubtitlePart.self] == .context }) {
            widths[context] = min(ideal[context], max(0, room))
        }
        return widths
    }
}

struct ExplicitBadge: View {
    var body: some View {
        Text("E").font(.system(size: 9, weight: .bold)).foregroundStyle(.black)
            .frame(width: 13, height: 13)
            .background(RoundedRectangle(cornerRadius: 2).fill(Palette.grey))
            .help("Contenu explicite")
    }
}

/// « 1:02 ━━━━━━━ -2:31 »: elapsed, the bar, and the time left. Pressing or dragging on the bar moves the
/// playback there: the bar thickens from 3 to 5 pt under the pointer, the fill and both times follow the pointer,
/// and the seek is sent on release. The dragged position stays shown until Soloist reports the new one.
private struct ProgressRow: View {
    let controller: AppController
    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        let island = controller.island
        let player = island.state.player
        let canSeek = island.controls.canSeek
        let duration = Double(player.item?.durationMs ?? 0)
        let playing = min(Double(player.position(atMs: island.nowMs)), duration)
        let position = dragFraction.map { $0 * duration } ?? playing
        let fraction = duration > 0 ? position / duration : 0
        HStack(spacing: 8) {
            Text(Self.time(position))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track)
                    if island.state.mode == .buffering && dragFraction == nil {
                        LoadingBar(color: controller.accentColor)
                    } else {
                        Capsule().fill(controller.accentColor).frame(width: geometry.size.width * fraction)
                    }
                }
                .frame(height: canSeek && (hovering || dragFraction != nil) ? 5 : 3)
                .animation(.easeOut(duration: 0.12), value: hovering || dragFraction != nil)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard canSeek, geometry.size.width > 0 else { return }
                        dragFraction = min(1, max(0, drag.location.x / geometry.size.width))
                    }
                    .onEnded { _ in
                        guard let target = dragFraction else { return }
                        Task { await island.seek(fraction: target) }
                    })
            }
            .frame(height: 15)
            .opacity(canSeek ? 1 : 0.45)
            Text("-" + Self.time(max(0, duration - position)))
        }
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(Palette.muted)
        .onChange(of: player.anchor) { dragFraction = nil }
    }

    static func time(_ ms: Double) -> String {
        let seconds = Int(ms / 1000)
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}

/// Playlists at the far left, File d'attente at the far right, the transport centred with 18 pt gaps.
struct ControlRow: View {
    let controller: AppController
    let controls: PlayerControls
    var body: some View {
        let island = controller.island
        ZStack {
            HStack(spacing: 18) {
                ForEach(controls.buttons.filter { $0.kind != .playlists && $0.kind != .queue }, id: \.kind) { button in
                    control(button)
                }
            }
            .frame(height: 36)
            .frame(maxWidth: .infinity)
            HStack {
                if let playlists = controls.buttons.first(where: { $0.kind == .playlists }) {
                    PanelToggle(symbol: "music.note.list", label: "Playlists", pressed: island.playlistsOpen,
                                accent: controller.accentColor) { Task { await island.tap(playlists.kind) } }
                }
                Spacer()
                if let queue = controls.buttons.first(where: { $0.kind == .queue }) {
                    PanelToggle(symbol: "list.bullet", label: "File d’attente", pressed: island.panel == .queue,
                                accent: controller.accentColor) { Task { await island.tap(queue.kind) } }
                }
            }
            .padding(.top, 4)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(height: 36)
    }

    private func control(_ button: ControlButton) -> some View {
        let player = controller.island.state.player
        return Button { Task { await controller.island.tap(button.kind) } } label: {
            icon(button, player: player).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!button.enabled)
        .opacity(button.enabled ? 1 : 0.3)
        .help([.previous, .playPause, .next].contains(button.kind) ? "" : label(button.kind, player: player))
        .accessibilityLabel(label(button.kind, player: player))
    }

    @ViewBuilder
    private func icon(_ button: ControlButton, player: PlayerState) -> some View {
        let accent = controller.accentColor
        switch button.kind {
        case .shuffle:
            Image(systemName: "shuffle").font(.system(size: 15)).foregroundStyle(player.options.shuffle ? accent : Palette.muted)
        case .repeat:
            Image(systemName: player.options.repeat == .track ? "repeat.1" : "repeat").font(.system(size: 15))
                .foregroundStyle(player.options.repeat == .off ? Palette.muted : accent)
        case .previous: Image(systemName: "backward.fill").font(.system(size: 17)).foregroundStyle(.white)
        case .next: Image(systemName: "forward.fill").font(.system(size: 17)).foregroundStyle(.white)
        case .back15: Image(systemName: "gobackward.15").font(.system(size: 17)).foregroundStyle(.white)
        case .forward15: Image(systemName: "goforward.15").font(.system(size: 17)).foregroundStyle(.white)
        case .playPause:
            Image(systemName: player.status == .playing || player.status == .buffering ? "pause.fill" : "play.fill")
                .font(.system(size: 24)).foregroundStyle(.white)
        case .playlists, .queue: EmptyView()
        }
    }

    private func label(_ kind: MinispotCore.ControlKind, player: PlayerState) -> String {
        switch kind {
        case .shuffle: "Aléatoire"
        case .previous: "Précédent"
        case .next: "Suivant"
        case .back15: "Reculer de 15 secondes"
        case .forward15: "Avancer de 15 secondes"
        case .playPause: player.status == .playing ? "Pause" : "Lecture"
        case .repeat: player.options.repeat == .track ? "Répéter le titre" : player.options.repeat == .context ? "Répéter la liste" : "Répéter"
        case .playlists: "Playlists"
        case .queue: "File d’attente"
        }
    }
}

private struct PanelToggle: View {
    let symbol: String
    let label: String
    let pressed: Bool
    let accent: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14))
                .foregroundStyle(pressed ? accent : Palette.muted)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(pressed ? Palette.pressed : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

// MARK: - Pieces

struct Cover: View {
    let url: String?
    let size: CGFloat
    let kind: EntityKind?
    var radius: CGFloat = 6
    var body: some View {
        Group {
            if kind == .ad {
                GlyphBox(glyph: "megaphone.fill", color: Color(red: 0xd4 / 255, green: 0xd4 / 255, blue: 0xdc / 255), size: size,
                         background: Palette.well, scale: 0.5)
            } else if let url, let link = URL(string: url) {
                AsyncImage(url: link) { image in image.resizable().scaledToFill() } placeholder: { Palette.glyphBox }
            } else {
                GlyphBox(glyph: "music.note", color: Palette.grey, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

/// A state's glyph in the cover's place, at 52 % of the box.
struct GlyphBox: View {
    let glyph: String
    let color: Color
    var size: CGFloat = 39
    var background = Palette.glyphBox
    var scale: CGFloat = 0.52
    var body: some View {
        GeometryReader { geometry in
            Image(systemName: glyph)
                .font(.system(size: geometry.size.width * scale * 0.8))
                .foregroundStyle(color)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background(background)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// The collapsed island's progress: a 20 pt circle, 1.85 pt thick, in the accent whatever the state; while
/// loading, a quarter arc spins once a second instead.
struct ProgressRing: View {
    let controller: AppController
    var body: some View {
        let island = controller.island
        let player = island.state.player
        let duration = Double(player.item?.durationMs ?? 0)
        let fraction = duration > 0 ? min(1, Double(player.position(atMs: island.nowMs)) / duration) : 0
        Group {
            if island.state.mode == .buffering {
                Spinner(diameter: 20, lineWidth: 1.85, color: controller.accentColor, period: 1)
            } else {
                ZStack {
                    Circle().stroke(Palette.well, lineWidth: 1.85)
                    Circle().trim(from: 0, to: fraction).stroke(controller.accentColor, style: StrokeStyle(lineWidth: 1.85, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(1.5)
            }
        }
        .frame(width: 23, height: 23)
    }
}

/// While loading, the expanded bar shows an accent band a third of its width sliding across it, once every
/// 1.2 s, run by Core Animation like the spinner.
struct LoadingBar: NSViewRepresentable {
    let color: Color

    func makeNSView(context: Context) -> LoadingBarView { LoadingBarView() }
    func updateNSView(_ view: LoadingBarView, context: Context) { view.band.backgroundColor = NSColor(color).cgColor }
}

final class LoadingBarView: NSView {
    let band = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(band)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        let width = bounds.width / 3
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.height / 2
        band.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        band.cornerRadius = bounds.height / 2
        CATransaction.commit()
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = -width / 2
        slide.toValue = bounds.width + width / 2
        slide.duration = 1.2
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        slide.repeatCount = .infinity
        slide.isRemovedOnCompletion = false
        band.add(slide, forKey: "slide")
    }
}

/// A turning quarter arc over a dark track, run by Core Animation so it costs nothing between frames.
struct Spinner: NSViewRepresentable {
    var diameter: CGFloat = 14
    var lineWidth: CGFloat = 2
    let color: Color
    var period: Double = 0.7

    func makeNSView(context: Context) -> SpinnerLayerView { SpinnerLayerView(diameter: diameter, lineWidth: lineWidth, period: period) }
    func updateNSView(_ view: SpinnerLayerView, context: Context) { view.arc.strokeColor = NSColor(color).cgColor }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SpinnerLayerView, context: Context) -> CGSize? {
        CGSize(width: diameter, height: diameter)
    }
}

final class SpinnerLayerView: NSView {
    let arc = CAShapeLayer()

    init(diameter: CGFloat, lineWidth: CGFloat, period: Double) {
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        wantsLayer = true
        let box = CGRect(x: 0, y: 0, width: diameter, height: diameter).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let track = CAShapeLayer()
        track.path = CGPath(ellipseIn: box, transform: nil)
        track.fillColor = nil
        track.strokeColor = NSColor(Palette.well).cgColor
        track.lineWidth = lineWidth
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: box, transform: nil)
        arc.fillColor = nil
        arc.lineWidth = lineWidth
        arc.lineCap = .round
        arc.strokeEnd = 0.25
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = period
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        arc.add(turn, forKey: "turn")
        layer?.addSublayer(track)
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

struct EqualizerFor: View {
    let controller: AppController
    var body: some View {
        let mode = controller.island.state.mode
        Equalizer(active: mode == .playing || mode == .episode || mode == .ad, wave: mode == .buffering,
                  color: controller.accentColor)
    }
}

/// Five 3 pt bars, 2 pt apart, 14 pt tall: they dance while playing, ripple grey while loading, rest low when paused.
/// The bars are Core Animation layers: the window server runs their motion, so the island is not redrawn 30 times
/// a second for them.
struct Equalizer: NSViewRepresentable {
    let active: Bool
    let wave: Bool
    let color: Color

    func makeNSView(context: Context) -> EqualizerBars { EqualizerBars() }

    func updateNSView(_ bars: EqualizerBars, context: Context) {
        bars.show(wave ? .wave : active ? .dance : .rest, color: NSColor(color))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EqualizerBars, context: Context) -> CGSize? {
        EqualizerBars.size
    }
}

final class EqualizerBars: NSView {
    enum Motion { case dance, wave, rest }
    static let size = CGSize(width: 23, height: 14)
    private static let periods: [Double] = [0.9, 1.05, 0.8, 0.95, 0.85]
    private static let offsets: [Double] = [0.2, 0.6, 0.35, 0.1, 0.5]
    private var bars: [CALayer] = []
    private var motion: Motion?

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        for index in 0..<5 {
            let bar = CALayer()
            bar.frame = CGRect(x: CGFloat(index) * 5, y: 0, width: 3, height: 14)
            bar.cornerRadius = 1.5
            layer?.addSublayer(bar)
            bars.append(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { Self.size }

    func show(_ motion: Motion, color: NSColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for bar in bars { bar.backgroundColor = color.cgColor }
        guard motion != self.motion else { return }
        self.motion = motion
        for (index, bar) in bars.enumerated() {
            let height = (bar.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? 1
            bar.removeAnimation(forKey: "motion")
            switch motion {
            case .rest:
                bar.transform = CATransform3DMakeScale(1, 0.2, 1)
                let settle = CABasicAnimation(keyPath: "transform.scale.y")
                settle.fromValue = height
                settle.toValue = 0.2
                settle.duration = 0.3
                settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.add(settle, forKey: "settle")
            case .dance:
                bar.transform = CATransform3DIdentity
                bar.add(Self.bounce(period: Self.periods[index], offset: Self.offsets[index]), forKey: "motion")
            case .wave:
                bar.transform = CATransform3DIdentity
                bar.add(Self.bounce(period: 1, offset: 1 - Double(index) * 0.12), forKey: "motion")
            }
        }
    }

    /// One bar's height over a period: 0.3 + 0.7 × |sin(π t / period)|, started `offset` seconds into its cycle.
    private static func bounce(period: Double, offset: Double) -> CAKeyframeAnimation {
        let steps = 24
        let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
        animation.values = (0...steps).map { 0.3 + 0.7 * abs(sin(Double($0) / Double(steps) * .pi)) }
        animation.calculationMode = .cubic
        animation.duration = period
        animation.timeOffset = offset
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }
}

/// The volume shown while scrolling: a speaker, a 28 pt white bar, and the percentage when open. On the collapsed
/// island the bar alone takes the bars' 23 pt, since the speaker would fall under the notch.
struct VolumeGauge: View {
    let volume: Int
    let showsNumber: Bool
    var compact = false
    var body: some View {
        let bar: CGFloat = compact ? 23 : 28
        HStack(spacing: 5) {
            if !compact {
                Image(systemName: volume == 0 ? "speaker.slash.fill" : volume < 40 ? "speaker.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10)).foregroundStyle(.white)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.well)
                Capsule().fill(Color.white).frame(width: bar * CGFloat(volume) / 100)
            }
            .frame(width: bar, height: 4)
            if showsNumber {
                Text("\(volume)").font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.muted)
                    .frame(minWidth: 16, alignment: .trailing)
            }
        }
        .padding(.horizontal, compact ? 0 : 2)
        .frame(height: 16)
    }
}

struct WaitingLabel: View {
    let text: String
    let accent: Color
    var body: some View {
        HStack(spacing: 8) {
            Spinner(color: accent)
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        .frame(height: 34)
    }
}

/// The prototype's call to action: a 34 pt pill, black text on white (messages, setup) or on the accent.
struct PillButtonStyle: ButtonStyle {
    let fill: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Capsule())
    }
}

/// Kept for the panels: the same pill on the accent colour.
struct IslandButtonStyle: ButtonStyle {
    let accent: Color
    func makeBody(configuration: Configuration) -> some View {
        PillButtonStyle(fill: accent).makeBody(configuration: configuration)
    }
}

private struct HereButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 9)
            .frame(height: 20)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.75 : 1)))
    }
}

struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5))
            .foregroundStyle(Palette.soft.opacity(configuration.isPressed ? 0.6 : 1))
            .underline()
    }
}

/// The island's outline: rounded bottom corners, and concave quarter-circle « ears » where it meets
/// the screen's top edge. The ears sit outside the island's width.
struct IslandOutline: Shape {
    static let earRadius: CGFloat = 10
    var ear: CGFloat
    var earTop: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, earTop) }
        set { bottomRadius = newValue.first; earTop = newValue.second }
    }

    init(ear: CGFloat, earTop: CGFloat, bottomRadius: Double) {
        self.ear = ear
        self.earTop = earTop
        self.bottomRadius = CGFloat(bottomRadius)
    }

    func path(in rect: CGRect) -> Path {
        let left = rect.minX + ear, right = rect.maxX - ear, bottom = rect.maxY
        let radius = min(bottomRadius, (right - left) / 2, rect.height / 2)
        let joint = rect.minY + earTop
        let hasEars = bottom - radius >= joint + ear
        var path = Path()
        path.move(to: CGPoint(x: left, y: rect.minY))
        if hasEars {
            path.addLine(to: CGPoint(x: left, y: joint))
            path.addLine(to: CGPoint(x: rect.minX, y: joint))
            // Quarter circle centred one radius below the joint, outside the island.
            path.addArc(center: CGPoint(x: rect.minX, y: joint + ear), radius: ear,
                        startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        }
        path.addLine(to: CGPoint(x: left, y: bottom - radius))
        path.addArc(center: CGPoint(x: left + radius, y: bottom - radius), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        path.addLine(to: CGPoint(x: right - radius, y: bottom))
        path.addArc(center: CGPoint(x: right - radius, y: bottom - radius), radius: radius,
                    startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        if hasEars {
            path.addLine(to: CGPoint(x: right, y: joint + ear))
            path.addArc(center: CGPoint(x: rect.maxX, y: joint + ear), radius: ear,
                        startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            path.addLine(to: CGPoint(x: right, y: joint))
        }
        path.addLine(to: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
