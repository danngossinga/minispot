import Foundation
import Observation

/// What a look at the official download address found.
public enum UpdateCheck: Sendable, Equatable {
    case newer, upToDate
    /// Offline, or the installed build could not be read: nothing can be said.
    case unknown
}

/// Keeps Soloist up to date by itself: looks for a newer version at launch and every day, installs it between two
/// listens, and at once when Soloist has expired. Checking, installing and restarting are handed in, so the rules can
/// be tried without a real download.
@MainActor
@Observable
public final class SoloistUpdates {
    static let checkInterval = 24 * 3600.0
    /// Sooner after a failure, but never less: whatever asks, two automatic tries stay this far apart.
    static let retryInterval = 3600.0

    public private(set) var installing = false

    private let island: IslandModel
    @ObservationIgnored private let clock: () -> Double
    @ObservationIgnored private let check: @MainActor () async -> UpdateCheck
    @ObservationIgnored private let install: @MainActor (_ beforeStop: @MainActor () throws -> Void) async throws -> Void
    @ObservationIgnored private let recover: @MainActor () async -> Void
    @ObservationIgnored private let wait: @MainActor () async -> Void
    private var lastTry = -Double.infinity
    private var lastInstall = -Double.infinity
    private var nextCheck = -Double.infinity
    private var checking = false
    private var attempted = 0
    private var closed = false
    @ObservationIgnored private var installEnded: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - install: downloads, swaps and restarts Soloist; throws when any of it fails. It calls `beforeStop` once the
    ///     download is done and gives up, Soloist still running, if that throws.
    ///   - recover: brings Soloist back after a failed install.
    ///   - wait: the pause between two looks at whether a check is due or the listen is over.
    public init(island: IslandModel, clock: @escaping () -> Double = { Date().timeIntervalSince1970 },
                check: @escaping @MainActor () async -> UpdateCheck,
                install: @escaping @MainActor (_ beforeStop: @MainActor () throws -> Void) async throws -> Void,
                recover: @escaping @MainActor () async -> Void,
                wait: @escaping @MainActor () async -> Void) {
        self.island = island
        self.clock = clock
        self.check = check
        self.install = install
        self.recover = recover
        self.wait = wait
    }

    /// Keeps Soloist up to date until the task is cancelled.
    public func run() async {
        while !Task.isCancelled {
            await checkIfDue()
            await wait()
        }
    }

    /// Before minispot quits for its own update: waits for the install under way, and starts no other.
    public func close() async {
        closed = true
        if installing { await withCheckedContinuation { installEnded.append($0) } }
    }

    func checkIfDue() async {
        guard !closed, !checking, clock() >= nextCheck else { return }
        if island.state.soloist == .expired { return await installNow() }
        checking = true
        defer { checking = false }
        let before = attempted
        let found = await check()
        // An install went ahead meanwhile, for an expired Soloist or a click: it has set the next check itself.
        guard attempted == before else { return }
        switch found {
        case .upToDate:
            island.updateFailed = false
            schedule(after: Self.checkInterval)
        case .unknown:
            island.updateFailed = true
            schedule(after: Self.retryInterval)
        case .newer:
            while attempted == before, listening { await wait() }
            if attempted == before { await installNow(cuttingListens: false) }
        }
    }

    public func daysLeftReported(_ days: Int) async {
        island.reportDaysLeft(days)
        guard days <= ExpiryBadge.warningDays else { return }
        nextCheck = min(nextCheck, lastTry + Self.retryInterval)
        await checkIfDue()
    }

    /// Nothing plays any more, so it installs at once. A server whose own copy has expired would otherwise have it
    /// reinstalled in a loop.
    public func expired() async {
        guard clock() >= lastInstall + Self.retryInterval else {
            nextCheck = min(nextCheck, lastInstall + Self.retryInterval)
            return
        }
        await installNow()
    }

    /// The amber pill or the message's button.
    public func retry() async {
        island.updateFailed = false
        await installNow()
    }

    /// A Soloist that stopped for good mid-song still says « playing », but nothing is heard any more.
    private var listening: Bool { island.state.soloist == .running && !UpdatePolicy.canInstallNow(player: island.state.player) }

    private func schedule(after delay: Double) {
        lastTry = clock()
        nextCheck = lastTry + delay
    }

    private struct ListenStarted: Error {}

    private func installNow(cuttingListens: Bool = true) async {
        guard !installing, !closed else { return }
        installing = true
        attempted += 1
        lastInstall = clock()
        defer {
            installing = false
            installEnded.forEach { $0.resume() }
            installEnded = []
        }
        do {
            try await install { if !cuttingListens, listening { throw ListenStarted() } }
            island.updateFailed = false
            island.daysLeft = nil
            schedule(after: Self.checkInterval)
        } catch is ListenStarted {
            schedule(after: Self.retryInterval)
        } catch {
            island.updateFailed = true
            schedule(after: Self.retryInterval)
            if island.state.soloist != .expired { await recover() }
        }
    }
}
