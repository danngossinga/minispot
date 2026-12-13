import MinispotCore
import SwiftUI

/// 336 × 372: the hover player on top, and the open panel from 166 pt down, under a #1c1c22 rule,
/// 16 pt from the island's sides as in the prototype.
struct ExpandedView: View {
    let controller: AppController
    var body: some View {
        let island = controller.island
        let dy = controller.dy
        let message = island.message
        ZStack {
            if let message {
                HStack(alignment: .center, spacing: 10) {
                    GlyphBox(glyph: message.glyph, color: .white)
                    Text(message.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if let action = message.action {
                        Button(action.label) { controller.perform(action) }.buttonStyle(PillButtonStyle(fill: .white))
                    }
                    Button { island.closePanel() } label: {
                        Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Palette.muted).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain).help("Fermer")
                }
                .padding(.trailing, 25)
                .at(25, 44 + dy)
            } else {
                PlayerLayer(controller: controller)
            }
            panel
                .padding(.top, 10)
                .overlay(alignment: .top) { Rectangle().fill(Palette.divider).frame(height: 1) }
                .padding(.trailing, 16).padding(.bottom, 16)
                .at(16, (message == nil ? 166 : 100) + dy)
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder private var panel: some View {
        switch controller.island.panel {
        case .playlists: PlaylistsPanel(controller: controller)
        // One view per list: opening another playlist or album starts from its own rows and scroll position.
        case .playlist(let playlist): PlaylistPanel(controller: controller, playlist: playlist).id(playlist.id)
        case .album(let uri, let name, let imageURL): AlbumPanel(controller: controller, uri: uri, name: name, imageURL: imageURL).id(uri)
        case .artist(let uri, let name): ArtistPanel(controller: controller, uri: uri, name: name)
        case .queue: QueuePanel(controller: controller)
        case nil: EmptyView()
        }
    }
}

/// A list's small grey title, « Playlists » or « File d'attente ».
private struct ListTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
    }
}

/// The 14 pt spinner a list shows while it loads.
private struct ListLoading: View {
    let controller: AppController
    var body: some View {
        Spinner(color: controller.accentColor).frame(maxWidth: .infinity, minHeight: 34)
    }
}

/// The header every opened list shares: « ‹ [cover] Name » then a « Lire » pill. When there is somewhere to
/// go back to, the whole strip (chevron, cover and name, not just the chevron) is one back button; otherwise
/// the same strip shows without the chevron. The name truncates first, so « Lire » always stays visible.
private struct ListHeader<Art: View>: View {
    let title: String
    var subtitle: String?
    let backHelp: String
    let accent: Color
    let back: (() -> Void)?
    let play: () -> Void
    @ViewBuilder let art: Art
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            if let back {
                Button(action: back) { strip(chevron: true) }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
                    .help(backHelp)
            } else {
                strip(chevron: false)
            }
            Button("Lire", action: play)
                .buttonStyle(PillButtonStyle(fill: accent))
                .fixedSize()
        }
    }

    private func strip(chevron: Bool) -> some View {
        HStack(spacing: 8) {
            if chevron {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hovering ? .white : Palette.muted)
                    .frame(width: 20, height: 28)
            }
            art
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 28)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Palette.pressed : .clear))
        .contentShape(Rectangle())
    }
}

private struct PanelNotice: View {
    let text: String
    var action: (String, () -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: 12)).foregroundStyle(Color(white: 0.7))
            if let action {
                Button(action.0, action: action.1).buttonStyle(IslandButtonStyle(accent: .green))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
    }
}

/// One line of a list (a playlist, an album, the queue): a rank or a cover, the title (in the accent when it is
/// the track playing), « E » and the artists under it, the duration on the right. Under the pointer the line
/// darkens and « + » takes the duration's place, unless Spotify forbids adding to the queue right now.
private struct ListRow: View {
    let controller: AppController
    let uri: String
    let title: String
    var subtitle: String?
    var explicit = false
    var durationMs: Int?
    var number: Int?
    var cover: (url: String?, kind: EntityKind?)?
    var coverSize: CGFloat = 30
    var addable = true
    let play: () -> Void
    @State private var hovering = false

    var body: some View {
        let island = controller.island
        let current = island.state.player.item?.uri == uri
        let showsAdd = hovering && addable && uri.hasPrefix("spotify:track:")
            && island.state.player.actions.allows(.addToQueue)
        ZStack(alignment: .trailing) {
            Button(action: play) {
                HStack(spacing: 10) {
                    if let number {
                        Text("\(number)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted)
                            .frame(width: 20, alignment: .trailing)
                    }
                    if let cover { Cover(url: cover.url, size: coverSize, kind: cover.kind) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(current ? controller.accentText : .white).lineLimit(1)
                        if subtitle != nil || explicit {
                            HStack(spacing: 4) {
                                if explicit { ExplicitBadge() }
                                if let subtitle { Text(subtitle).lineLimit(1) }
                            }
                            .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer(minLength: 4)
                    if let durationMs {
                        Text(Self.clock(durationMs)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.muted)
                            .opacity(showsAdd ? 0 : 1)
                    }
                }
                .padding(.vertical, 5).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Palette.rowHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsAdd {
                Button {
                    Task { await island.addToQueue(uri: uri, name: title) }
                } label: {
                    Image(systemName: "plus.circle").font(.system(size: 14)).foregroundStyle(Palette.muted)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.rowHover))
                }
                .buttonStyle(.plain)
                .help("Ajouter à la file d’attente")
                .padding(.trailing, 8)
            }
        }
        .onHover { hovering = $0 }
    }

    static func clock(_ ms: Int) -> String {
        let seconds = ms / 1000
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}

/// A scrolling list that reopens at the row it showed on top when it was left.
private struct RememberedList<ID: Hashable, Content: View>: View {
    let controller: AppController
    let key: String
    let height: CGFloat
    @ViewBuilder let content: Content
    @State private var top: ID?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { content }.scrollTargetLayout()
        }
        .frame(maxHeight: height)
        .scrollPosition(id: $top, anchor: .top)
        .onAppear { top = controller.scrollTops[key] as? ID }
        .onChange(of: top) { controller.scrollTops[key] = top.map(AnyHashable.init) }
    }
}

struct PanelError: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Loads Web API data and turns an expired connection back into the sign-in prompt.
@MainActor
private func load<T>(_ controller: AppController, _ fetch: (WebAPI) async throws -> T) async -> Result<T, PanelError> {
    guard let api = controller.webAPI, controller.isWebSignedIn else { return .failure(PanelError(AuthError.signedOut.message)) }
    do {
        return .success(try await fetch(api))
    } catch AuthError.signedOut {
        controller.webSignedOut()
        return .failure(PanelError(AuthError.signedOut.message))
    } catch let error as WebAPIError {
        return .failure(PanelError(error.message))
    } catch {
        return .failure(PanelError("Spotify ne répond pas."))
    }
}

private struct SignInNotice: View {
    let controller: AppController
    let message: String
    var body: some View {
        if message == AuthError.signedOut.message {
            PanelNotice(text: message, action: controller.webAPI == nil ? nil : ("Se connecter", { controller.connectWeb() }))
        } else {
            PanelNotice(text: message)
        }
    }
}

struct PlaylistsPanel: View {
    let controller: AppController
    @State private var result: Result<[Playlist], PanelError>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ListTitle(text: "Playlists")
            switch result {
            case nil: ListLoading(controller: controller)
            case .failure(let error): SignInNotice(controller: controller, message: error.message)
            case .success(let playlists):
                RememberedList<String, _>(controller: controller, key: "playlists", height: 160) {
                    ForEach(playlists) { playlist in
                        ListRow(controller: controller, uri: playlist.uri, title: playlist.name, subtitle: Self.detail(playlist),
                                cover: (playlist.imageURL, .playlist), coverSize: 34, addable: false) {
                            controller.island.drillDown(.playlist(playlist))
                        }
                    }
                }
            }
        }
        .task(id: controller.isWebSignedIn) { result = await load(controller) { try await $0.playlists() } }
    }

    /// « 42 titres · suivie »: the count when Spotify gives it, and whether someone else owns the playlist.
    static func detail(_ playlist: Playlist) -> String? {
        let parts = [playlist.trackCount.map { "\($0) titre\($0 > 1 ? "s" : "")" }, playlist.followed ? "suivie" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct PlaylistPanel: View {
    let controller: AppController
    let playlist: Playlist
    @State private var result: Result<PlaylistTracks, PanelError>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ListHeader(title: playlist.name, backHelp: "Retour aux playlists", accent: controller.accentColor,
                       back: { if controller.island.backTarget != nil { controller.island.goBack() } else { controller.island.open(.playlists) } },
                       play: { Task { await controller.island.play(context: playlist.uri, index: nil) } }) {
                Cover(url: playlist.imageURL, size: 24, kind: .playlist)
            }
            switch result {
            case nil: ListLoading(controller: controller)
            case .failure(let error): SignInNotice(controller: controller, message: error.message)
            case .success(.unavailable):
                HStack(alignment: .top, spacing: 10) {
                    Cover(url: playlist.imageURL, size: 56, kind: .playlist)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(PlaylistTracks.unavailableMessage).font(.system(size: 12)).foregroundStyle(Color(white: 0.7))
                        Button("Lire") { Task { await controller.island.play(context: playlist.uri, index: nil) } }
                            .buttonStyle(IslandButtonStyle(accent: Color(nsColor: controller.accent)))
                    }
                }
            case .success(.tracks(let tracks)):
                RememberedList<Int, _>(controller: controller, key: playlist.uri, height: 150) {
                    ForEach(tracks, id: \.position) { track in
                        ListRow(controller: controller, uri: track.uri, title: track.name, subtitle: track.artists,
                                explicit: track.explicit, durationMs: track.durationMs, number: track.position + 1) {
                            Task { await controller.island.play(context: playlist.uri, index: track.position) }
                        }
                    }
                }
            }
        }
        .task(id: playlist.id) { result = await load(controller) { try await $0.playlistTracks(id: playlist.id) } }
    }
}

struct AlbumPanel: View {
    let controller: AppController
    let uri: SpotifyURI
    let name: String
    let imageURL: String?
    @State private var result: Result<[Track], PanelError>?
    @State private var header: AlbumHeader?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ListHeader(title: header?.name ?? name, subtitle: header.map { [$0.kind, $0.artists, $0.year].filter { !$0.isEmpty }.joined(separator: " · ") },
                       backHelp: "Retour aux sorties de l’artiste", accent: controller.accentColor,
                       back: controller.island.backTarget == nil ? nil : { controller.island.goBack() },
                       play: { Task { await controller.island.play(context: uri, index: nil) } }) {
                Cover(url: imageURL ?? header?.imageURL, size: 40, kind: .album)
            }
            switch result {
            case nil: ListLoading(controller: controller)
            case .failure(let error): SignInNotice(controller: controller, message: error.message)
            case .success(let tracks):
                RememberedList<Int, _>(controller: controller, key: uri, height: 120) {
                    ForEach(tracks, id: \.position) { track in
                        ListRow(controller: controller, uri: track.uri, title: track.name, explicit: track.explicit,
                                durationMs: track.durationMs, number: track.position + 1) {
                            Task { await controller.island.play(context: uri, index: track.position) }
                        }
                    }
                }
            }
        }
        .task(id: uri) {
            async let tracks = load(controller) { try await $0.albumTracks(id: Self.id(uri)) }
            async let details = load(controller) { try await $0.albumHeader(id: Self.id(uri)) }
            header = try? await details.get()
            result = await tracks
        }
    }

    static func id(_ uri: SpotifyURI) -> String { String(uri.split(separator: ":").last ?? "") }
}

struct ArtistPanel: View {
    let controller: AppController
    let uri: SpotifyURI
    let name: String
    @State private var filter = ReleaseFilter.all
    @State private var releases: [Release] = []
    @State private var nextOffset: Int? = 0
    @State private var error: String?
    @State private var loading = false
    @State private var generation = 0
    @State private var photo: String?
    @State private var total: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Group {
                    if let photo, let url = URL(string: photo) {
                        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Palette.glyphBox }
                    } else {
                        GlyphBox(glyph: "music.mic", color: Palette.grey, size: 34)
                    }
                }
                .frame(width: 34, height: 34)
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(total.map { "Artiste · \($0) sortie\($0 > 1 ? "s" : "")" } ?? "Artiste")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { NSWorkspace.shared.open(URL(string: "https://open.spotify.com/artist/\(AlbumPanel.id(uri))")!) } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Ouvrir dans le navigateur")
            }
            HStack(spacing: 6) {
                ForEach(ReleaseFilter.allCases, id: \.self) { option in
                    Button(option.label) { filter = option }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 22)
                        .background(Capsule().fill(filter == option ? controller.accentColor : Palette.pressed))
                        .foregroundStyle(filter == option ? Color.black : Palette.muted)
                }
            }
            if let error {
                SignInNotice(controller: controller, message: error)
            } else {
                RememberedList<String, _>(controller: controller, key: "\(uri)-\(filter.label)", height: 112) {
                    ForEach(releases, id: \.id) { release in
                        ListRow(controller: controller, uri: release.uri, title: release.name,
                                subtitle: [release.kind, release.year].filter { !$0.isEmpty }.joined(separator: " · "),
                                cover: (release.imageURL, .album), addable: false) {
                            controller.island.drillDown(.album(uri: release.uri, name: release.name, imageURL: release.imageURL))
                        }
                        .onAppear { if release.id == releases.last?.id { Task { await loadMore() } } }
                    }
                    if loading {
                        HStack(spacing: 8) {
                            Spinner(color: controller.accentColor)
                            Text("Chargement…")
                        }
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 34)
                    } else if nextOffset == nil && !releases.isEmpty {
                        Text("\(releases.count) sortie\(releases.count > 1 ? "s" : "")")
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 2)
                    }
                }
            }
        }
        .task(id: "\(uri)-\(filter.label)") {
            generation += 1
            releases = []
            nextOffset = 0
            error = nil
            loading = false
            await loadMore()
        }
        .task(id: uri) {
            photo = try? await load(controller) { try await $0.artistImage(id: AlbumPanel.id(uri)) }.get()
        }
    }

    private func loadMore() async {
        guard let offset = nextOffset, !loading else { return }
        loading = true
        let started = generation
        let currentFilter = filter
        let result = await load(controller, { try await $0.artistReleases(id: AlbumPanel.id(uri), filter: currentFilter, offset: offset) })
        // A filter change started a new list: this answer belongs to the old one.
        guard started == generation else { return }
        loading = false
        switch result {
        case .success(let page):
            releases += page.items
            nextOffset = page.nextOffset
            if currentFilter == .all, let count = page.total { total = count }
        case .failure(let failure):
            error = failure.message
        }
    }
}

/// « File d'attente »: what was added by hand, then the rest of the playlist or album (six titles, then
/// « et N autres titres »), then what Spotify will play once the list ends. The « Déjà joués » chip swaps the
/// list for the titles already played. A row plays its title; every row but a hand-added one offers « + ».
struct QueuePanel: View {
    let controller: AppController
    @State private var showPlayed = false
    static let contextShown = 6

    var body: some View {
        let island = controller.island
        let sections = QueueSections(queue: island.state.player.queue, contextName: island.state.player.context?.name)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ListTitle(text: showPlayed ? "Déjà joués" : "File d’attente")
                Spacer()
                Button { showPlayed.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 11))
                        Text(showPlayed ? "À suivre" : "Déjà joués")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(showPlayed ? Color.black : Palette.muted)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Capsule().fill(showPlayed ? controller.accentColor : Palette.pressed))
                }
                .buttonStyle(.plain)
                .help(showPlayed ? "Revenir à la suite" : "Voir les titres déjà joués")
            }
            if showPlayed {
                if sections.played.entries.isEmpty {
                    notice("Rien encore. Les titres joués s’afficheront ici.")
                } else {
                    RememberedList<String, _>(controller: controller, key: "queue-played", height: 150) {
                        ForEach(sections.played.entries, id: \.uid) { row($0) }
                    }
                }
            } else if sections.upcoming.isEmpty {
                notice("La file d’attente est vide.")
            } else {
                RememberedList<String, _>(controller: controller, key: "queue", height: 150) {
                    ForEach(sections.upcoming, id: \.title) { section in
                        heading(section)
                        let shown = section.entries.first?.source == .context ? Array(section.entries.prefix(Self.contextShown)) : section.entries
                        ForEach(shown, id: \.uid) { row($0) }
                        if shown.count < section.entries.count {
                            let hidden = section.entries.count - shown.count
                            Text(hidden > 1 ? "et \(hidden) autres titres" : "et 1 autre titre")
                                .font(.system(size: 11)).foregroundStyle(Palette.muted).padding(.horizontal, 6).padding(.top, 2)
                        }
                    }
                }
            }
        }
        .task { await controller.refreshQueue() }
    }

    private func heading(_ section: QueueSection) -> some View {
        HStack(spacing: 4) {
            Text(section.title).fontWeight(.bold).foregroundStyle(.white)
            if section.entries.first?.source == .autoplay {
                Text("quand la liste se termine").fontWeight(.medium).foregroundStyle(Palette.muted)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 2)
    }

    private func row(_ entry: QueueEntry) -> some View {
        ListRow(controller: controller, uri: entry.item.uri, title: entry.item.name,
                subtitle: entry.item.creators.map(\.name).joined(separator: ", "), explicit: entry.item.explicit,
                durationMs: entry.item.durationMs, cover: (entry.item.coverURL, entry.item.kind),
                addable: entry.source != .queue) {
            Task { await controller.island.play(entry) }
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Palette.muted).padding(.horizontal, 4).padding(.vertical, 8)
    }
}
