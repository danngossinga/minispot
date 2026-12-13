import Testing
@testable import MinispotCore

private func state(
    setupDone: Bool = true,
    soloist: SoloistHealth = .running,
    loggedIn: Bool = true,
    isActive: Bool = true,
    status: PlaybackStatus = .playing,
    kind: EntityKind = .track
) -> AppState {
    var player = PlayerState()
    player.loggedIn = loggedIn
    player.isActive = isActive
    player.status = status
    player.item = Entity(uri: "spotify:\(kind.rawValue):1", kind: kind, name: "Titre A")
    return AppState(setupDone: setupDone, soloist: soloist, player: player)
}

@Test("l'île montre l'état de lecture courant")
func modeFollowsPlayback() {
    #expect(state().mode == .playing)
    #expect(state(status: .paused).mode == .paused)
    #expect(state(status: .buffering).mode == .buffering)
    #expect(state(status: .idle).mode == .idle)
    #expect(state(kind: .ad).mode == .ad)
    #expect(state(kind: .episode).mode == .episode)
    #expect(state(isActive: false).mode == .remote)
    #expect(state(loggedIn: false).mode == .notConnected)
}

@Test("quand plusieurs états s'appliquent, l'île affiche le premier dans l'ordre de priorité")
func modePriority() {
    #expect(state(setupDone: false, soloist: .stopped).mode == .configuration)
    #expect(state(soloist: .stopped, loggedIn: false).mode == .stopped)
    #expect(state(soloist: .expired, loggedIn: false).mode == .expired)
    #expect(state(loggedIn: false, isActive: false).mode == .notConnected)
    #expect(state(isActive: false, status: .idle).mode == .remote)
    #expect(state(status: .idle, kind: .ad).mode == .idle)
    #expect(state(status: .buffering, kind: .ad).mode == .buffering)
    #expect(state(status: .paused, kind: .ad).mode == .ad)
    #expect(state(status: .paused, kind: .episode).mode == .episode)
}

@Test("le message passager affiche le mot de l'état")
func flashWords() {
    #expect(state().mode.flashWord == "Lecture")
    #expect(state(status: .paused).mode.flashWord == "En pause")
    #expect(state(status: .buffering).mode.flashWord == "Chargement…")
    #expect(state(kind: .ad).mode.flashWord == "Pub")
    #expect(state(kind: .episode).mode.flashWord == "Balado")
    #expect(state(isActive: false).mode.flashWord == "Sur un autre appareil")
    #expect(state(loggedIn: false).mode.flashWord == "Pas connecté")
    #expect(state(status: .idle).mode.flashWord == "Rien en lecture")
    #expect(state(soloist: .stopped).mode.flashWord == "Lecteur arrêté")
    #expect(state(soloist: .expired).mode.flashWord == "Mise à jour requise")
    #expect(state(setupDone: false).mode.flashWord == nil)
}

@Test("au survol, les états sans lecture montrent leur message et leur bouton")
func messages() {
    #expect(IslandMessage(mode: .idle) == IslandMessage(glyph: "music.note", title: "Rien en lecture",
                                                        text: "Reprends ta dernière écoute.", action: .resume))
    #expect(IslandMessage(mode: .notConnected)?.glyph == "dot.radiowaves.left.and.right")
    #expect(IslandMessage(mode: .notConnected)?.title == "Connecte minispot à Spotify")
    #expect(IslandMessage(mode: .notConnected)?.action == nil)
    #expect(IslandMessage(mode: .stopped)?.title == "Le lecteur s’est arrêté")
    #expect(IslandMessage(mode: .stopped)?.action == .restart)
    #expect(IslandMessage(mode: .expired)?.title == "Mise à jour requise")
    #expect(IslandMessage(mode: .expired)?.action == .retryUpdate)
    #expect(IslandMessage(mode: .playing) == nil)
    #expect(MessageAction.resume.label == "Reprendre")
    #expect(MessageAction.restart.label == "Relancer")
    #expect(MessageAction.retryUpdate.label == "Réessayer la mise à jour")
}
