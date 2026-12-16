import Foundation
import Observation

/// A minispot version, as GitHub tags it (`v0.2.0`) or as `bundle.sh` writes it in the app: `0.1.0` for a release,
/// `0.1.0-3-gabc1234` for a build three commits after it, `0.0.0-dev` for a build with no tag at all.
public struct AppVersion: Sendable, Comparable, CustomStringConvertible {
    let numbers: [Int]
    /// Commits since the tag: a local build comes after the release it was built from.
    let commitsAfter: Int

    public init?(_ raw: String) {
        let parts = raw.drop { $0 == "v" }.split(separator: "-", maxSplits: 1)
        guard let first = parts.first else { return nil }
        let numbers = first.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard numbers.count == 3, first.split(separator: ".", omittingEmptySubsequences: false).count == 3 else { return nil }
        self.numbers = numbers
        commitsAfter = parts.count == 2 ? parts[1].split(separator: "-").first.flatMap { Int($0) } ?? 0 : 0
    }

    /// The release number alone, as menus and download names show it.
    public var description: String { numbers.map(String.init).joined(separator: ".") }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.numbers + [a.commitsAfter]).lexicographicallyPrecedes(b.numbers + [b.commitsAfter])
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool {
        a.numbers == b.numbers && a.commitsAfter == b.commitsAfter
    }
}

/// A published minispot release: its number and its page on GitHub.
public struct MinispotRelease: Sendable, Equatable {
    public let version: AppVersion
    public let page: URL
    /// What minispot can install by itself; nil when the release has no digest to check the file against.
    public let zip: Zip?

    public struct Zip: Sendable, Equatable {
        let url: URL
        let sha256: String

        /// Only a file of this repository's releases, with the SHA-256 digest GitHub computes for it.
        init?(url: URL?, digest: String?) {
            guard let url, url.absoluteString.hasPrefix("https://github.com/danngossinga/minispot/releases/download/"),
                  let digest, digest.hasPrefix("sha256:") else { return nil }
            self.url = url
            sha256 = String(digest.dropFirst("sha256:".count))
        }
    }

    public init(version: AppVersion, page: URL, zip: Zip?) {
        self.version = version
        self.page = page
        self.zip = zip
    }

    /// The latest release as GitHub's API describes it; nil until its zip is attached, since the page would have
    /// nothing to download yet.
    init?(gitHubJSON data: Data) {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let browser_download_url: URL?
        }
        struct Latest: Decodable {
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        guard let latest = try? JSONDecoder().decode(Latest.self, from: data), let version = AppVersion(latest.tag_name),
              let asset = latest.assets.first(where: { $0.name == "minispot-\(version).zip" }) else { return nil }
        self.init(version: version, page: latest.html_url, zip: Zip(url: asset.browser_download_url, digest: asset.digest))
    }
}

/// Looks for a newer minispot on GitHub: the menu offers it, and the island announces each version once, even
/// across relaunches.
@MainActor
@Observable
public final class MinispotUpdates {
    public static let latestURL = URL(string: "https://api.github.com/repos/danngossinga/minispot/releases/latest")!
    public static let checkInterval = 24 * 3600.0
    /// Sooner after GitHub could not be reached, so a Mac that starts offline does not wait a whole day.
    public static let retryInterval = 3600.0

    public private(set) var available: MinispotRelease?
    /// From the click to the relaunch, or to a failure: the menu's command is greyed.
    public private(set) var updating = false

    @ObservationIgnored private let current: AppVersion?
    @ObservationIgnored private let transport: HTTPTransport
    @ObservationIgnored private let island: IslandModel
    /// The newest version announced so far: an older one that comes back after a withdrawal has had its turn.
    @ObservationIgnored private var announced: AppVersion?
    @ObservationIgnored private let remember: @MainActor (String) -> Void
    @ObservationIgnored private let install: @MainActor (MinispotRelease) async throws -> Void
    @ObservationIgnored private let openPage: @MainActor (URL) -> Void
    @ObservationIgnored private let restart: @MainActor () async -> Void

    /// - Parameters:
    ///   - install: replaces the app with the release; throws when any of it fails, the app then left as it was.
    ///   - restart: quits minispot and opens it again.
    public init(current: AppVersion?, transport: HTTPTransport, island: IslandModel, announced: String?,
                remember: @escaping @MainActor (String) -> Void,
                install: @escaping @MainActor (MinispotRelease) async throws -> Void,
                openPage: @escaping @MainActor (URL) -> Void, restart: @escaping @MainActor () async -> Void) {
        self.current = current
        self.transport = transport
        self.island = island
        self.announced = announced.flatMap(AppVersion.init)
        self.remember = remember
        self.install = install
        self.openPage = openPage
        self.restart = restart
    }

    /// Checks now, then again after each delay `check` returns, until the task is cancelled.
    public func run(sleep: @escaping (Double) async -> Void) async {
        guard current != nil else { return }
        while !Task.isCancelled { await sleep(await check()) }
    }

    /// Asks GitHub once and announces what is new; returns how many seconds to wait before asking again.
    public func check() async -> Double {
        let answer = await ask()
        // Announced only where it can be seen, so it is not used up while the island is open: the next check tries again.
        if answer == .read, let version = available?.version, announced.map({ version > $0 }) ?? true, island.showsNotices {
            announced = version
            remember(version.description)
            island.reportNewVersion(version.description)
        }
        return answer == .unreachable ? Self.retryInterval : Self.checkInterval
    }

    /// « Mettre à jour minispot »: installs the version the menu names or, when none is known, the one it finds now.
    public func update() async {
        guard !updating else { return }
        updating = true
        if available == nil, await ask() != .read {
            island.show("Impossible de joindre GitHub")
        } else if let release = available {
            do {
                try await install(release)
                return await restart()
            } catch MinispotInstallError.byHand {
                openPage(release.page)
            } catch {
                island.show("La mise à jour de minispot a échoué")
            }
        } else {
            island.show("minispot est déjà à jour")
        }
        updating = false
    }

    private enum Answer { case read, refused, unreachable }

    private func ask() async -> Answer {
        var request = URLRequest(url: Self.latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, status) = try? await transport.send(request), status != 0, status < 500 else { return .unreachable }
        // Only an answer about the releases settles the offer: a refusal (rate limit) leaves it as it was.
        guard status == 200 || status == 404 else { return .refused }
        let release = status == 200 ? MinispotRelease(gitHubJSON: data) : nil
        available = release.flatMap { release in current.map { release.version > $0 } == true ? release : nil }
        return .read
    }

    /// The « états » mode: offers and announces a pretend release each time, or takes it back with nil.
    public func pretend(_ release: MinispotRelease?) {
        available = release
        if let release { island.reportNewVersion(release.version.description) }
    }
}
