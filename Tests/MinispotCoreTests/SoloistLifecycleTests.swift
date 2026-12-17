import Foundation
import Testing
@testable import MinispotCore

@Test("Soloist arrêté de façon inattendue est relancé une fois, puis l'île affiche l'arrêt")
func restartOnceThenStop() {
    var supervisor = SoloistSupervisor()
    #expect(supervisor.processExited(code: 1) == .relaunch)
    #expect(supervisor.health == .running)
    #expect(supervisor.processExited(code: 1) == .none)
    #expect(supervisor.health == .stopped)
    #expect(AppState(setupDone: true, soloist: supervisor.health, player: PlayerState()).mode == .stopped)
}

@Test("Soloist démarre à 80 % la première fois, puis au dernier volume retenu, même à zéro")
func startingVolume() {
    #expect(StartingVolume.percent(remembered: nil) == 80)
    #expect(StartingVolume.percent(remembered: 30) == 30)
    #expect(StartingVolume.percent(remembered: 0) == 0)
}

@Test("un volume retenu hors de 0 à 100, que Soloist refuserait, redevient 80 %", arguments: [-1, 101, 150])
func unusableVolume(remembered: Int) {
    #expect(StartingVolume.percent(remembered: 100) == 100)
    #expect(StartingVolume.percent(remembered: remembered) == 80)
}

@Test("« Relancer » redonne une chance, et un lecteur redevenu sain retrouve sa relance automatique")
func manualRestartAndRecovery() {
    var supervisor = SoloistSupervisor()
    _ = supervisor.processExited(code: 1)
    _ = supervisor.processExited(code: 1)
    #expect(supervisor.userRestart() == .relaunch)
    #expect(supervisor.health == .running)
    supervisor.connected()
    #expect(supervisor.processExited(code: 1) == .relaunch)
}

@Test("le code de sortie 10 signale une version expirée, sans relance")
func expiredBuild() {
    var supervisor = SoloistSupervisor()
    #expect(supervisor.processExited(code: 10) == .none)
    #expect(supervisor.health == .expired)
    #expect(AppState(setupDone: true, soloist: supervisor.health, player: PlayerState()).mode == .expired)
}

@Test("quitter minispot arrête Soloist sans le relancer")
func quitDoesNotRelaunch() {
    var supervisor = SoloistSupervisor()
    supervisor.stopRequested()
    #expect(supervisor.processExited(code: 0) == .none)
    #expect(supervisor.processExited(code: 1) == .none)
}

@Test("les jours restants se lisent dans le journal de démarrage de Soloist")
func daysLeftFromLog() {
    #expect(SoloistLog.daysLeft(in: "[info] client expires in 89 days") == 89)
    #expect(SoloistLog.daysLeft(in: "client expires in 1 day") == 1)
    #expect(SoloistLog.daysLeft(in: "ws: listening on 127.0.0.1:55901") == nil)
}

@Test("la version installée donne sa date de compilation")
func buildDateFromVersion() throws {
    let build = try #require(SoloistBuild(versionOutput: "soloist 2.0.0.20 build 1796925724 (20261210) (g9ed23c064a) (macos/aarch64)"))
    #expect(build.version == "2.0.0.20")
    #expect(build.day == "20261210")
}

@Test("une version plus récente existe quand le serveur a été mis à jour après le jour de compilation")
func newerBuildDetection() throws {
    let build = try #require(SoloistBuild(versionOutput: "soloist 2.0.0.20 build 1796925724 (20261210) (g9ed23c064a) (macos/aarch64)"))
    let sameDay = try #require(HTTPDate.parse("Thu, 10 Dec 2026 18:29:49 GMT"))
    let later = try #require(HTTPDate.parse("Mon, 14 Dec 2026 09:00:00 GMT"))
    #expect(build.isOlder(thanServerCopyModifiedAt: sameDay) == false)
    #expect(build.isOlder(thanServerCopyModifiedAt: later))
}

@Test("la mise à jour attend la fin de l'écoute")
func updateWaitsBetweenListens() {
    var player = PlayerState()
    player.status = .playing
    #expect(UpdatePolicy.canInstallNow(player: player) == false)
    player.status = .paused
    #expect(UpdatePolicy.canInstallNow(player: player))
}

@Test("la pastille « 5 j » n'apparaît que si la mise à jour a échoué à 7 jours ou moins de l'expiration")
func expiryBadge() {
    #expect(ExpiryBadge.text(daysLeft: 5, updateFailed: true) == "5 j")
    #expect(ExpiryBadge.tooltip(daysLeft: 5) == "Soloist expire dans 5 jours")
    #expect(ExpiryBadge.text(daysLeft: 5, updateFailed: false) == nil)
    #expect(ExpiryBadge.text(daysLeft: 8, updateFailed: true) == nil)
    #expect(ExpiryBadge.text(daysLeft: 7, updateFailed: true) == "7 j")
}

@Test("un plantage par le signal 10 relance Soloist au lieu de demander une mise à jour")
func signalTenIsACrash() {
    var supervisor = SoloistSupervisor()
    #expect(supervisor.processKilled(signal: 10) == .relaunch)
    #expect(supervisor.health == .running)
}

@Test("si Soloist ne peut même pas redémarrer, l'île affiche « Le lecteur s'est arrêté »")
func relaunchThatCannotStart() {
    var supervisor = SoloistSupervisor()
    #expect(supervisor.processExited(code: 1) == .relaunch)
    #expect(supervisor.launchFailed() == .none)
    #expect(supervisor.health == .stopped)
}

@Test("le fichier que minispot a déjà installé n'est jamais « plus récent », même mis en ligne le lendemain de sa construction ; un autre, construit le même jour, l'est")
func installedCopyIsNeverNewer() throws {
    let build = try #require(SoloistBuild(versionOutput: "soloist 2.0.0.31 build 1797336107 (20261215) (g9ed23c064a) (macos/aarch64)"))
    let installed = try #require(HTTPDate.parse("Wed, 16 Dec 2026 00:34:44 GMT"))
    let laterThatDay = try #require(HTTPDate.parse("Wed, 16 Dec 2026 09:00:00 GMT"))
    #expect(build.isOlder(thanServerCopyModifiedAt: installed, installedCopyModifiedAt: installed) == false)
    #expect(build.isOlder(thanServerCopyModifiedAt: laterThatDay, installedCopyModifiedAt: installed))
    let sameDay = try #require(HTTPDate.parse("Tue, 15 Dec 2026 20:00:00 GMT"))
    let morning = try #require(HTTPDate.parse("Tue, 15 Dec 2026 12:30:00 GMT"))
    #expect(build.isOlder(thanServerCopyModifiedAt: sameDay, installedCopyModifiedAt: morning))
}
