import CryptoKit
import Foundation
import Testing
@testable import MinispotCore

private struct CommandFailed: Error { let command: String }

private func run(_ tool: String, _ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CommandFailed(command: tool) }
}

/// A Mac with minispot 0.1.0 in its Applications folder, quarantined like an app a browser downloaded, and a GitHub
/// whose zips the test makes and signs for real.
@MainActor
private final class Mac {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("minispot-mac-\(UUID().uuidString)")
    var applications: URL { home.appendingPathComponent("Applications") }
    var app: URL { applications.appendingPathComponent("minispot.app") }
    let github = FakeGitHub(nil)
    let clock = Clock()
    let island: IslandModel
    let web = FakeWeb()
    var opened: [String] = []
    var restarts = 0
    var updatingAtRestart: Bool?
    private(set) var updates: MinispotUpdates!

    init() throws {
        island = model(clock: clock)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        try makeApp("0.1.0", in: applications)
        try run("/usr/bin/xattr", "-w", "com.apple.quarantine", "0081;00000000;Safari;", app.path)
        let installer = MinispotInstaller(downloader: web, app: app)
        updates = MinispotUpdates(current: AppVersion("0.1.0"), transport: github, island: island, announced: nil, remember: { _ in },
                                  install: { try await installer.install($0) },
                                  openPage: { [unowned self] in self.opened.append($0.absoluteString) },
                                  restart: { [unowned self] in self.restarts += 1; self.updatingAtRestart = self.updates.updating })
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appendingPathComponent("Applications").path)
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    func makeApp(_ version: String, id: String = "io.github.danngossinga.minispot", in folder: URL) throws -> URL {
        let app = folder.appendingPathComponent("minispot.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: contents.appendingPathComponent("MacOS/minispot"))
        try Data("icône".utf8).write(to: contents.appendingPathComponent("Resources/icone.txt"))
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "minispot", "CFBundlePackageType": "APPL",
                                   "CFBundleShortVersionString": version]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }

    /// Publishes 0.2.0; the zip may hold another version, another app, or an app changed after it was signed.
    func publish(holding version: String = "0.2.0", id: String = "io.github.danngossinga.minispot", tampered: Bool = false,
                 digest: String? = nil, withDigest: Bool = true, from host: String = "https://github.com/danngossinga/minispot") throws {
        let build = home.appendingPathComponent("build-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let app = try makeApp(version, id: id, in: build)
        if tampered { try Data("autre".utf8).write(to: app.appendingPathComponent("Contents/Resources/icone.txt")) }
        let zip = build.appendingPathComponent("minispot-0.2.0.zip")
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, zip.path)
        let sha = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        web.files["\(host)/releases/download/v0.2.0/minispot-0.2.0.zip"] = zip
        github.reply = latest("v0.2.0", digest: withDigest ? digest ?? "sha256:\(sha)" : nil, from: host)
    }

    var installedVersion: String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    var isQuarantined: Bool { getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 }
}

private final class FakeWeb: FileDownloading, @unchecked Sendable {
    var files: [String: URL] = [:]
    func download(from url: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        guard let file = files[url.absoluteString] else { throw URLError(.notConnectedToInternet) }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }
}

@MainActor
@Test("« Mettre à jour minispot vers 0.2.0 » remplace l'app par celle de GitHub, sans la quarantaine de l'ancienne, puis relance minispot")
func updatesItself() async throws {
    let mac = try Mac()
    try mac.publish()
    _ = await mac.updates.check()
    #expect(mac.installedVersion == "0.1.0")
    #expect(mac.isQuarantined)
    await mac.updates.update()
    #expect(mac.installedVersion == "0.2.0")
    #expect(mac.isQuarantined == false)
    #expect(mac.restarts == 1)
    #expect(mac.updatingAtRestart == true)
    #expect(mac.opened == [])
    #expect(try FileManager.default.contentsOfDirectory(atPath: mac.applications.path) == ["minispot.app"])
}

@MainActor
@Test("autant de mises à jour en même temps que le Mac a de cœurs finissent toutes, au lieu de se bloquer les unes les autres")
func simultaneousUpdatesAllFinish() async throws {
    let macs = try (0..<ProcessInfo.processInfo.activeProcessorCount).map { _ in try Mac() }
    for mac in macs { try mac.publish() }
    await withTaskGroup(of: Void.self) { group in
        for mac in macs { group.addTask { await mac.updates.update() } }
    }
    #expect(macs.allSatisfy { $0.installedVersion == "0.2.0" })
}

@MainActor
@Test("une mise à jour qui échoue laisse minispot 0.1.0 intact et ouvert, le dit, et la commande redevient active", arguments: [
    "hors ligne", "empreinte différente", "autre version dans le zip", "autre app dans le zip", "app modifiée après sa signature",
])
func failedUpdateLeavesTheAppAlone(_ problem: String) async throws {
    let mac = try Mac()
    switch problem {
    case "hors ligne": try mac.publish(); mac.web.files = [:]
    case "empreinte différente": try mac.publish(digest: "sha256:" + String(repeating: "0", count: 64))
    case "autre version dans le zip": try mac.publish(holding: "0.1.9")
    case "autre app dans le zip": try mac.publish(id: "com.exemple.autre")
    default: try mac.publish(tampered: true)
    }
    _ = await mac.updates.check()
    await mac.updates.update()
    #expect(mac.installedVersion == "0.1.0")
    #expect(mac.isQuarantined)
    #expect(mac.island.toast == "La mise à jour de minispot a échoué")
    #expect(mac.updates.updating == false)
    #expect(mac.updates.available?.version.description == "0.2.0")
    #expect(mac.restarts == 0)
    #expect(mac.opened == [])
    #expect(try FileManager.default.contentsOfDirectory(atPath: mac.applications.path) == ["minispot.app"])
}

@MainActor
@Test("quand minispot ne peut pas se remplacer, ou que la version n'a pas d'empreinte sûre, la commande ouvre la page de 0.2.0", arguments: [
    "dossier protégé", "sans empreinte", "empreinte d'un autre type", "zip hébergé ailleurs",
])
func opensThePageWhenItCannotReplaceItself(_ reason: String) async throws {
    let mac = try Mac()
    switch reason {
    case "dossier protégé":
        try mac.publish()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: mac.applications.path)
    case "sans empreinte": try mac.publish(withDigest: false)
    case "empreinte d'un autre type": try mac.publish(digest: "md5:68cc331a")
    default: try mac.publish(from: "https://exemple.com/danngossinga/minispot")
    }
    _ = await mac.updates.check()
    let page = try #require(mac.updates.available?.page.absoluteString)
    await mac.updates.update()
    #expect(mac.opened == [page])
    #expect(page.hasSuffix("/releases/tag/v0.2.0"))
    #expect(mac.installedVersion == "0.1.0")
    #expect(mac.restarts == 0)
    #expect(mac.island.toast == nil)
    #expect(mac.updates.updating == false)
}

@MainActor
@Test("« Mettre à jour minispot » sans version connue vérifie tout de suite : « minispot est déjà à jour », ou « Impossible de joindre GitHub » s'il ne répond pas")
func clickWithNothingKnownAnswers() async throws {
    let answers: [(reply: (Int, String)?, toast: String)] = [
        (latest("v0.1.0"), "minispot est déjà à jour"),
        (nil, "Impossible de joindre GitHub"),
        ((503, "Service Unavailable"), "Impossible de joindre GitHub"),
        ((403, #"{"message":"API rate limit exceeded"}"#), "Impossible de joindre GitHub"),
    ]
    for (reply, toast) in answers {
        let mac = try Mac()
        mac.github.reply = reply
        await mac.updates.update()
        #expect(mac.island.toast == toast)
        #expect(mac.updates.updating == false)
        #expect(mac.restarts == 0)
    }
}

@MainActor
@Test("« Mettre à jour minispot » sans version connue qui trouve 0.2.0 l'installe sans second clic, et sans l'annoncer")
func clickInstallsWhatItFinds() async throws {
    let mac = try Mac()
    try mac.publish()
    mac.clock.now += 5
    await mac.updates.update()
    #expect(mac.installedVersion == "0.2.0")
    #expect(mac.restarts == 1)
    #expect(mac.island.layout.shape == .collapsed)
}
