import AppKit
import AuthenticationServices
import MinispotCore
import Observation

enum KeyPhase { case instructions, waitingForCopy, manual }

@MainActor
@Observable
final class AppController: NSObject {
    static let downloadsPage = URL(string: "https://developer.spotify.com/personal/documentation/soloist/reference/downloads-and-updates")!
    static let keyPage = URL(string: "https://developer.spotify.com/dashboard/soloist")!
    static let dashboard = URL(string: "https://developer.spotify.com/dashboard")!

    let engine: SoloistEngine
    let island: IslandModel
    private(set) var updates: SoloistUpdates!
    private(set) var minispot: MinispotUpdates!
    private(set) var auth: SpotifyAuth?
    private(set) var webAPI: WebAPI?

    var installProgress: String?
    var installFraction = 0.0
    /// Set while a copied key is read and handed to Soloist.
    var keyReading = false
    var installError: String?
    var waitingForManualDownload = false
    var keyPhase = KeyPhase.instructions
    var keyError: String?
    var clientIDError: String?
    var networkDenied = false
    var networkWaiting = false
    var webWaiting = false
    var webError: String?
    var accent = NSColor(calibratedRed: 0.11, green: 0.73, blue: 0.33, alpha: 1)
    /// The row at the top of each list when it was last left, so a panel reopens where it was.
    @ObservationIgnored var scrollTops: [String: AnyHashable] = [:]

    private let defaults = UserDefaults.standard
    private let downloader = URLSessionDownloader()
    private let networkProbe = LocalNetworkProbe()
    private var manualWatch: Timer?
    private var authSession: ASWebAuthenticationSession?
    private var webSignedIn = false
    private var rejectedDownloads: Set<String> = []
    private var pendingDownload: (name: String, size: Int)?
    private let hotKeys = HotKeys()
    private let nowPlaying = NowPlaying()

    /// The version `bundle.sh` wrote into the app, empty when it runs unbundled.
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// When the server's copy that is installed was uploaded; none for an archive downloaded by hand.
    private static let soloistCopyKey = "installedSoloistModified"

    /// The app's one controller, for the island colours that follow the cover.
    static weak var shared: AppController?

    /// The pretend player of the « états » mode, or nil in normal use.
    private let demo: DemoEngine?

    init(demo: DemoEngine? = nil) {
        self.demo = demo
        let webBox = WebAPIBox()
        engine = SoloistEngine { uri, offset in
            guard let api = await webBox.api else { throw AuthError.signedOut }
            switch offset {
            case .index(let index): try await api.play(contextURI: uri, index: index, deviceName: SoloistEngine.deviceName)
            case .track(let track): try await api.play(contextURI: uri, fromTrack: track, deviceName: SoloistEngine.deviceName)
            }
        }
        island = IslandModel(engine: demo ?? engine, setupDone: demo != nil || UserDefaults.standard.bool(forKey: "setupDone"),
                             notchWidth: IslandWindow.notchWidth(), clock: { Date().timeIntervalSince1970 })
        super.init()
        Self.shared = self
        updates = SoloistUpdates(island: island, check: { [unowned self] in await self.checkServer() },
                                 install: { [unowned self] in try await self.installNewest(beforeStop: $0) },
                                 recover: { [unowned self] in if !self.engine.isRunning { try? await self.engine.restart() } },
                                 wait: { try? await Task.sleep(for: .seconds(30)) })
        minispot = MinispotUpdates(current: AppVersion(Self.version), transport: URLSessionTransport(), island: island,
                                   announced: defaults.string(forKey: "announcedMinispotVersion"),
                                   remember: { [unowned self] in self.defaults.set($0, forKey: "announcedMinispotVersion") },
                                   install: { try await MinispotInstaller(downloader: URLSessionDownloader(), app: Bundle.main.bundleURL).install($0) },
                                   openPage: { NSWorkspace.shared.open($0) },
                                   restart: { [unowned self] in await self.restartForUpdate() })
        island.notchHeight = IslandWindow.notchHeight()
        island.deviceName = SoloistEngine.deviceName
        webBox.controller = self
        if let demo {
            webAPI = WebAPI(tokens: DemoTokens(), transport: DemoTransport())
            webSignedIn = true
            Task { [weak self] in
                for await event in demo.events { self?.receive(event) }
            }
            return
        }
        configureWeb()
        island.onVolume = { [defaults] in defaults.set($0, forKey: "volume") }
        engine.startingVolume = { StartingVolume.percent(remembered: UserDefaults.standard.object(forKey: "volume") as? Int) }
        island.receive(.volumeChanged(engine.startingVolume()))
        engine.onHealth = { [weak self] health in
            Task { @MainActor in
                guard let self else { return }
                self.island.setSoloistHealth(health)
                if health == .expired { await self.updates.expired() }
            }
        }
        engine.onDaysLeft = { [weak self] days in Task { @MainActor in await self?.updates.daysLeftReported(days) } }
        Task { [weak self] in
            guard let self else { return }
            for await event in engine.events { self.receive(event) }
        }
        nowPlaying.install(controller: self)
        if defaults.string(forKey: "shortcuts") == "enabled" { hotKeys.register(controller: self) }
    }

    // MARK: - Setup facts

    /// The setup facts live in UserDefaults and on disk, which SwiftUI does not observe: every change to one
    /// bumps this so the wizard moves to the next step.
    private var factsRevision = 0

    private func recordFact(_ value: Any?, forKey key: String) {
        defaults.set(value, forKey: key)
        factsRevision += 1
    }

    var facts: SetupFacts {
        _ = factsRevision
        var facts = SetupFacts()
        facts.soloistInstalled = engine.isInstalled
        facts.keySaved = defaults.bool(forKey: "keySaved")
        facts.clientID = defaults.string(forKey: "clientID").flatMap(ClientID.init)
        facts.networkAllowed = defaults.bool(forKey: "networkAllowed")
        facts.paired = island.state.player.loggedIn
        facts.web = webSignedIn ? .connected : defaults.bool(forKey: "webSkipped") ? .skipped : nil
        switch defaults.string(forKey: "shortcuts") {
        case "enabled": facts.shortcuts = .enabled
        case "skipped": facts.shortcuts = .skipped
        default: facts.shortcuts = nil
        }
        return facts
    }

    var wizard: Wizard { Wizard(facts: facts) }

    func launch() {
        guard demo == nil else { return }
        Task {
            if engine.isInstalled && defaults.bool(forKey: "keySaved") { try? await engine.start() }
            await updates.run()
        }
        Task { await minispot.run { try? await Task.sleep(for: .seconds($0)) } }
    }

    func quit() async {
        guard demo == nil else { return }
        await engine.stop()
    }

    /// The new minispot is in place: quits this one once Soloist is not being installed, and has macOS open the new one
    /// when this process is gone, so two minispots never share a Soloist.
    private func restartForUpdate() async {
        await updates.close()
        while installProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/bin/sh")
        opener.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; exec open "$2""#, "sh",
                            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? opener.run()
        // From the run loop, not from this main-actor task, which would keep terminate waiting for ever.
        RunLoop.main.perform { NSApp.terminate(nil) }
    }

    /// Asks the player for its queue; the pretend player sends its own.
    func refreshQueue() async {
        if let demo { demo.resendQueue() } else { await engine.refreshQueue() }
    }

    // MARK: - Wizard steps

    func installSoloist() {
        installError = nil
        installProgress = "Connexion au serveur de Spotify…"
        installFraction = 0
        Task {
            do {
                try await downloadAndInstall(progress: { step in
                    Task { @MainActor in self.installProgress = step.text; self.installFraction = step.fraction }
                })
                factsRevision += 1
                installProgress = nil
            } catch let error as InstallError {
                installProgress = nil
                installError = error.message
            } catch {
                installProgress = nil
                installError = "Le téléchargement a échoué. Vérifie ta connexion, ou télécharge Soloist depuis la page de Spotify."
            }
        }
    }

    func downloadManually() {
        NSWorkspace.shared.open(Self.downloadsPage)
        waitingForManualDownload = true
        installError = nil
        manualWatch?.invalidate()
        manualWatch = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.lookForManualDownload() }
        }
    }

    private func lookForManualDownload() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Paths.downloads.path)) ?? []
        // A browser can create the final file before the bytes arrive: wait until its size holds still.
        guard let name = names.first(where: { ManualDownload.isSoloistArchive($0) && !rejectedDownloads.contains($0 + "#\(size(of: $0))") }) else { return }
        let bytes = size(of: name)
        guard bytes > 0, pendingDownload?.name == name, pendingDownload?.size == bytes else {
            pendingDownload = (name, bytes)
            return
        }
        pendingDownload = nil
        let archive = Paths.downloads.appendingPathComponent(name)
        do {
            _ = try makeInstaller().install(fromArchive: archive)
            defaults.removeObject(forKey: Self.soloistCopyKey)
            factsRevision += 1
        } catch let error as InstallError {
            installError = error.message
            rejectedDownloads.insert(name + "#\(bytes)")
            return
        } catch {
            installError = "Impossible d’installer cette archive."
            rejectedDownloads.insert(name + "#\(bytes)")
            return
        }
        manualWatch?.invalidate()
        manualWatch = nil
        waitingForManualDownload = false
        installError = nil
    }

    private func size(of name: String) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: Paths.downloads.appendingPathComponent(name).path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    func openKeyPage() {
        NSWorkspace.shared.open(Self.keyPage)
        keyPhase = .waitingForCopy
        keyError = nil
    }

    func keyCopied() {
        let pasteboard = NSPasteboard.general
        keyReading = true
        saveKey(pasteboard.string(forType: .string) ?? "") { pasteboard.clearContents() }
    }

    func saveKey(_ raw: String, onSaved: @escaping () -> Void = {}) {
        switch SoloistKey.parse(raw) {
        case .failure(.empty):
            keyReading = false
            island.show(SoloistKeyError.empty.message)
        case .failure(let error):
            keyReading = false
            keyError = error.message
        case .success(let key):
            keyError = nil
            Task {
                // Soloist locks its data folder while it runs, so a new key needs it stopped.
                await engine.stop()
                defer { keyReading = false }
                if await SoloistEngine.saveKey(key) {
                    onSaved()
                    recordFact(true, forKey: "keySaved")
                    keyPhase = .instructions
                    try? await engine.restart()
                    island.tick()
                } else {
                    keyError = SoloistKeyError.rejected.message
                    if defaults.bool(forKey: "keySaved") { try? await engine.restart() }
                }
            }
        }
    }

    /// Lets the user replace a key Soloist cannot log in with.
    func changeKey() {
        recordFact(false, forKey: "keySaved")
        keyPhase = .instructions
        island.tick()
    }

    func saveClientID(_ raw: String) {
        guard let id = ClientID(raw) else {
            clientIDError = "Un Client ID compte 32 caractères (chiffres et lettres de a à f)."
            return
        }
        clientIDError = nil
        recordFact(id.value, forKey: "clientID")
        configureWeb()
        island.tick()
    }

    func allowLocalNetwork() {
        networkWaiting = true
        networkDenied = false
        networkProbe.check { [weak self] answer in
            guard let self else { return }
            self.networkWaiting = false
            switch answer {
            case .allowed:
                self.recordFact(true, forKey: "networkAllowed")
                self.networkProbe.cancel()
            case .denied:
                self.networkDenied = true
            }
            self.island.tick()
        }
    }

    func openLocalNetworkSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
    }

    func connectWeb() {
        guard let clientID = defaults.string(forKey: "clientID").flatMap(ClientID.init), let auth else { return }
        webError = nil
        webWaiting = true
        let verifier = PKCE.makeVerifier()
        let state = UUID().uuidString
        let url = SpotifyAuth.authorizeURL(clientID: clientID, challenge: PKCE.challenge(for: verifier), state: state)
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: SpotifyAuth.callbackScheme) { [weak self] callback, error in
            Task { @MainActor in
                guard let self else { return }
                self.webWaiting = false
                guard error == nil, let callback,
                      let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
                      items.first(where: { $0.name == "state" })?.value == state,
                      let code = items.first(where: { $0.name == "code" })?.value
                else {
                    if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        self.webError = "Spotify n’a pas autorisé minispot."
                    }
                    return
                }
                do {
                    try await auth.exchange(code: code, verifier: verifier)
                    self.webSignedIn = true
                    self.recordFact(false, forKey: "webSkipped")
                    self.island.tick()
                } catch let failure as AuthError {
                    self.webError = failure.message
                } catch {
                    self.webError = "La connexion à Spotify a échoué."
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        session.start()
    }

    func skipWeb() {
        recordFact(true, forKey: "webSkipped")
        island.tick()
    }

    func enableShortcuts() {
        hotKeys.register(controller: self)
        recordFact("enabled", forKey: "shortcuts")
        island.tick()
    }

    func skipShortcuts() {
        recordFact("skipped", forKey: "shortcuts")
        island.tick()
    }

    func finishSetup() {
        guard wizard.canFinish else { return }
        recordFact(true, forKey: "setupDone")
        Task { await island.finishSetup() }
    }

    // MARK: - Web API

    var isWebSignedIn: Bool { webSignedIn }

    private func configureWeb() {
        guard let clientID = defaults.string(forKey: "clientID").flatMap(ClientID.init) else { return }
        let store = KeychainTokenStore()
        let auth = SpotifyAuth(clientID: clientID, store: store, transport: URLSessionTransport())
        self.auth = auth
        webAPI = WebAPI(tokens: auth, transport: URLSessionTransport())
        webSignedIn = store.refreshToken() != nil
    }

    func webSignedOut() {
        webSignedIn = false
    }

    // MARK: - Soloist lifecycle

    func restartSoloist() {
        if let demo { demo.recover(island); return }
        Task { try? await engine.restart() }
    }

    func retryUpdate() {
        if let demo { island.updateFailed = false; island.reportDaysLeft(90); demo.recover(island); return }
        Task { await updates.retry() }
    }

    private func checkServer() async -> UpdateCheck {
        guard engine.isInstalled, let build = SoloistEngine.installedBuild(),
              let modified = try? await downloader.lastModified(of: SoloistInstaller.downloadURL) else { return .unknown }
        let installed = defaults.object(forKey: Self.soloistCopyKey) as? Date
        return build.isOlder(thanServerCopyModifiedAt: modified, installedCopyModifiedAt: installed) ? .newer : .upToDate
    }

    private func installNewest(beforeStop: @MainActor () throws -> Void) async throws {
        try await downloadAndInstall(progress: { _ in }, beforeSwap: {
            try await beforeStop()
            await self.engine.stop()
        })
        try await engine.restart()
    }

    /// Notes which copy of the server's file is installed, so the next check compares that copy rather than a date.
    private func downloadAndInstall(progress: @escaping @Sendable (InstallStep) -> Void, beforeSwap: () async throws -> Void = {}) async throws {
        let modified = try? await downloader.lastModified(of: SoloistInstaller.downloadURL)
        _ = try await makeInstaller().install(progress: progress, beforeSwap: beforeSwap)
        defaults.set(modified, forKey: Self.soloistCopyKey)
    }

    private func makeInstaller() -> SoloistInstaller {
        SoloistInstaller(downloader: URLSessionDownloader(), extractor: TarExtractor(),
                         signature: CodeSignatureChecker(), installDirectory: Paths.binDirectory)
    }

    // MARK: - Playback

    private func receive(_ event: PlaybackEvent) {
        let previousCover = island.state.player.item?.coverURL
        island.receive(event)
        if case .authState(true, _) = event { island.tick() }
        if let cover = island.state.player.item?.coverURL, cover != previousCover { updateAccent(from: cover) }
        if demo == nil { nowPlaying.update(from: island) }
    }

    private func updateAccent(from cover: String) {
        guard let url = URL(string: cover) else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data), let color = image.accentColor() else { return }
            accent = color
        }
    }

    func perform(_ action: MessageAction) {
        switch action {
        case .resume: Task { await island.tap(.playPause) }
        case .restart: restartSoloist()
        case .retryUpdate: retryUpdate()
        }
    }
}

extension AppController: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.windows.first { $0.isVisible } ?? NSWindow() }
    }
}

/// Lets the engine reach the Web API that the controller creates after it.
final class WebAPIBox: @unchecked Sendable {
    weak var controller: AppController?
    @MainActor var api: WebAPI? { controller?.webAPI }
}
