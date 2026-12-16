import Foundation
import Testing
@testable import MinispotCore

final class FakeEngine: PlaybackEngine, @unchecked Sendable {
    enum Call: Equatable { case play(String?, Int?), playFrom(String, String), pause, next, previous, seek(Int), volume(Int), shuffle(Bool), repeatMode(RepeatMode), queue(String), activate }
    var calls: [Call] = []
    var playError: Error?
    let events = AsyncStream<PlaybackEvent> { _ in }
    func start() async throws {}
    func stop() async {}
    func play(context: SpotifyURI?, startAt index: Int?) async throws {
        if let playError { throw playError }
        calls.append(.play(context, index))
    }
    var playFromError: Error?
    func play(context: SpotifyURI, fromTrack track: SpotifyURI) async throws {
        if let playFromError { throw playFromError }
        calls.append(.playFrom(context, track))
    }
    func pause() async throws { calls.append(.pause) }
    func next() async throws { calls.append(.next) }
    func previous() async throws { calls.append(.previous) }
    func seek(to ms: Int) async throws { calls.append(.seek(ms)) }
    func setVolume(_ percent: Int) async throws { calls.append(.volume(percent)) }
    func setShuffle(_ on: Bool) async throws { calls.append(.shuffle(on)) }
    func setRepeat(_ mode: RepeatMode) async throws { calls.append(.repeatMode(mode)) }
    func addToQueue(_ track: SpotifyURI) async throws { calls.append(.queue(track)) }
    func activate() async throws { calls.append(.activate) }
}

final class Clock: @unchecked Sendable { var now = 1000.0 }
private final class Flag: @unchecked Sendable { var raised = false }

let snapshot = #"{"type":"playback_state","status":"playing","is_active":true,"item":{"uri":"spotify:track:1","entity_type":"track","decorations":{"identity":{"name":"Titre A"},"playback":{"duration_ms":200000}}},"position":{"position_ms":0,"timestamp_ms":0,"speed":1},"available_actions":{"pause":{},"skip_next":{},"seek":{}}}"#

@MainActor
func model(setupDone: Bool = true, engine: FakeEngine = FakeEngine(), clock: Clock = Clock()) -> IslandModel {
    let model = IslandModel(engine: engine, setupDone: setupDone, notchWidth: 185, clock: { clock.now })
    model.receive(.authState(loggedIn: true, isActive: true))
    model.receive(SoloistWire.event(from: Data(snapshot.utf8)))
    return model
}

@MainActor
@Test("pendant la configuration, la lecture/pause ne part pas vers le lecteur")
func commandsRefusedDuringSetup() async {
    let engine = FakeEngine()
    let island = model(setupDone: false, engine: engine)
    await island.tap(.playPause)
    #expect(engine.calls == [])
    #expect(island.layout.shape == .setup)
}

@MainActor
@Test("« Commencer l'écoute » reprend la dernière écoute et replie l'île")
func finishSetupResumes() async {
    let engine = FakeEngine()
    let island = model(setupDone: false, engine: engine)
    await island.finishSetup()
    #expect(engine.calls == [.play(nil, nil)])
    #expect(island.layout.shape == .flash("Lecture"))
}

@MainActor
@Test("« Commencer l'écoute » sans rien à reprendre ouvre le panneau Playlists")
func finishSetupWithoutHistory() async {
    let engine = FakeEngine()
    let island = IslandModel(engine: engine, setupDone: false, notchWidth: 185, clock: { 0 })
    island.receive(.authState(loggedIn: true, isActive: true))
    await island.finishSetup()
    #expect(engine.calls == [])
    #expect(island.panel == .playlists)
}

@MainActor
@Test("un second clic sur le même bouton ramène l'île au survol")
func panelToggle() async {
    let island = model()
    island.pointerEntered()
    await island.tap(.queue)
    #expect(island.layout.shape == .expanded)
    await island.tap(.queue)
    #expect(island.layout.shape == .hover)
}

@MainActor
@Test("repliée, l'île annonce « En pause » 2,5 s puis reprend sa taille")
func flashOnPause() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(.playbackChanged(.paused))
    #expect(island.layout.shape == .flash("En pause"))
    clock.now = 2003
    #expect(island.layout.shape == .collapsed)
}

@MainActor
@Test("sur un autre appareil, le défilement n'agit pas et « Écouter ici » ramène la lecture")
func remoteDevice() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    island.receive(.deviceChanged(isActive: false))
    await island.scroll(deltaY: 3)
    #expect(island.toast == "Le volume se règle sur l’autre appareil")
    await island.listenHere()
    #expect(engine.calls == [.activate])
}

@MainActor
@Test("le défilement sur l'île règle le volume du Mac")
func localVolume() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    await island.scroll(deltaY: 5)
    #expect(engine.calls == [.volume(50)])
}

@MainActor
@Test("le défilement montre la jauge de volume, puis elle disparaît")
func volumeGauge() async {
    let clock = Clock()
    let island = model(clock: clock)
    await island.scroll(deltaY: 5)
    #expect(island.volumeGauge == 50)
    clock.now += 2
    #expect(island.volumeGauge == nil)
}

@MainActor
@Test("deux défilements rapides s'additionnent avant la réponse du lecteur")
func volumeAccumulates() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    await island.scroll(deltaY: 5)
    await island.scroll(deltaY: 5)
    #expect(engine.calls == [.volume(50), .volume(60)])
}

@MainActor
@Test("le volume réglé au défilement est retenu pour le prochain démarrage de Soloist")
func scrolledVolumeRemembered() async {
    let island = model()
    var remembered: [Int] = []
    island.onVolume = { remembered.append($0) }
    await island.scroll(deltaY: 5)
    #expect(remembered == [50])
}

@MainActor
@Test("le volume changé depuis Spotify est retenu quand la musique joue sur ce Mac, pas quand elle joue sur un autre appareil")
func reportedVolumeRemembered() {
    let island = model()
    var remembered: [Int] = []
    island.onVolume = { remembered.append($0) }
    let state = { (volume: Int, active: Bool) in
        SoloistWire.event(from: Data(#"{"type":"playback_state","status":"playing","is_active":\#(active),"volume":\#(volume)}"#.utf8))
    }
    island.receive(.volumeChanged(62))
    island.receive(state(30, true))
    #expect(remembered == [62, 30])
    island.receive(state(90, false))
    island.receive(.volumeChanged(95))
    island.receive(.deviceChanged(isActive: true))
    #expect(remembered == [62, 30])
}

@MainActor
@Test("un compte gratuit voit « Spotify Premium est requis pour écouter avec minispot »")
func premiumMessage() async {
    let engine = FakeEngine()
    engine.playError = WebAPIError.premiumRequired
    let island = model(engine: engine)
    await island.play(context: "spotify:playlist:p1", index: 3)
    #expect(island.toast == "Spotify Premium est requis pour écouter avec minispot")
}

@MainActor
@Test("cliquer un titre de playlist lance la playlist à ce rang")
func playAtIndex() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    await island.play(context: "spotify:playlist:p1", index: 3)
    #expect(engine.calls == [.play("spotify:playlist:p1", 3)])
}

@MainActor
@Test("cliquer dans la barre de progression saute à cette position")
func seekByFraction() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    await island.seek(fraction: 0.25)
    #expect(engine.calls == [.seek(50000)])
}

@MainActor
@Test("ajouter un titre à la file confirme l'ajout")
func addToQueue() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    await island.addToQueue(uri: "spotify:track:9", name: "Titre B")
    #expect(engine.calls == [.queue("spotify:track:9")])
    #expect(island.toast == "« Titre B » ajouté à la file d’attente")
}

@MainActor
@Test("si le lecteur s'arrête pendant que Playlists est ouvert, l'île revient au message « Relancer »")
func stoppedClosesPanel() async {
    let island = model()
    await island.tap(.playlists)
    #expect(island.panel == .playlists)
    island.setSoloistHealth(.stopped)
    #expect(island.panel == nil)
    island.pointerEntered()
    #expect(island.layout.shape == .hover)
    #expect(IslandMessage(mode: island.state.mode)?.action == .restart)
}

@MainActor
@Test("une commande refusée par Soloist affiche « Soloist a refusé la commande »")
func soloistErrorShowsToast() async {
    let island = model()
    await island.addToQueue(uri: "spotify:episode:9", name: "Épisode")
    island.receive(.error("invalid uri"))
    #expect(island.toast == "Soloist a refusé la commande")
}

@MainActor
@Test("l'île de l'assistant prend la hauteur de l'étape affichée, sans vide sous ses boutons")
func setupFitsItsStep() {
    let island = model(setupDone: false)
    island.setupHeight = 212
    #expect(island.layout.size == IslandSize(width: 336, height: 212))
}

@MainActor
@Test("repliée en lecture sans rien de passager, l'île n'avance qu'une fois par seconde ; un affichage à durée limitée, le survol ou un panneau la remettent au quart de seconde")
func tickInterval() async {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now += 5
    #expect(island.tickInterval == 1)

    await island.scroll(deltaY: 5)
    #expect(island.tickInterval == 0.25)
    clock.now += 2
    #expect(island.tickInterval == 1)

    island.show("Soloist a refusé la commande")
    #expect(island.tickInterval == 0.25)
    clock.now += 3
    #expect(island.tickInterval == 1)

    island.pointerEntered()
    #expect(island.tickInterval == 0.25)
    island.pointerExited()
    island.open(.queue)
    #expect(island.tickInterval == 0.25)
    island.closePanel()

    island.receive(SoloistWire.event(from: Data(#"{"type":"playback_state","status":"paused","is_active":true,"item":{"uri":"spotify:track:1","entity_type":"track","decorations":{"identity":{"name":"Titre A"},"playback":{"duration_ms":200000}}},"position":{"position_ms":0,"timestamp_ms":0,"speed":0},"available_actions":{"resume":{}}}"#.utf8)))
    #expect(island.tickInterval == 0.25)
    clock.now += 3
    #expect(island.tickInterval == 1)
}

@MainActor
@Test("chaque battement de l'île fait avancer ce qui affiche la position de lecture")
func positionFollowsTheTick() {
    let island = model()
    let changed = Flag()
    withObservationTracking { _ = island.nowMs } onChange: { changed.raised = true }
    island.tick()
    #expect(changed.raised)
}

@MainActor
@Test("un album ouvert depuis les sorties d'un artiste revient à cet artiste ; ouvert depuis le titre, il n'a pas de retour")
func backFromADrilledPanel() {
    let island = model()
    let artist = Panel.artist(uri: "spotify:artist:1", name: "Mariya Takeuchi")
    let album = Panel.album(uri: "spotify:album:2", name: "Variety", imageURL: nil)
    island.open(artist)
    island.drillDown(album)
    #expect(island.panel == album)
    #expect(island.backTarget == artist)
    island.goBack()
    #expect(island.panel == artist)
    #expect(island.backTarget == nil)

    island.open(album)
    #expect(island.backTarget == nil)
    island.drillDown(.album(uri: "spotify:album:3", name: "Request", imageURL: nil))
    island.closePanel()
    #expect(island.backTarget == nil)
}

private let remoteSnapshot = #"{"type":"playback_state","status":"playing","is_active":false,"item":{"uri":"spotify:track:1","entity_type":"track","decorations":{"identity":{"name":"Titre A"},"playback":{"duration_ms":200000}}},"position":{"position_ms":0,"timestamp_ms":0,"speed":1},"available_actions":{"pause":{}}}"#

@MainActor
@Test("quand Soloist annonce 5 jours avant l'expiration, l'île affiche une fois « Mise à jour dans 5 j »")
func expiryFlash() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now += 5
    island.reportDaysLeft(5)
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))
    clock.now += 3
    island.reportDaysLeft(5)
    #expect(island.layout.shape == .collapsed)
    island.reportDaysLeft(40)
    #expect(island.layout.shape == .collapsed)
    #expect(island.daysLeft == 40)
}

@MainActor
@Test("un état avec message ferme le panneau et n'en ouvre aucun, sauf « Rien en lecture »")
func messageStatesHaveNoPanel() {
    let island = model()
    island.open(.queue)
    island.receive(.authState(loggedIn: false, isActive: false))
    #expect(island.panel == nil)
    island.open(.playlists)
    #expect(island.panel == nil)
    island.receive(.authState(loggedIn: true, isActive: true))
    island.receive(SoloistWire.event(from: Data(#"{"type":"playback_state","status":"idle","is_active":true}"#.utf8)))
    island.open(.playlists)
    #expect(island.panel == .playlists)
}

@MainActor
@Test("cliquer l'artiste quand ses sorties sont ouvertes referme le panneau")
func artistLinkToggles() {
    let island = model()
    island.openArtist(uri: "spotify:artist:1", name: "Mariya Takeuchi")
    #expect(island.panel == .artist(uri: "spotify:artist:1", name: "Mariya Takeuchi"))
    island.openArtist(uri: "spotify:artist:1", name: "Mariya Takeuchi")
    #expect(island.panel == nil)
}

@MainActor
@Test("le bouton Playlists reste enfoncé dans une playlist ouverte, la referme, puis la rouvre là où on était")
func playlistsRemembered() async {
    let island = model()
    let list = Playlist(id: "p1", uri: "spotify:playlist:p1", name: "Work Mood Vol. 8", imageURL: nil)
    await island.tap(.playlists)
    island.drillDown(.playlist(list))
    #expect(island.playlistsOpen)
    await island.tap(.playlists)
    #expect(island.panel == nil)
    #expect(!island.playlistsOpen)
    await island.tap(.playlists)
    #expect(island.panel == .playlist(list))
    #expect(island.backTarget == .playlists)
    island.goBack()
    await island.tap(.playlists)
    await island.tap(.playlists)
    #expect(island.panel == .playlists)
}

@MainActor
@Test("sur un autre appareil, la molette rappelle au plus toutes les 3 secondes que le volume se règle là-bas")
func remoteVolumeToastThrottled() async {
    let clock = Clock()
    let island = model(clock: clock)
    island.receive(SoloistWire.event(from: Data(remoteSnapshot.utf8)))
    await island.scroll(deltaY: 5)
    #expect(island.toast == "Le volume se règle sur l’autre appareil")
    clock.now += 1
    await island.scroll(deltaY: 5)
    clock.now += 1.9
    #expect(island.toast == nil)
    clock.now += 0.5
    await island.scroll(deltaY: 5)
    #expect(island.toast == "Le volume se règle sur l’autre appareil")
}

@MainActor
@Test("cliquer un titre de la file joue la liste à partir de ce titre ; un titre ajouté à la main se joue seul")
func queueRowPlays() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    island.receive(SoloistWire.event(from: Data(#"{"type":"context_changed","context":{"uri":"spotify:playlist:p1","entity_type":"playlist","decorations":{"identity":{"name":"Work Mood Vol. 8"}}}}"#.utf8)))
    let fromContext = QueueEntry(uid: "a", source: .context, item: Entity(uri: "spotify:track:9", kind: .track, name: "Neuf"))
    let added = QueueEntry(uid: "b", source: .queue, item: Entity(uri: "spotify:track:7", kind: .track, name: "Sept"))
    await island.play(fromContext)
    await island.play(added)
    #expect(engine.calls == [.playFrom("spotify:playlist:p1", "spotify:track:9"), .play("spotify:track:7", nil)])
}

@MainActor
@Test("« Mise à jour dans 5 j » passe après le message d'un changement d'état qui le suit de près, au lieu d'être effacé")
func expiryFlashWaitsItsTurn() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now += 5
    island.reportDaysLeft(5)
    clock.now += 0.5
    island.receive(.playbackChanged(.paused))
    #expect(island.layout.shape == .flash("En pause"))
    clock.now += 2.6
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))
    clock.now += 2.6
    #expect(island.layout.shape == .collapsed)
}

@MainActor
@Test("après une mise à jour, la prochaine approche de l'expiration s'annonce de nouveau")
func expiryFlashAgainAfterUpdate() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now += 5
    island.reportDaysLeft(5)
    clock.now += 3
    island.reportDaysLeft(90)
    island.reportDaysLeft(5)
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))
}

@MainActor
@Test("sans compte Spotify branché, une ligne « Suite de … » de la file se joue quand même, seule")
func queueRowPlaysWithoutWebAccount() async {
    let engine = FakeEngine()
    engine.playFromError = AuthError.signedOut
    let island = model(engine: engine)
    island.receive(SoloistWire.event(from: Data(#"{"type":"context_changed","context":{"uri":"spotify:playlist:p1","entity_type":"playlist","decorations":{"identity":{"name":"Work Mood Vol. 8"}}}}"#.utf8)))
    await island.play(QueueEntry(uid: "a", source: .context, item: Entity(uri: "spotify:track:9", kind: .track, name: "Neuf")))
    #expect(engine.calls == [.play("spotify:track:9", nil)])
    #expect(island.toast == nil)
}

@MainActor
@Test("la molette sur l'île « Pas connecté » ou « Lecteur arrêté » ne parle pas d'un autre appareil")
func scrollInMessageStatesSaysNothingAboutAnotherDevice() async {
    let engine = FakeEngine()
    let island = model(engine: engine)
    island.receive(.authState(loggedIn: false, isActive: false))
    await island.scroll(deltaY: 5)
    #expect(island.toast == nil)
    island.setSoloistHealth(.stopped)
    await island.scroll(deltaY: 5)
    #expect(island.toast == nil)
    #expect(engine.calls.isEmpty)
}

private func track(_ id: String, _ name: String, by artist: String, kind: EntityKind = .track) -> PlaybackEvent {
    .trackChanged(Entity(uri: "spotify:\(kind == .episode ? "episode" : "track"):\(id)", kind: kind, name: name,
                         creators: [Entity.Creator(uri: nil, name: artist)]))
}

@MainActor
@Test("repliée, quand « Titre B » de « Artiste B » commence, l'île garde sa largeur et descend de 38 pt pendant 3 s pour l'annoncer, puis remonte")
func newTrackAnnounced() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
    #expect(island.layout.size == IslandSize(width: 257, height: 68))
    clock.now = 2002.9
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
    clock.now = 2003.1
    #expect(island.layout.shape == .collapsed)
}

@MainActor
@Test("ouverte au moment du changement de titre, l'île n'annonce rien, même une fois le pointeur parti")
func noAnnouncementWhenOpen() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.pointerEntered()
    island.receive(track("b", "Titre B", by: "Artiste B"))
    #expect(island.layout.shape == .hover)
    island.pointerExited()
    #expect(island.layout.shape == .collapsed)
}

@MainActor
@Test("entre deux titres, ni « Chargement… » ni « Lecture » ne s'affiche : l'annonce les remplace, dans un ordre de messages comme dans l'autre")
func noLoadingWordsBetweenTracks() {
    let announced = IslandShape.announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B"))
    let clock = Clock()
    let trackFirst = model(clock: clock)
    clock.now = 2000
    trackFirst.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2000.1
    trackFirst.receive(.playbackChanged(.buffering))
    #expect(trackFirst.layout.shape == announced)
    clock.now = 2000.6
    trackFirst.receive(.playbackChanged(.playing))
    #expect(trackFirst.layout.shape == announced)
    clock.now = 2003.1
    #expect(trackFirst.layout.shape == .collapsed)

    let loadingFirst = model(clock: clock)
    clock.now = 3000
    loadingFirst.receive(.playbackChanged(.buffering))
    clock.now = 3000.2
    loadingFirst.receive(track("b", "Titre B", by: "Artiste B"))
    #expect(loadingFirst.layout.shape == announced)
    clock.now = 3000.6
    loadingFirst.receive(.playbackChanged(.playing))
    #expect(loadingFirst.layout.shape == announced)
    clock.now = 3003.3
    #expect(loadingFirst.layout.shape == .collapsed)
}

@MainActor
@Test("quand le nouveau titre charge plus de 2 s, « Chargement… » s'affiche à la place de l'annonce")
func slowLoadSaysLoading() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2000.1
    island.receive(.playbackChanged(.buffering))
    clock.now = 2002.0
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
    clock.now = 2002.2
    #expect(island.layout.shape == .flash("Chargement…"))
}

@MainActor
@Test("le même titre qui recommence ne s'annonce pas ; la première lecture garde le mot « Lecture »")
func sameTrackOrFirstPlayNotAnnounced() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(.trackChanged(Entity(uri: "spotify:track:1", kind: .track, name: "Titre A")))
    #expect(island.layout.shape == .collapsed)

    let fresh = IslandModel(engine: FakeEngine(), setupDone: true, notchWidth: 185, clock: { clock.now })
    fresh.receive(.authState(loggedIn: true, isActive: true))
    clock.now = 3000
    fresh.receive(SoloistWire.event(from: Data(snapshot.utf8)))
    #expect(fresh.layout.shape == .flash("Lecture"))
}

@MainActor
@Test("une publicité garde « Pub » sans annonce ; un épisode s'annonce avec son émission, sans « Balado »")
func adKeepsItsWordEpisodeIsAnnounced() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(.trackChanged(Entity(uri: "spotify:ad:9", kind: .ad, name: "Une pub")))
    #expect(island.layout.shape == .flash("Pub"))

    let other = model(clock: clock)
    clock.now = 3000
    other.receive(track("e1", "Épisode 112", by: "Les Ondes de Québec", kind: .episode))
    #expect(other.layout.shape == .announce(TrackAnnouncement(title: "Épisode 112", subtitle: "Les Ondes de Québec")))
}

@MainActor
@Test("une pause pendant l'annonce affiche « En pause » à sa place ; « Mise à jour dans 5 j » attend la fin de l'annonce")
func stateWordAndNoticeAfterAnnouncement() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    island.reportDaysLeft(5)
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
    clock.now = 2003.1
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))

    let paused = model(clock: clock)
    clock.now = 3000
    paused.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 3001
    paused.receive(.playbackChanged(.paused))
    #expect(paused.layout.shape == .flash("En pause"))
}

@MainActor
@Test("un autre titre pendant l'annonce la remplace pour 3 s ; sur un autre appareil l'annonce apparaît aussi, jamais quand le lecteur est arrêté")
func announcementReplacedRemoteAndStopped() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2001
    island.receive(track("c", "Titre C", by: "Artiste C"))
    clock.now = 2003.5
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre C", subtitle: "Artiste C")))
    clock.now = 2004.1
    #expect(island.layout.shape == .collapsed)

    let remote = model(clock: clock)
    remote.receive(.authState(loggedIn: true, isActive: false))
    clock.now = 3000
    remote.receive(track("b", "Titre B", by: "Artiste B"))
    #expect(remote.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))

    let stopped = model(clock: clock)
    stopped.setSoloistHealth(.stopped)
    clock.now = 4000
    stopped.receive(track("b", "Titre B", by: "Artiste B"))
    #expect(stopped.layout.shape != .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
    #expect(stopped.layout.shape == .collapsed)
}

@MainActor
@Test("la première lecture après « Rien en lecture » garde « Lecture », que Soloist envoie le titre avant ou après le chargement")
func firstPlayAfterIdleKeepsPlayingWord() {
    let clock = Clock()
    let loadingFirst = model(clock: clock)
    clock.now = 2000
    loadingFirst.receive(.playbackChanged(.idle))
    clock.now = 2010
    loadingFirst.receive(.playbackChanged(.buffering))
    loadingFirst.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2010.4
    loadingFirst.receive(.playbackChanged(.playing))
    #expect(loadingFirst.layout.shape == .flash("Lecture"))

    let trackFirst = model(clock: clock)
    clock.now = 3000
    trackFirst.receive(.playbackChanged(.idle))
    clock.now = 3010
    trackFirst.receive(track("b", "Titre B", by: "Artiste B"))
    trackFirst.receive(.playbackChanged(.buffering))
    clock.now = 3010.4
    trackFirst.receive(.playbackChanged(.playing))
    #expect(trackFirst.layout.shape == .flash("Lecture"))
}

@MainActor
@Test("« Mise à jour dans 5 j » attend aussi « Chargement… » d'un titre qui charge longtemps, au lieu d'être caché")
func noticeWaitsForSlowLoadingWord() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2000.5
    island.reportDaysLeft(5)
    clock.now = 2001
    island.receive(.playbackChanged(.buffering))
    clock.now = 2004
    #expect(island.layout.shape == .flash("Chargement…"))
    clock.now = 2006
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))

    let askedWhileLoading = model(clock: clock)
    clock.now = 3000
    askedWhileLoading.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 3000.1
    askedWhileLoading.receive(.playbackChanged(.buffering))
    clock.now = 3001
    askedWhileLoading.reportDaysLeft(5)
    clock.now = 3006.5
    #expect(askedWhileLoading.layout.shape == .flash("Mise à jour dans 5 j"))
}

@MainActor
@Test("Suivant en pause : le nouveau titre s'annonce et « Lecture » ne le remplace pas")
func nextWhilePausedIsAnnounced() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(.playbackChanged(.paused))
    clock.now = 2010
    island.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2010.3
    island.receive(.playbackChanged(.playing))
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
}

@MainActor
@Test("un chargement de 2 s tout juste n'est pas lent : l'annonce reste, sans « Lecture »")
func loadingOfExactlyTwoSecondsIsNotSlow() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2000.5
    island.receive(.playbackChanged(.buffering))
    clock.now = 2002.5
    island.receive(.playbackChanged(.playing))
    #expect(island.layout.shape == .announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B")))
}

@MainActor
@Test("une pause puis une reprise pendant l'annonce affichent « En pause » puis « Lecture »")
func pauseAndResumeDuringAnnouncement() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(track("b", "Titre B", by: "Artiste B"))
    clock.now = 2000.5
    island.receive(.playbackChanged(.paused))
    #expect(island.layout.shape == .flash("En pause"))
    clock.now = 2001
    island.receive(.playbackChanged(.playing))
    #expect(island.layout.shape == .flash("Lecture"))
}

@MainActor
@Test("Soloist enchaîne un titre ainsi : titre, chargement, état, lecture, état ; l'île annonce « Titre B » 3 s sans aucun mot")
func soloistTrackChangeAsObserved() {
    let itemB = #"{"uri":"spotify:track:b","entity_type":"track","decorations":{"identity":{"name":"Titre B"},"creators":[{"entity":{"uri":"spotify:artist:b","decorations":{"identity":{"name":"Artiste B"}}}}],"playback":{"duration_ms":180000}}}"#
    let state = { (status: String) in
        #"{"type":"playback_state","status":"\#(status)","is_active":true,"item":\#(itemB),"position":{"position_ms":0,"timestamp_ms":0,"speed":1},"available_actions":{"pause":{},"skip_next":{},"seek":{}}}"#
    }
    let sequence: [(at: Double, message: String)] = [
        (2000.000, #"{"type":"track_changed","item":\#(itemB)}"#),
        (2000.001, #"{"type":"playback_changed","status":"buffering"}"#),
        (2000.003, state("buffering")),
        (2000.500, #"{"type":"playback_changed","status":"playing"}"#),
        (2000.501, state("playing")),
    ]
    let announced = IslandShape.announce(TrackAnnouncement(title: "Titre B", subtitle: "Artiste B"))
    let clock = Clock()
    let island = model(clock: clock)
    for step in sequence {
        clock.now = step.at
        island.receive(SoloistWire.event(from: Data(step.message.utf8)))
        #expect(island.layout.shape == announced, "après \(step.message.prefix(40))")
    }
    clock.now = 2002.9
    #expect(island.layout.shape == announced)
    clock.now = 2003.1
    #expect(island.layout.shape == .collapsed)
}
