import Testing
@testable import MinispotCore

private func player(kind: EntityKind = .track, status: PlaybackStatus = .playing, active: Bool = true,
                    actions: Set<String> = ["pause", "seek", "skip_next", "skip_prev", "shuffle", "set_repeat", "add_to_queue"],
                    step: Int? = nil, explicit: Bool = false) -> PlayerState {
    var p = PlayerState()
    p.loggedIn = true
    p.isActive = active
    p.status = status
    p.item = Entity(uri: "spotify:\(kind.rawValue):1", kind: kind, name: "Titre A", coverURL: nil,
                    parentName: "Album A", parentURI: "spotify:album:A",
                    creators: [.init(uri: "spotify:artist:A", name: "Artiste A")], durationMs: 200_000, explicit: explicit)
    p.context = Entity(uri: "spotify:playlist:P", kind: .playlist, name: "Ma playlist")
    p.actions = AvailableActions(keys: actions, seekStepMs: step)
    return p
}

@Test("au survol, le lecteur montre le titre, « artiste · contexte » et la rangée de boutons")
func hoverPlayer() {
    let controls = PlayerControls(player: player())
    #expect(controls.title == "Titre A")
    #expect(controls.artist == "Artiste A")
    #expect(controls.context == "Ma playlist")
    #expect(controls.buttons.map(\.kind) == [.playlists, .shuffle, .previous, .playPause, .next, .repeat, .queue])
    #expect(controls.buttons.map(\.enabled) == [true, true, true, true, true, true, true])
}

@Test("un bouton dont l'action manque dans available_actions est grisé")
func disabledFromActions() {
    let controls = PlayerControls(player: player(actions: ["pause", "skip_next"]))
    #expect(controls.button(.next)?.enabled == true)
    #expect(controls.button(.previous)?.enabled == false)
    #expect(controls.button(.shuffle)?.enabled == false)
    #expect(controls.button(.repeat)?.enabled == false)
    #expect(controls.canSeek == false)
    #expect(PlayerControls(player: player()).canSeek)
}

@Test("un titre explicite porte le badge « E »")
func explicitBadge() {
    #expect(PlayerControls(player: player(explicit: true)).explicitBadge)
    #expect(PlayerControls(player: player()).explicitBadge == false)
}

@Test("un balado remplace Précédent et Suivant par −15 s et +15 s, sans Aléatoire ni Répéter")
func episodeControls() {
    let p = player(kind: .episode, actions: ["pause", "seek", "seek_forward", "seek_backward"], step: 15000)
    let controls = PlayerControls(player: p)
    #expect(controls.buttons.map(\.kind) == [.playlists, .back15, .playPause, .forward15, .queue])
    #expect(controls.button(.back15)?.label == "−15 s")
    #expect(controls.button(.forward15)?.label == "+15 s")
    #expect(PlayerCommands.skip(.forward15, player: p, nowMs: 0) == .seek(positionMs: 15000))
}

@Test("une publicité affiche « Publicité » et seuls les boutons permis sont actifs")
func adControls() {
    let controls = PlayerControls(player: player(kind: .ad, actions: ["pause"]))
    #expect(controls.title == "Publicité")
    #expect(controls.button(.playPause)?.enabled == true)
    #expect(controls.button(.next)?.enabled == false)
    #expect(controls.button(.previous)?.enabled == false)
}

@Test("sur un autre appareil, l'île garde le lecteur avec « Autre appareil » et « Écouter ici »")
func remotePlayer() {
    let controls = PlayerControls(player: player(active: false))
    #expect(controls.remoteTag == "Autre appareil")
    #expect(controls.context == nil)
    #expect(controls.listenHere)
    #expect(controls.buttons.map(\.kind) == [.playlists, .shuffle, .previous, .playPause, .next, .repeat, .queue])
    #expect(PlayerControls(player: player()).listenHere == false)
}

@Test("le défilement cale le volume sur les nombres pairs, pour que 30 reste atteignable en partant d'un nombre impair", arguments: [
    (75, -1.0, 74), (75, 1.0, 76), (75, -5.0, 66), (29, 1.0, 30), (80, -1.0, 78), (99, 3.0, 100), (1, -3.0, 0),
])
func scrollLandsOnEvenVolumes(from volume: Int, deltaY: Double, to expected: Int) {
    var p = player()
    p.volume = volume
    #expect(VolumeGesture.scroll(deltaY: deltaY, player: p) == .setVolume(expected))
}

@Test("le défilement règle le volume, sauf sur un autre appareil")
func scrollVolume() {
    var p = player()
    p.volume = 40
    #expect(VolumeGesture.scroll(deltaY: 3, player: p) == .setVolume(46))
    #expect(VolumeGesture.scroll(deltaY: -30, player: p) == .setVolume(0))
    #expect(VolumeGesture.scroll(deltaY: 3, player: player(active: false)) == .message("Le volume se règle sur l’autre appareil"))
}

@Test("la file d'attente se range en sections : ajoutés par toi, suite du contexte, lecture automatique")
func queueSections() {
    func entry(_ id: String, _ source: QueueSource) -> QueueEntry {
        QueueEntry(uid: id, source: source, item: Entity(uri: "spotify:track:\(id)", kind: .track, name: id))
    }
    let queue = Queue(previous: [entry("x", .context)],
                      upcoming: [entry("a", .queue), entry("b", .queue), entry("c", .context), entry("d", .autoplay)])
    let sections = QueueSections(queue: queue, contextName: "Ma playlist")
    #expect(sections.upcoming.map(\.title) == ["Ajoutés par toi", "Suite de Ma playlist", "Lecture automatique"])
    #expect(sections.upcoming.map { $0.entries.map(\.item.name) } == [["a", "b"], ["c"], ["d"]])
    #expect(sections.played.title == "Déjà joués")
    #expect(sections.played.entries.map(\.item.name) == ["x"])
}

@Test("ajouter un titre à la file affiche une confirmation")
func addedToQueueToast() {
    #expect(Toast.addedToQueue("Titre B") == "« Titre B » ajouté à la file d’attente")
}

@Test("en pause ou au repos, Lecture est grisée si Soloist n'annonce pas « play »")
func playNeedsPlayAction() {
    let paused = PlayerControls(player: player(status: .paused, actions: ["play", "seek"]))
    #expect(paused.buttons.first { $0.kind == .playPause }?.enabled == true)
    let idle = PlayerControls(player: player(status: .idle, actions: ["seek", "shuffle"]))
    #expect(idle.buttons.first { $0.kind == .playPause }?.enabled == false)
}
