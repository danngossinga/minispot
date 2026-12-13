import Foundation
import Testing
@testable import MinispotCore

@Test("au premier lancement, l'assistant liste 7 étapes et commence par installer Soloist")
func firstLaunchSteps() {
    let wizard = Wizard(facts: SetupFacts())
    #expect(wizard.steps.map(\.title) == [
        "Installer Soloist", "Créer ta clé Soloist", "Créer ton app Spotify", "Autoriser le réseau local",
        "Choisir minispot dans Spotify", "Afficher tes playlists", "Raccourcis clavier (facultatif)",
    ])
    #expect(wizard.current == .soloist)
    #expect(wizard.canFinish == false)
}

@Test("chaque étape se coche dès que minispot la détecte faite")
func stepsCheckThemselves() {
    var facts = SetupFacts()
    facts.soloistInstalled = true
    facts.keySaved = true
    let wizard = Wizard(facts: facts)
    #expect(wizard.status(of: .soloist) == .done("Soloist 2.0 installé, signature de Spotify vérifiée"))
    #expect(wizard.status(of: .key) == .done("Clé enregistrée"))
    #expect(wizard.status(of: .app) == .todo)
    #expect(wizard.current == .app)
}

@Test("« Plus tard » et « Passer » marquent l'étape passée, et la configuration peut finir")
func optionalStepsCanBeSkipped() {
    var facts = SetupFacts()
    facts.soloistInstalled = true
    facts.keySaved = true
    facts.clientID = ClientID("0123456789abcdef0123456789abcdef")
    facts.networkAllowed = true
    facts.paired = true
    facts.web = .skipped
    facts.shortcuts = .skipped
    let wizard = Wizard(facts: facts)
    #expect(wizard.status(of: .web) == .skipped("Afficher tes playlists (passé)"))
    #expect(wizard.status(of: .shortcuts) == .skipped("Raccourcis clavier (passé)"))
    #expect(wizard.current == nil)
    #expect(wizard.canFinish)
}

@Test("toutes les étapes faites cochent leurs libellés et permettent « Commencer l'écoute »")
func allDone() {
    var facts = SetupFacts()
    facts.soloistInstalled = true
    facts.keySaved = true
    facts.clientID = ClientID("0123456789ABCDEF0123456789abcdef")
    facts.networkAllowed = true
    facts.paired = true
    facts.web = .connected
    facts.shortcuts = .enabled
    let wizard = Wizard(facts: facts)
    #expect(wizard.steps.map(\.status) == [
        .done("Soloist 2.0 installé, signature de Spotify vérifiée"), .done("Clé enregistrée"),
        .done("App Spotify enregistrée"), .done("Réseau local autorisé"), .done("Connecté à Spotify"),
        .done("Playlists accessibles"), .done("Raccourcis activés"),
    ])
    #expect(wizard.canFinish)
}

@Test("les étapes obligatoires ne se passent pas")
func requiredStepsBlockFinish() {
    var facts = SetupFacts()
    facts.soloistInstalled = true
    facts.keySaved = true
    facts.clientID = ClientID("0123456789abcdef0123456789abcdef")
    facts.networkAllowed = true
    facts.web = .skipped
    facts.shortcuts = .skipped
    let wizard = Wizard(facts: facts)
    #expect(wizard.current == .connect)
    #expect(wizard.canFinish == false)
}

@Test("un Client ID doit avoir 32 caractères hexadécimaux")
func clientIDValidation() {
    #expect(ClientID("0123456789abcdef0123456789abcdef")?.value == "0123456789abcdef0123456789abcdef")
    #expect(ClientID("  0123456789abcdef0123456789abcdef\n")?.value == "0123456789abcdef0123456789abcdef")
    #expect(ClientID("0123456789abcdef0123456789abcde") == nil)
    #expect(ClientID("0123456789abcdef0123456789abcdeg") == nil)
}

@Test("une clé vide affiche « Colle d'abord ta clé »")
func emptyKey() {
    #expect(SoloistKey.parse("   \n") == .failure(.empty))
    #expect(SoloistKeyError.empty.message == "Colle d’abord ta clé")
    #expect(SoloistKey.parse(" abc123 \n") == .success(SoloistKey(value: "abc123")))
}

@Test("tant que la configuration n'est pas finie, toute commande de lecture est refusée")
func playbackRefusedDuringSetup() {
    var player = PlayerState()
    player.loggedIn = true
    player.isActive = true
    #expect(AppState(setupDone: false, soloist: .running, player: player).acceptsPlaybackCommands == false)
    #expect(AppState(setupDone: true, soloist: .running, player: player).acceptsPlaybackCommands)
}

@Test("« Commencer l'écoute » reprend la dernière écoute, ou ouvre les playlists s'il n'y a rien à reprendre")
func startListening() {
    var player = PlayerState()
    #expect(SetupFinish.action(for: player) == .openPlaylists)
    player.item = Entity(uri: "spotify:track:1", kind: .track, name: "Titre A")
    #expect(SetupFinish.action(for: player) == .resume)
}

@Test("au repos, Soloist envoie un titre vide : « Commencer l'écoute » ouvre les playlists")
func idleSnapshotHasNothingToResume() {
    let idle = #"{"type":"playback_state","status":"idle","is_active":false,"item":{"uri":"","entity_type":"","decorations":{}},"available_actions":{"shuffle":{}}}"#
    var player = PlayerState()
    player.apply(SoloistWire.event(from: Data(idle.utf8)))
    #expect(player.item == nil)
    #expect(SetupFinish.action(for: player) == .openPlaylists)
}
