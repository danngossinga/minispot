import Foundation
import MinispotCore
import Network
import Security

enum Paths {
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("minispot", isDirectory: true)
    static let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("minispot", isDirectory: true)
    static let binDirectory = support.appendingPathComponent("bin", isDirectory: true)
    static let soloistBinary = binDirectory.appendingPathComponent("soloist")
    static let soloistData = support.appendingPathComponent("soloist-data", isDirectory: true)
    static let soloistCache = caches.appendingPathComponent("soloist", isDirectory: true)
    static let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
}

struct URLSessionTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

struct KeychainTokenStore: TokenStore {
    private let service = "minispot.spotify"
    private let account = "refresh_token"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func refreshToken() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(refreshToken: String) {
        let data = Data(refreshToken.utf8)
        if SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    func clear() {
        SecItemDelete(query as CFDictionary)
    }
}

final class URLSessionDownloader: NSObject, SoloistDownloading, URLSessionDownloadDelegate, @unchecked Sendable {
    private var progress: (@Sendable (Int64, Int64) -> Void)?
    private var continuation: CheckedContinuation<URL, Error>?

    func download(from url: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        self.progress = progress
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    func lastModified(of url: URL) async throws -> Date? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Last-Modified")).flatMap(HTTPDate.parse)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress?(totalBytesWritten, max(totalBytesExpectedToWrite, totalBytesWritten))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tar.gz")
        do {
            if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: location, to: kept)
            continuation?.resume(returning: kept)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}

struct TarExtractor: ArchiveExtracting {
    func extract(_ archive: URL, into directory: URL) throws {
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", directory.path]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw InstallError.missingExecutable }
        if !FileManager.default.fileExists(atPath: directory.appendingPathComponent("soloist").path),
           let nested = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?
            .compactMap({ $0 as? URL }).first(where: { $0.lastPathComponent == "soloist" }) {
            try FileManager.default.moveItem(at: nested, to: directory.appendingPathComponent("soloist"))
        }
    }
}

struct CodeSignatureChecker: SignatureChecking {
    func teamIdentifier(ofExecutableAt url: URL) throws -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var requirement: SecRequirement?
        // Developer ID Application certificate, Spotify's team, and notarised by Apple.
        let rule = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(SoloistInstaller.spotifyTeamID)\" and notarized"
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else { return nil }
        func satisfied() -> Bool {
            SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
        }
        // Spotify does not staple the notarisation ticket to Soloist: until Gatekeeper has fetched it from Apple,
        // a build this Mac has never seen fails `notarized`. Fetch it, then hold the build to the same rule.
        if !satisfied() { Self.fetchNotarization(of: url) }
        guard satisfied() else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Asks Gatekeeper to assess the executable, which looks its notarisation ticket up online and keeps it
    /// for later checks. Gatekeeper's API is not visible from Swift, so this goes through its command-line tool.
    /// Its verdict is ignored: it rejects any bare command-line executable as « not an app », valid or not.
    static func fetchNotarization(of url: URL) {
        let spctl = Process()
        spctl.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        spctl.arguments = ["--assess", "--type", "execute", url.path]
        spctl.standardOutput = FileHandle.nullDevice
        spctl.standardError = FileHandle.nullDevice
        guard (try? spctl.run()) != nil else { return }
        spctl.waitUntilExit()
    }
}

/// Browsing for Spotify Connect devices is what makes macOS ask for Local Network access,
/// and the browser's state is the only signal of the user's answer.
final class LocalNetworkProbe: @unchecked Sendable {
    enum Answer { case allowed, denied }
    private var browser: NWBrowser?

    func check(_ done: @escaping @MainActor (Answer) -> Void) {
        let browser = NWBrowser(for: .bonjour(type: "_spotify-connect._tcp", domain: nil), using: .tcp)
        self.browser = browser
        var reported = false
        func report(_ answer: Answer) {
            guard !reported else { return }
            reported = true
            Task { @MainActor in done(answer) }
        }
        browser.stateUpdateHandler = { state in
            switch state {
            case .waiting(let error), .failed(let error):
                if case .dns(let code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { report(.denied) }
            default: break
            }
        }
        browser.browseResultsChangedHandler = { results, _ in
            if !results.isEmpty { report(.allowed) }
        }
        browser.start(queue: .main)
    }

    func cancel() {
        browser?.cancel()
        browser = nil
    }
}
