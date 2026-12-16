import Foundation
import Testing
@testable import MinispotCore

@Test("une app construite sur ce Mac compte selon son numéro : 0.1.0-3-gabc1234 passe après 0.1.0 et avant 0.2.0, 0.0.0-dev avant toute version publiée")
func versionsCompareByNumber() throws {
    let release = try #require(AppVersion("0.1.0"))
    let local = try #require(AppVersion("0.1.0-3-gabc1234"))
    let next = try #require(AppVersion("v0.2.0"))
    let untagged = try #require(AppVersion("0.0.0-dev"))
    #expect(local > release)
    #expect(local < next)
    #expect(untagged < release)
    #expect(!(release > release))
    #expect(next.description == "0.2.0")
    #expect(AppVersion("") == nil)
}

/// GitHub as minispot sees it: one answer to « what is the latest release? », and the questions asked.
final class FakeGitHub: HTTPTransport, @unchecked Sendable {
    var reply: (Int, String)?
    var asked: [String] = []
    init(_ reply: (Int, String)?) { self.reply = reply }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        asked.append(request.url!.absoluteString)
        guard let (status, body) = reply else { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), status)
    }
}

func latest(_ tag: String, zip: String? = nil, digest: String? = nil, from host: String = "https://github.com/danngossinga/minispot") -> (Int, String) {
    let name = zip ?? "minispot-\(tag.dropFirst()).zip"
    let digest = digest.map { "\"digest\":\"\($0)\"," } ?? ""
    return (200, """
    {"tag_name":"\(tag)","html_url":"https://github.com/danngossinga/minispot/releases/tag/\(tag)","prerelease":false,
     "assets":[{"name":"\(name)",\(digest)"browser_download_url":"\(host)/releases/download/\(tag)/\(name)"}]}
    """)
}

@MainActor
private final class Remembered { var versions: [String] = [] }

@MainActor
private func updates(_ current: String, _ github: FakeGitHub, island: IslandModel, announced: String? = nil,
                     remembered: Remembered = Remembered()) -> MinispotUpdates {
    MinispotUpdates(current: AppVersion(current), transport: github, island: island, announced: announced,
                    remember: { remembered.versions.append($0) }, install: { _ in }, openPage: { _ in }, restart: {})
}

@MainActor
@Test("minispot 0.1.0 qui trouve 0.2.0 publiée avec son zip la propose au menu, l'annonce dans l'île et revérifie dans 24 h")
func newerReleaseIsOfferedAndAnnounced() async throws {
    let clock = Clock()
    let island = model(clock: clock)
    let github = FakeGitHub(latest("v0.2.0"))
    let remembered = Remembered()
    let checker = updates("0.1.0", github, island: island, remembered: remembered)
    clock.now += 5
    let next = await checker.check()
    #expect(github.asked == ["https://api.github.com/repos/danngossinga/minispot/releases/latest"])
    #expect(checker.available?.version.description == "0.2.0")
    #expect(checker.available?.page.absoluteString == "https://github.com/danngossinga/minispot/releases/tag/v0.2.0")
    #expect(island.layout.shape == .flash("minispot 0.2.0 disponible"))
    #expect(remembered.versions == ["0.2.0"])
    #expect(next == 86_400)
}

@MainActor
@Test("sans version plus récente, avec 0.2.0 encore sans zip, ou GitHub injoignable, minispot ne propose rien ; il revérifie dans 1 h s'il n'a pas pu joindre GitHub, sinon dans 24 h")
func nothingNewerIsNotOffered() async throws {
    let cases: [(current: String, reply: (Int, String)?, next: Double)] = [
        ("0.1.0", latest("v0.1.0"), 86_400),
        ("0.1.0-3-gabc1234", latest("v0.1.0"), 86_400),
        ("0.1.0", latest("v0.2.0", zip: "notes.txt"), 86_400),
        ("0.1.0", nil, 3_600),
        ("0.1.0", (503, "Service Unavailable"), 3_600),
    ]
    for (current, reply, expected) in cases {
        let clock = Clock()
        let island = model(clock: clock)
        let checker = updates(current, FakeGitHub(reply), island: island)
        clock.now += 5
        let next = await checker.check()
        #expect(checker.available == nil, "\(current) \(reply.map { "\($0.0)" } ?? "hors ligne")")
        #expect(island.layout.shape == .collapsed)
        #expect(next == expected, "\(current) \(reply.map { "\($0.0)" } ?? "hors ligne")")
    }
    let island = model()
    let checker = updates("0.1.0", FakeGitHub(latest("v0.2.0")), island: island)
    _ = await checker.check()
    #expect(checker.available?.version.description == "0.2.0")
}

@MainActor
@Test("après une relance, 0.2.0 déjà annoncée reste dans le menu sans s'annoncer dans l'île ; 0.3.0 s'annonce à son tour")
func eachVersionIsAnnouncedOnce() async throws {
    let clock = Clock()
    let island = model(clock: clock)
    let github = FakeGitHub(latest("v0.2.0"))
    let remembered = Remembered()
    let checker = updates("0.1.0", github, island: island, announced: "0.2.0", remembered: remembered)
    clock.now += 5
    _ = await checker.check()
    #expect(checker.available?.version.description == "0.2.0")
    #expect(island.layout.shape == .collapsed)
    github.reply = latest("v0.3.0")
    clock.now += 86_400
    _ = await checker.check()
    #expect(checker.available?.version.description == "0.3.0")
    #expect(island.layout.shape == .flash("minispot 0.3.0 disponible"))
    clock.now += 86_400
    _ = await checker.check()
    #expect(island.layout.shape == .collapsed)
    #expect(remembered.versions == ["0.3.0"])
}

@MainActor
@Test("« Mise à jour dans 5 j » et « minispot 0.2.0 disponible » à annoncer en même temps s'affichent l'un après l'autre")
func twoNoticesShowOneAfterTheOther() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now += 5
    island.reportDaysLeft(5)
    island.reportNewVersion("0.2.0")
    #expect(island.layout.shape == .flash("Mise à jour dans 5 j"))
    clock.now += 2.6
    #expect(island.layout.shape == .flash("minispot 0.2.0 disponible"))
    clock.now += 2.6
    #expect(island.layout.shape == .collapsed)
}

@MainActor
@Test("en mode « états », la scène « minispot 0.2.0 disponible » l'annonce chaque fois qu'on la choisit, sans rien demander à GitHub ni rien retenir")
func pretendNewerReleaseForTheStates() throws {
    let clock = Clock()
    let island = model(clock: clock)
    let github = FakeGitHub(nil)
    let remembered = Remembered()
    let checker = updates("0.1.0", github, island: island, remembered: remembered)
    let release = MinispotRelease(version: try #require(AppVersion("0.2.0")),
                                  page: try #require(URL(string: "https://github.com/danngossinga/minispot/releases")), zip: nil)
    clock.now += 5
    checker.pretend(release)
    #expect(checker.available == release)
    #expect(island.layout.shape == .flash("minispot 0.2.0 disponible"))
    clock.now += 5
    checker.pretend(release)
    #expect(island.layout.shape == .flash("minispot 0.2.0 disponible"))
    checker.pretend(nil)
    #expect(checker.available == nil)
    #expect(github.asked.isEmpty)
    #expect(remembered.versions.isEmpty)
}

@MainActor
private final class Waits { var seconds: [Double] = [] }

@MainActor
@Test("minispot vérifie au lancement puis attend le délai rendu avant de revérifier")
func checksAtLaunchThenAfterEachDelay() async {
    let github = FakeGitHub(latest("v0.1.0"))
    let checker = updates("0.1.0", github, island: model())
    let waits = Waits()
    await checker.run { seconds in
        waits.seconds.append(seconds)
        if waits.seconds.count == 2 { withUnsafeCurrentTask { $0?.cancel() } }
    }
    #expect(github.asked.count == 2)
    #expect(waits.seconds == [86_400, 86_400])
}

@MainActor
@Test("une version que minispot ne sait pas lire, comme une app lancée hors de son paquet, ne demande rien à GitHub")
func unreadableVersionNeverAsks() async {
    let unreadable = FakeGitHub(latest("v0.2.0"))
    await updates("", unreadable, island: model()).run { _ in withUnsafeCurrentTask { $0?.cancel() } }
    #expect(unreadable.asked.isEmpty)
    let readable = FakeGitHub(latest("v0.2.0"))
    await Task { await updates("0.1.0", readable, island: model()).run { _ in withUnsafeCurrentTask { $0?.cancel() } } }.value
    #expect(readable.asked.count == 1)
}

@MainActor
@Test("un message déjà affiché pendant un chargement ne fait pas passer le suivant sous l'annonce du nouveau titre : « minispot 0.2.0 disponible » s'affiche après elle")
func noticeAfterAnAnnouncementWaitsForIt() {
    let clock = Clock()
    let island = model(clock: clock)
    clock.now = 2000
    island.receive(.playbackChanged(.buffering))
    clock.now = 2003
    island.reportDaysLeft(5)
    clock.now = 2006.6
    island.receive(.trackChanged(Entity(uri: "spotify:track:b", kind: .track, name: "Titre B",
                                        creators: [Entity.Creator(uri: nil, name: "Artiste B")])))
    clock.now = 2006.7
    island.reportNewVersion("0.2.0")
    clock.now = 2009.7
    #expect(island.layout.shape == .flash("minispot 0.2.0 disponible"))
}

@MainActor
@Test("pendant la configuration, au survol ou panneau ouvert, la version trouvée est proposée dans le menu mais pas encore annoncée ni retenue : elle s'annonce à la vérification suivante, île repliée")
func announcementWaitsForTheCollapsedIsland() async {
    let clock = Clock()
    let island = model(setupDone: false, clock: clock)
    let remembered = Remembered()
    let checker = updates("0.1.0", FakeGitHub(latest("v0.2.0")), island: island, remembered: remembered)
    clock.now += 5
    _ = await checker.check()
    #expect(checker.available?.version.description == "0.2.0")
    #expect(remembered.versions.isEmpty)
    await island.finishSetup()
    island.pointerEntered()
    clock.now += 86_400
    _ = await checker.check()
    #expect(remembered.versions.isEmpty)
    island.pointerExited()
    clock.now += 86_400
    _ = await checker.check()
    #expect(island.layout.shape == .flash("minispot 0.2.0 disponible"))
    #expect(remembered.versions == ["0.2.0"])
}

@MainActor
@Test("si la dernière version redevient 0.1.0 (0.2.0 retirée), le menu ne propose plus 0.2.0 ; GitHub injoignable ou qui refuse de répondre ne retire rien")
func withdrawnReleaseIsNoLongerOffered() async {
    let github = FakeGitHub(latest("v0.2.0"))
    let checker = updates("0.1.0", github, island: model())
    _ = await checker.check()
    #expect(checker.available?.version.description == "0.2.0")
    github.reply = latest("v0.1.0")
    _ = await checker.check()
    #expect(checker.available == nil)
    github.reply = latest("v0.2.0")
    _ = await checker.check()
    github.reply = nil
    _ = await checker.check()
    github.reply = (403, #"{"message":"API rate limit exceeded"}"#)
    _ = await checker.check()
    #expect(checker.available?.version.description == "0.2.0")
}

@MainActor
@Test("0.3.0 retirée après avoir été annoncée : 0.2.0, déjà annoncée avant elle, revient dans le menu sans s'annoncer une deuxième fois")
func olderVersionIsNotAnnouncedAgain() async {
    let clock = Clock()
    let github = FakeGitHub(nil)
    let remembered = Remembered()
    let checker = updates("0.1.0", github, island: model(clock: clock), remembered: remembered)
    for tag in ["v0.2.0", "v0.3.0", "v0.2.0"] {
        github.reply = latest(tag)
        clock.now += 86_400
        _ = await checker.check()
    }
    #expect(checker.available?.version.description == "0.2.0")
    #expect(remembered.versions == ["0.2.0", "0.3.0"])
}
