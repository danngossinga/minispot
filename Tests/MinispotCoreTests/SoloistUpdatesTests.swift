import Foundation
import Testing
@testable import MinispotCore

/// A pretend download address and installer: counts what was installed and when, on a clock the test moves.
@MainActor
final class FakeUpdates {
    var now = 1000.0
    var checks = 0
    var found = UpdateCheck.newer
    var installFails = false
    var installs: [String] = []
    var attempts = 0
    var holdsCheck = false
    var heldCheck: CheckedContinuation<Void, Never>?
    var recovered = 0
    var onWait: () -> Void = {}
    var duringDownload: () -> Void = {}
    var holdsInstall = false
    var heldInstall: CheckedContinuation<Void, Never>?
    /// Set, a wait holds until the test opens it, so the test decides what happens meanwhile.
    var holdsWait = false
    var heldWait: CheckedContinuation<Void, Never>?

    func updates(for island: IslandModel) -> SoloistUpdates {
        SoloistUpdates(island: island, clock: { self.now }, check: {
                           self.checks += 1
                           if self.holdsCheck { await withCheckedContinuation { self.heldCheck = $0 } }
                           return self.found
                       },
                       install: { beforeStop in
                           self.attempts += 1
                           self.duringDownload()
                           try beforeStop()
                           if self.holdsInstall { await withCheckedContinuation { self.heldInstall = $0 } }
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
    await fake.updates(for: island).checkIfDue()
    #expect(fake.installs == ["entre deux écoutes"])
    #expect(island.daysLeft == nil)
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
@Test("minispot vérifie Soloist au lancement puis 24 h plus tard, pas avant, et installe la version publiée entre-temps")
func checksAgainAfterADay() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: island)
    await updates.checkIfDue()
    #expect(fake.checks == 1)
    fake.found = .newer
    fake.now += 23 * 3600
    await updates.checkIfDue()
    #expect(fake.installs == [])
    fake.now += 3600
    await updates.checkIfDue()
    #expect(fake.installs == ["entre deux écoutes"])
    fake.now += 3600
    await updates.checkIfDue()
    #expect(fake.checks == 2)
}

@MainActor
@Test("serveur injoignable ou installation ratée : minispot réessaie 1 h plus tard, jamais avant, même si Soloist annonce 5 jours entre-temps")
func retriesAnHourLater() async {
    for offline in [true, false] {
        let island = playing()
        island.receive(.playbackChanged(.paused))
        let fake = FakeUpdates()
        fake.found = offline ? .unknown : .newer
        fake.installFails = !offline
        let updates = fake.updates(for: island)
        await updates.checkIfDue()
        fake.found = .newer
        fake.installFails = false
        fake.now += 59 * 60
        await updates.checkIfDue()
        await updates.daysLeftReported(5)
        #expect(fake.installs == [], "\(offline ? "injoignable" : "installation ratée")")
        fake.now += 60
        await updates.checkIfDue()
        #expect(fake.installs == ["entre deux écoutes"], "\(offline ? "injoignable" : "installation ratée")")
    }
}

@MainActor
@Test("Soloist qui annonce 5 jours fait vérifier tout de suite, 5 h après la dernière vérification ; sans version plus récente, rien ne se réinstalle et aucune pastille n'apparaît")
func nearExpiryChecksAtOnceButNeverReinstalls() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: island)
    await updates.checkIfDue()
    fake.now += 5 * 3600
    await updates.daysLeftReported(5)
    #expect(fake.checks == 2)
    #expect(fake.attempts == 0)
    #expect(island.expiryBadge == nil)
    fake.found = .newer
    fake.now += 5 * 3600
    await updates.daysLeftReported(4)
    #expect(fake.installs == ["entre deux écoutes"])
}

@MainActor
@Test("à 5 jours, un serveur injoignable allume la pastille « 5 j » ; elle s'éteint quand une vérification ne trouve rien à installer. À 40 jours, aucune pastille")
func unreachableNearExpiryShowsThePill() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.found = .unknown
    let updates = fake.updates(for: island)
    island.reportDaysLeft(40)
    await updates.checkIfDue()
    fake.now += 3600
    fake.found = .upToDate
    await updates.daysLeftReported(5)
    #expect(island.expiryBadge == nil)
    fake.now += 3600
    fake.found = .unknown
    await updates.daysLeftReported(5)
    #expect(island.expiryBadge == "5 j")
    fake.now += 3600
    fake.found = .upToDate
    await updates.checkIfDue()
    #expect(island.expiryBadge == nil)
}

@MainActor
@Test("Soloist encore expiré après son installation ne se réinstalle pas en boucle : minispot réessaie 1 h plus tard, sans attendre de version plus récente")
func expiredRetriesHourlyWithoutLooping() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: island)
    await updates.checkIfDue()
    fake.now += 10
    island.setSoloistHealth(.expired)
    await updates.expired()
    #expect(fake.attempts == 1)
    fake.now += 5
    await updates.expired()
    fake.now += 58 * 60
    await updates.checkIfDue()
    #expect(fake.attempts == 1)
    fake.now += 2 * 60
    await updates.checkIfDue()
    #expect(fake.attempts == 2)
}

@MainActor
@Test("un clic sur la pastille « 5 j » réessaie tout de suite, même pendant une écoute ; elle revient si l'essai échoue, et disparaît s'il réussit")
func pillRetriesAtOnce() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    let fake = FakeUpdates()
    fake.installFails = true
    let updates = fake.updates(for: island)
    await updates.daysLeftReported(5)
    island.receive(.playbackChanged(.playing))
    await updates.retry()
    #expect(fake.attempts == 2)
    #expect(island.expiryBadge == "5 j")
    fake.installFails = false
    await updates.retry()
    #expect(fake.installs == ["pendant l'écoute"])
    #expect(island.expiryBadge == nil)
}

@MainActor
@Test("avant de se fermer, minispot attend la fin d'une installation de Soloist en cours, et n'en commence plus d'autre")
func closingWaitsForTheInstall() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.holdsInstall = true
    let updates = fake.updates(for: island)
    let install = Task { await updates.expired() }
    while fake.heldInstall == nil { await Task.yield() }
    var closed = false
    let closing = Task { await updates.close(); closed = true }
    for _ in 0..<20 { await Task.yield() }
    #expect(closed == false)
    fake.holdsInstall = false
    fake.heldInstall?.resume()
    await install.value
    await closing.value
    #expect(fake.installs == ["pendant l'écoute"])
    await updates.retry()
    #expect(fake.attempts == 1)
}

@MainActor
@Test("minispot revérifie Soloist tout seul tant qu'il tourne")
func keepsCheckingWhileRunning() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: island)
    fake.onWait = {
        fake.now += 12 * 3600
        if fake.checks == 3 { withUnsafeCurrentTask { $0?.cancel() } }
    }
    await Task { await updates.run() }.value
    #expect(fake.checks == 3)
    #expect(fake.now == 1000 + 60 * 3600)
}

@MainActor
@Test("une vérification qui échoue juste avant que Soloist annonce 5 jours allume quand même la pastille « 5 j »")
func unreachableBeforeTheExpiryLineShowsThePill() async {
    let island = playing()
    let fake = FakeUpdates()
    fake.found = .unknown
    let updates = fake.updates(for: island)
    await updates.checkIfDue()
    await updates.daysLeftReported(5)
    #expect(island.expiryBadge == "5 j")
}

@MainActor
@Test("une écoute commencée pendant le téléchargement n'est pas coupée : la mise à jour attend 1 h et la fin de l'écoute, sans pastille ; un clic, lui, n'attend pas")
func listenStartedDuringTheDownloadIsNotCut() async {
    let island = playing()
    island.receive(.playbackChanged(.paused))
    island.reportDaysLeft(5)
    let fake = FakeUpdates()
    fake.duringDownload = { island.receive(.playbackChanged(.playing)) }
    let updates = fake.updates(for: island)
    await updates.checkIfDue()
    #expect(fake.attempts == 1)
    #expect(fake.installs == [])
    #expect(fake.recovered == 0)
    #expect(island.expiryBadge == nil)
    fake.duringDownload = {}
    fake.onWait = { island.receive(.playbackChanged(.paused)) }
    fake.now += 3600
    await updates.checkIfDue()
    #expect(fake.installs == ["entre deux écoutes"])
    island.receive(.playbackChanged(.playing))
    await updates.retry()
    #expect(fake.installs == ["entre deux écoutes", "pendant l'écoute"])
}

@MainActor
@Test("un Soloist qui s'est arrêté en pleine écoute reçoit sa mise à jour tout de suite : plus rien ne joue")
func stoppedSoloistDoesNotWait() async {
    let island = playing()
    let fake = FakeUpdates()
    let updates = fake.updates(for: island)
    var waits = 0
    fake.onWait = {
        waits += 1
        island.setSoloistHealth(.stopped)
        if waits == 5 { island.receive(.playbackChanged(.paused)) }
    }
    await updates.checkIfDue()
    #expect(waits == 1)
    #expect(fake.attempts == 1)
}

@MainActor
@Test("une fois minispot en train de se fermer pour sa mise à jour, il n'interroge plus le serveur de Soloist")
func closedNeverChecks() async {
    let fake = FakeUpdates()
    fake.found = .upToDate
    let updates = fake.updates(for: playing())
    await updates.close()
    await updates.checkIfDue()
    #expect(fake.checks == 0)
    let open = fake.updates(for: playing())
    await open.checkIfDue()
    #expect(fake.checks == 1)
}
