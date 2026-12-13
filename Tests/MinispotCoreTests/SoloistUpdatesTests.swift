import Foundation
import Testing
@testable import MinispotCore

/// A pretend download address and installer: counts what was installed and when.
@MainActor
final class FakeUpdates {
    var found = UpdateCheck.newer
    var installFails = false
    var installs: [String] = []
    var attempts = 0
    var holdsCheck = false
    var heldCheck: CheckedContinuation<Void, Never>?
    var recovered = 0
    var onWait: () -> Void = {}
    var duringInstall: () -> Void = {}
    /// Set, a wait holds until the test opens it, so the test decides what happens meanwhile.
    var holdsWait = false
    var heldWait: CheckedContinuation<Void, Never>?

    func updates(for island: IslandModel) -> SoloistUpdates {
        SoloistUpdates(island: island, check: {
                           if self.holdsCheck { await withCheckedContinuation { self.heldCheck = $0 } }
                           return self.found
                       },
                       install: {
                           self.attempts += 1
                           self.duringInstall()
                           if self.installFails { throw InstallError.notSignedBySpotify }
                           self.installs.append(island.state.player.status == .playing ? "pendant l'écoute" : "entre deux écoutes")
                       },
                       recover: { self.recovered += 1 },
                       wait: {
                           if self.holdsWait { await withCheckedContinuation { self.heldWait = $0 } } else { self.onWait() }
                       })
    }
}

@MainActor
private func playing(_ clock: Clock = Clock()) -> IslandModel {
    model(clock: clock)
}

@MainActor
@Test("au lancement, une version plus récente s'installe une fois l'écoute finie, puis l'île oublie les jours restants")
func newerVersionWaitsForTheListen() async {
    let island = playing()
    island.reportDaysLeft(5)
    let fake = FakeUpdates()
    fake.onWait = { island.receive(.playbackChanged(.paused)) }
    await fake.updates(for: island).launched()
    #expect(fake.installs == ["entre deux écoutes"])
    #expect(island.daysLeft == nil)
}

@MainActor
@Test("Soloist à 5 jours et la vérification du lancement ne font qu'une seule tentative automatique par lancement")
func oneAutomaticAttemptPerRun() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    await updates.launched()
    await updates.daysLeftReported(5)
    #expect(fake.installs == ["entre deux écoutes"])
}

@MainActor
@Test("Soloist expiré s'installe tout de suite, même pendant une écoute")
func expiredInstallsAtOnce() async {
    let island = playing()
    let fake = FakeUpdates()
    await fake.updates(for: island).expired()
    #expect(fake.installs == ["pendant l'écoute"])
}

@MainActor
@Test("une mise à jour ratée allume la pastille et relance Soloist, sauf s'il a expiré")
func failedUpdateShowsThePill() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    island.reportDaysLeft(5)
    let fake = FakeUpdates()
    fake.installFails = true
    await fake.updates(for: island).daysLeftReported(5)
    #expect(island.expiryBadge == "5 j")
    #expect(fake.recovered == 1)

    let expired = playing()
    expired.setSoloistHealth(.expired)
    let other = FakeUpdates()
    other.installFails = true
    await other.updates(for: expired).expired()
    #expect(expired.updateFailed)
    #expect(other.recovered == 0)
}

@MainActor
@Test("mise à jour automatique décochée : rien ne se télécharge, mais « Mise à jour dans 5 j » et la pastille « 5 j » préviennent")
func automaticOffOnlyWarns() async {
    let clock = Clock()
    let island = playing(clock)
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    updates.automatic = false
    await updates.launched()
    clock.now = 2000
    await updates.daysLeftReported(5)
    #expect(fake.installs == [])
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))
    #expect(island.expiryBadge == "5 j")
    await updates.retry()
    #expect(fake.installs == ["entre deux écoutes"])
}

@MainActor
@Test("mise à jour automatique décochée : Soloist expiré attend un clic sur « Mettre à jour »")
func automaticOffExpiredAsksToUpdate() async {
    let island = playing()
    island.setSoloistHealth(.expired)
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    updates.automatic = false
    await updates.expired()
    #expect(fake.installs == [])
    #expect(island.message == IslandMessage(glyph: "arrow.down.circle.fill", title: "Mise à jour requise",
                                            text: "Soloist a dépassé ses 90 jours.", action: .update))
    #expect(MessageAction.update.label == "Mettre à jour")
}

@MainActor
@Test("décocher la mise à jour automatique pendant qu'elle attend la fin de l'écoute l'annule")
func uncheckingCancelsAWaitingUpdate() async {
    let island = playing()
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    fake.onWait = {
        updates.automatic = false
        island.receive(.playbackChanged(.paused))
    }
    await updates.launched()
    #expect(fake.installs == [])
}

@MainActor
@Test("« Mettre à jour Soloist » installe tout de suite, même pendant une écoute, puis Soloist est à jour")
func menuUpdateInstallsAtOnce() async {
    let island = playing()
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    await updates.updateFromMenu()
    #expect(fake.installs == ["pendant l'écoute"])
    #expect(updates.statusLine == "Soloist à jour")
}

@MainActor
@Test("« Mettre à jour Soloist » sans version plus récente dit « Soloist est déjà à jour » et ne télécharge rien")
func menuUpdateWhenUpToDate() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.found = .upToDate
    await fake.updates(for: island).updateFromMenu()
    #expect(fake.installs == [])
    #expect(island.toast == "Soloist est déjà à jour")
}

@MainActor
@Test("« Mettre à jour Soloist » qui échoue le dit, et la ligne d'état revient à ce qu'elle disait")
func menuUpdateFails() async {
    let island = playing()
    island.reportDaysLeft(5)
    let fake = FakeUpdates()
    fake.installFails = true
    let updates = fake.updates(for: island)
    await updates.updateFromMenu()
    #expect(island.toast == "La mise à jour de Soloist a échoué")
    #expect(updates.statusLine == "Soloist expire dans 5 j")
    #expect(fake.recovered == 1)
}

@MainActor
@Test("pendant qu'une mise à jour automatique attend la fin de l'écoute, « Mettre à jour Soloist » reste actif, installe tout de suite, et rien ne s'installe une deuxième fois")
func menuUpdateWhileAutomaticWaits() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.holdsWait = true
    let updates = fake.updates(for: island)
    let automatic = Task { await updates.launched() }
    while fake.heldWait == nil { await Task.yield() }
    #expect(updates.installing == false)
    #expect(updates.statusLine == nil)
    await updates.updateFromMenu()
    island.receive(.playbackChanged(.paused))
    fake.holdsWait = false
    fake.heldWait?.resume()
    await automatic.value
    #expect(fake.installs == ["pendant l'écoute"])
}

@MainActor
@Test("la ligne d'état dit « Soloist à jour », « Soloist expire dans 5 j », « Mise à jour de Soloist en cours… », « Soloist arrêté » ou « Soloist expiré », dans cet ordre de priorité")
func statusLineTexts() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: island)
    #expect(updates.statusLine == nil)
    await updates.launched()
    #expect(updates.statusLine == "Soloist à jour")
    island.reportDaysLeft(5)
    #expect(updates.statusLine == "Soloist expire dans 5 j")
    island.setSoloistHealth(.stopped)
    #expect(updates.statusLine == "Soloist arrêté")
    island.setSoloistHealth(.expired)
    #expect(updates.statusLine == "Soloist expiré")

    let other = playing()
    let busy = FakeUpdates()
    let menu = busy.updates(for: other)
    var lineDuringInstall: String?
    busy.duringInstall = { lineDuringInstall = menu.statusLine }
    await menu.updateFromMenu()
    #expect(lineDuringInstall == "Mise à jour de Soloist en cours…")
}

@MainActor
@Test("recocher la mise à jour automatique après un avertissement laisse sa chance à la tentative automatique suivante")
func recheckingAutomaticKeepsItsAttempt() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    updates.automatic = false
    await updates.daysLeftReported(5)
    updates.automatic = true
    await updates.daysLeftReported(4)
    #expect(fake.installs == ["entre deux écoutes"])
}

@MainActor
@Test("mise à jour automatique décochée, la vérification du lancement renseigne quand même « Soloist à jour », sans rien télécharger")
func automaticOffStillChecks() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: island)
    updates.automatic = false
    await updates.launched()
    #expect(updates.statusLine == "Soloist à jour")
    #expect(fake.installs == [])
}

@MainActor
@Test("recocher la mise à jour automatique quand Soloist a expiré l'installe tout de suite ; à 5 jours, entre deux écoutes")
func recheckingAutomaticCatchesUp() async {
    let island = playing()
    island.setSoloistHealth(.expired)
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    updates.automatic = false
    await updates.expired()
    await updates.setAutomatic(true)
    #expect(fake.installs == ["pendant l'écoute"])

    let warned = playing()
    warned.receive(.playbackChanged(.paused))
    let other = FakeUpdates()
    let later = other.updates(for: warned)
    later.automatic = false
    await later.daysLeftReported(5)
    await later.setAutomatic(true)
    #expect(other.installs == ["entre deux écoutes"])
}

@MainActor
@Test("pendant que « Mettre à jour Soloist » interroge le serveur, la commande est déjà grisée et la ligne dit « Mise à jour de Soloist en cours… »")
func menuUpdateBusyWhileChecking() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.holdsCheck = true
    let updates = fake.updates(for: island)
    let menu = Task { await updates.updateFromMenu() }
    while fake.heldCheck == nil { await Task.yield() }
    #expect(updates.busy)
    #expect(updates.statusLine == "Mise à jour de Soloist en cours…")
    fake.holdsCheck = false
    fake.heldCheck?.resume()
    await menu.value
    #expect(updates.busy == false)
}

@MainActor
@Test("mise à jour automatique décochée, un clic sur « Mettre à jour » qui échoue le dit")
func manualRetryFailureIsSaid() async {
    let island = playing()
    island.setSoloistHealth(.expired)
    let fake = FakeUpdates()
    fake.installFails = true
    let updates = fake.updates(for: island)
    updates.automatic = false
    await updates.retry()
    #expect(island.toast == "La mise à jour de Soloist a échoué")
}

@MainActor
@Test("une mise à jour demandée au menu qui échoue pendant qu'une mise à jour automatique attend ne provoque pas un deuxième téléchargement")
func failedMenuUpdateEndsTheWaitingOne() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.holdsWait = true
    fake.installFails = true
    let updates = fake.updates(for: island)
    let automatic = Task { await updates.launched() }
    while fake.heldWait == nil { await Task.yield() }
    await updates.updateFromMenu()
    island.receive(.playbackChanged(.paused))
    fake.holdsWait = false
    fake.heldWait?.resume()
    await automatic.value
    #expect(fake.attempts == 1)
}
