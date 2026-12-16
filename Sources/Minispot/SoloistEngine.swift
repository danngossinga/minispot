import Foundation
import MinispotCore
import SystemConfiguration

/// Runs the Soloist daemon minispot installed, and speaks its local WebSocket API.
final class SoloistEngine: PlaybackEngine, @unchecked Sendable {
    /// Read once: Soloist, the Web API and the instructions must all use the same name until minispot is relaunched.
    static let deviceName = DeviceName.text(macName: SCDynamicStoreCopyComputerName(nil, nil) as String?)

    let events: AsyncStream<PlaybackEvent>
    var onHealth: @Sendable (SoloistHealth) -> Void = { _ in }
    var onDaysLeft: @Sendable (Int) -> Void = { _ in }
    var startingVolume: @Sendable () -> Int = { StartingVolume.percent(remembered: nil) }

    private let continuation: AsyncStream<PlaybackEvent>.Continuation
    private let playAt: @Sendable (SpotifyURI, PlayOffset) async throws -> Void
    private let lock = NSLock()
    private var process: Process?
    private var socket: URLSessionWebSocketTask?
    private var supervisor = SoloistSupervisor()
    private var awaitingQueueReply = false
    private var launchGeneration = 0

    init(playAt: @escaping @Sendable (SpotifyURI, PlayOffset) async throws -> Void) {
        self.playAt = playAt
        (events, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
    }

    var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: Paths.soloistBinary.path) }

    var isRunning: Bool { locked { process?.isRunning ?? false } }

    func start() async throws {
        guard isInstalled else { return }
        if !isRunning { launchOrReport() }
    }

    func restart() async throws {
        let effect = locked { supervisor.userRestart() }
        onHealth(.running)
        if effect == .relaunch {
            await terminate(keepSupervisor: true)
            launchOrReport()
        }
    }

    func stop() async {
        locked { supervisor.stopRequested() }
        await terminate(keepSupervisor: true)
    }

    func play(context: SpotifyURI?, startAt index: Int?) async throws {
        if let context, let index {
            try await playAt(context, .index(index))
        } else {
            try await send(.play(uri: context))
        }
    }

    func play(context: SpotifyURI, fromTrack track: SpotifyURI) async throws {
        try await playAt(context, .track(track))
    }

    func pause() async throws { try await send(.pause) }
    func next() async throws { try await send(.skipNext) }
    func previous() async throws { try await send(.skipPrev) }
    func seek(to ms: Int) async throws { try await send(.seek(positionMs: ms)) }
    func setVolume(_ percent: Int) async throws { try await send(.setVolume(percent)) }
    func setShuffle(_ on: Bool) async throws { try await send(.setShuffle(on)) }
    func setRepeat(_ mode: RepeatMode) async throws {
        for command in SoloistCommand.repeatMode(mode) { try await send(command) }
    }
    func addToQueue(_ track: SpotifyURI) async throws { try await send(.addToQueue(uri: track)) }
    func activate() async throws { try await send(.activate) }

    func refreshQueue() async {
        locked { awaitingQueueReply = true }
        try? await send(.getQueue(limit: 50))
    }

    // MARK: - Process

    static func saveKey(_ key: SoloistKey) async -> Bool {
        await withCheckedContinuation { continuation in
            let setup = Process()
            setup.executableURL = Paths.soloistBinary
            setup.arguments = ["setup-api-key", "--data-dir", Paths.soloistData.path]
            let input = Pipe()
            setup.standardInput = input
            setup.standardOutput = FileHandle.nullDevice
            setup.standardError = FileHandle.nullDevice
            setup.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do {
                try FileManager.default.createDirectory(at: Paths.soloistData, withIntermediateDirectories: true)
                try setup.run()
                input.fileHandleForWriting.write(Data((key.value + "\n").utf8))
                try input.fileHandleForWriting.close()
            } catch {
                continuation.resume(returning: false)
            }
        }
    }

    static func installedBuild() -> SoloistBuild? {
        let version = Process()
        version.executableURL = Paths.soloistBinary
        version.arguments = ["--version"]
        let output = Pipe()
        version.standardOutput = output
        guard (try? version.run()) != nil else { return nil }
        version.waitUntilExit()
        return String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8).flatMap(SoloistBuild.init(versionOutput:))
    }

    /// A launch that cannot even start counts as a crash, so the island ends on « Relancer » instead of waiting.
    private func launchOrReport() {
        do {
            try launch()
        } catch {
            let (effect, health) = locked { (supervisor.launchFailed(), supervisor.health) }
            onHealth(health)
            if effect == .relaunch { launchOrReport() }
        }
    }

    /// A Soloist left behind by a minispot that crashed still holds the data folder: stop it first.
    private func stopLeftover() {
        let pidFile = Paths.soloistData.appendingPathComponent("soloist.pid")
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0,
              Self.executablePath(of: pid) == Paths.soloistBinary.resolvingSymlinksInPath().path else { return }
        kill(pid, SIGTERM)
        for _ in 0..<30 where kill(pid, 0) == 0 { usleep(100_000) }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }

    private func launch() throws {
        stopLeftover()
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: Paths.soloistData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: Paths.soloistCache, withIntermediateDirectories: true)
        let portFile = Paths.soloistData.appendingPathComponent("ws.port")
        try? fileManager.removeItem(at: portFile)

        let daemon = Process()
        daemon.executableURL = Paths.soloistBinary
        daemon.arguments = ["-n", Self.deviceName, "-D", Paths.soloistData.path, "-C", Paths.soloistCache.path, "--ws", "127.0.0.1:0",
                            "--initial-volume", String(startingVolume())]
        let output = Pipe()
        daemon.standardOutput = output
        daemon.standardError = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let text = String(data: handle.availableData, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") {
                if let days = SoloistLog.daysLeft(in: String(line)) { self?.onDaysLeft(days) }
            }
        }
        let generation = locked { () -> Int in
            launchGeneration += 1
            return launchGeneration
        }
        daemon.terminationHandler = { [weak self] finished in
            output.fileHandleForReading.readabilityHandler = nil
            self?.processExited(finished.terminationReason == .uncaughtSignal ? .signal(finished.terminationStatus) : .code(finished.terminationStatus),
                                generation: generation)
        }
        try daemon.run()
        locked { process = daemon }

        Task { [weak self] in
            for _ in 0..<150 {
                if let text = try? String(contentsOf: portFile, encoding: .utf8),
                   let port = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    self?.connect(port: port, generation: generation)
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private enum Exit { case code(Int32), signal(Int32) }

    private func processExited(_ exit: Exit, generation: Int) {
        let (effect, health, current) = locked { () -> (SupervisorEffect, SoloistHealth, Bool) in
            guard generation == launchGeneration else { return (.none, supervisor.health, false) }
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            process = nil
            switch exit {
            case .code(let code): return (supervisor.processExited(code: code), supervisor.health, true)
            case .signal(let signal): return (supervisor.processKilled(signal: signal), supervisor.health, true)
            }
        }
        guard current else { return }
        continuation.yield(.authState(loggedIn: false, isActive: false))
        onHealth(health)
        if effect == .relaunch { launchOrReport() }
    }

    private func terminate(keepSupervisor: Bool) async {
        let running = locked { () -> Process? in
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            launchGeneration += 1
            defer { process = nil }
            return process
        }
        guard let running, running.isRunning else { return }
        running.terminate()
        for _ in 0..<30 where running.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        if running.isRunning { kill(running.processIdentifier, SIGKILL) }
    }

    // MARK: - WebSocket

    private func connect(port: Int, generation: Int) {
        guard let url = URL(string: "ws://127.0.0.1:\(port)") else { return }
        let task = URLSession.shared.webSocketTask(with: url)
        let stale = locked { () -> Bool in
            guard generation == launchGeneration else { return true }
            socket = task
            return false
        }
        guard !stale else { return }
        task.resume()
        receive(on: task)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: data = Data()
                }
                self.handle(SoloistWire.event(from: data))
                self.receive(on: task)
            case .failure:
                break
            }
        }
    }

    private func handle(_ event: PlaybackEvent) {
        switch event {
        case .authState:
            locked { supervisor.connected() }
            onHealth(.running)
        case .queueChanged(let queue):
            let isReply = locked { () -> Bool in
                defer { awaitingQueueReply = false }
                return awaitingQueueReply
            }
            if !isReply && queue.upcoming.count >= 10 {
                Task { await refreshQueue() }
            }
        default:
            break
        }
        continuation.yield(event)
    }

    private func send(_ command: SoloistCommand) async throws {
        guard let socket = locked({ socket }) else { throw URLError(.notConnectedToInternet) }
        try await socket.send(.string(String(decoding: command.encoded(), as: UTF8.self)))
    }

    @discardableResult
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
