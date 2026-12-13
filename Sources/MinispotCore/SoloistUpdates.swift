import Foundation
import Observation

/// What a look at the official download address found.
public enum UpdateCheck: Sendable, Equatable {
    case newer, upToDate
    /// Offline, or the installed build could not be read: nothing can be said.
    case unknown
}

/// Keeps Soloist up to date: one automatic attempt per run, between two listens; a forced install when Soloist has
/// expired. Checking, installing and restarting are handed in, so the rules can be tried without a real download.
@MainActor
@Observable
public final class SoloistUpdates {
    public private(set) var installing = false
    /// What the last look at the download address found, until an install brings Soloist up to date.
    public private(set) var lastCheck: UpdateCheck?
    /// Off, nothing installs by itself, not even once Soloist has expired: the island warns and a click installs.
    public var automatic = true { didSet { island.automaticUpdates = automatic } }

    private let island: IslandModel
    @ObservationIgnored private let check: @MainActor () async -> UpdateCheck
    @ObservationIgnored private let install: @MainActor () async throws -> Void
    @ObservationIgnored private let recover: @MainActor () async -> Void
    @ObservationIgnored private let wait: @MainActor () async -> Void
    private var autoTried = false
    private var attempted = 0
    private var checking = false

    /// - Parameters:
    ///   - install: downloads, swaps and restarts Soloist; throws when any of it fails.
    ///   - recover: brings Soloist back after a failed install.
    ///   - wait: the pause between two looks at whether the listen is over.
    public init(island: IslandModel, check: @escaping @MainActor () async -> UpdateCheck,
                install: @escaping @MainActor () async throws -> Void, recover: @escaping @MainActor () async -> Void,
                wait: @escaping @MainActor () async -> Void) {
        self.island = island
        self.check = check
        self.install = install
        self.recover = recover
        self.wait = wait
    }

    public func launched() async {
        lastCheck = await check()
        guard lastCheck == .newer else { return }
        await installAutomatically()
    }

    public func daysLeftReported(_ days: Int) async {
        island.reportDaysLeft(days)
        if days <= ExpiryBadge.warningDays { await installAutomatically() }
    }

    public func expired() async {
        if automatic { await installNow() }
    }

    /// « Mettre à jour Soloist »: asked for, so it installs at once, even during a listen.
    public func updateFromMenu() async {
        guard !busy else { return }
        checking = true
        lastCheck = await check()
        checking = false
        switch lastCheck {
        case .newer: await installNow(saysWhenItFails: true)
        case .upToDate: island.show("Soloist est déjà à jour")
        case .unknown, nil: island.show("Impossible de joindre le serveur de Soloist")
        }
    }

    /// Checked again, it catches up at once with what it would have done: install an expired Soloist, or try
    /// between two listens when the expiry is near.
    public func setAutomatic(_ on: Bool) async {
        automatic = on
        guard on else { return }
        if island.state.soloist == .expired {
            await installNow()
        } else if let days = island.daysLeft, days <= ExpiryBadge.warningDays {
            await installAutomatically()
        }
    }

    /// Checking or installing: « Mettre à jour Soloist » waits for it to finish.
    public var busy: Bool { installing || checking }

    /// The greyed line at the top of the menu; nil when nothing sure can be said.
    public var statusLine: String? {
        if busy { return "Mise à jour de Soloist en cours…" }
        switch island.state.soloist {
        case .expired: return "Soloist expiré"
        case .stopped: return "Soloist arrêté"
        case .running: break
        }
        if let days = island.daysLeft, days <= ExpiryBadge.warningDays { return "Soloist expire dans \(days) j" }
        return lastCheck == .upToDate ? "Soloist à jour" : nil
    }

    /// The amber pill or the message's button.
    public func retry() async {
        island.updateFailed = false
        await installNow(saysWhenItFails: !automatic)
    }

    private func installAutomatically() async {
        guard automatic, !installing, !autoTried else { return }
        autoTried = true
        let before = attempted
        while attempted == before, !UpdatePolicy.canInstallNow(player: island.state.player) { await wait() }
        if automatic, attempted == before { await installNow() }
    }

    private func installNow(saysWhenItFails: Bool = false) async {
        guard !installing else { return }
        installing = true
        attempted += 1
        defer { installing = false }
        do {
            try await install()
            lastCheck = .upToDate
            island.updateFailed = false
            island.daysLeft = nil
        } catch {
            island.updateFailed = true
            if saysWhenItFails { island.show("La mise à jour de Soloist a échoué") }
            if island.state.soloist != .expired { await recover() }
        }
    }
}
