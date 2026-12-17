import CryptoKit
import Foundation
import Security

public enum MinispotInstallError: Error, Sendable, Equatable {
    /// minispot cannot replace itself here, or has nothing to check the file against: the release's page is the way.
    case byHand
    case wrongDigest, wrongApp, brokenSignature
}

/// Puts a published minispot in the place of the one that runs.
public struct MinispotInstaller: Sendable {
    static let bundleID = "io.github.danngossinga.minispot"
    private static let signatureQueue = DispatchQueue(label: "io.github.danngossinga.minispot.signature")

    let downloader: FileDownloading
    let app: URL

    public init(downloader: FileDownloading, app: URL) {
        self.downloader = downloader
        self.app = app
    }

    /// Downloads the release, checks it, and puts it in the app's place. Until that last step the app is untouched.
    public func install(_ release: MinispotRelease) async throws {
        guard let zip = release.zip, canReplaceApp else { throw MinispotInstallError.byHand }
        let fileManager = FileManager.default
        let archive = try await downloader.download(from: zip.url) { _, _ in }
        defer { try? fileManager.removeItem(at: archive) }
        guard try Self.sha256(of: archive) == zip.sha256 else { throw MinispotInstallError.wrongDigest }
        // On the app's own volume, so the last step is a swap rather than a copy that could stop halfway.
        let staging = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fileManager.removeItem(at: staging) }
        try Self.unzip(archive, into: staging)
        let fresh = staging.appendingPathComponent("minispot.app")
        guard Self.holds(release.version, fresh) else { throw MinispotInstallError.wrongApp }
        guard await Self.hasIntactSignature(fresh) else { throw MinispotInstallError.brokenSignature }
        // None of the old app's metadata: its quarantine would have macOS block the new one.
        _ = try fileManager.replaceItemAt(app, withItemAt: fresh, options: .usingNewMetadataOnly)
    }

    /// False in a protected folder, and for an app opened from Téléchargements without being moved: macOS then runs
    /// it from a read-only copy.
    private var canReplaceApp: Bool {
        let fileManager = FileManager.default
        return app.pathExtension == "app" && fileManager.isWritableFile(atPath: app.path)
            && fileManager.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    private static func sha256(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    private static func holds(_ version: AppVersion, _ app: URL) -> Bool {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return false }
        return info["CFBundleIdentifier"] as? String == bundleID
            && (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) == version
    }

    /// macOS needs a free thread to finish this check: on Swift's own threads, one check per core leaves none, and all
    /// of them wait forever.
    private static func hasIntactSignature(_ app: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            signatureQueue.async {
                var code: SecStaticCode?
                guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
                    return continuation.resume(returning: false)
                }
                let everything = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
                continuation.resume(returning: SecStaticCodeCheckValidity(code, everything, nil) == errSecSuccess)
            }
        }
    }

    private static func unzip(_ archive: URL, into directory: URL) throws {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, directory.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw MinispotInstallError.wrongApp }
    }
}
