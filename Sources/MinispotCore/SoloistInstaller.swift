import Foundation

public protocol FileDownloading: Sendable {
    func download(from url: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL
}

public protocol ArchiveExtracting: Sendable {
    func extract(_ archive: URL, into directory: URL) throws
}

public protocol SignatureChecking: Sendable {
    func teamIdentifier(ofExecutableAt url: URL) throws -> String?
}

public enum InstallError: Error, Sendable, Equatable {
    case notSignedBySpotify
    case missingExecutable
    public var message: String {
        switch self {
        case .notSignedBySpotify: "Ce fichier n’est pas signé par Spotify"
        case .missingExecutable: "L’archive ne contient pas Soloist"
        }
    }
}

public struct SoloistInstaller: Sendable {
    public static let downloadURL = URL(string: "https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz")!
    public static let spotifyTeamID = "2FNC3A47ZF"

    let downloader: FileDownloading
    let extractor: ArchiveExtracting
    let signature: SignatureChecking
    public let installDirectory: URL

    public init(downloader: FileDownloading, extractor: ArchiveExtracting, signature: SignatureChecking, installDirectory: URL) {
        self.downloader = downloader; self.extractor = extractor; self.signature = signature; self.installDirectory = installDirectory
    }

    public func install(progress: @escaping @Sendable (InstallStep) -> Void,
                        beforeSwap: () async throws -> Void = {}) async throws -> URL {
        let archive = try await downloader.download(from: Self.downloadURL) { received, total in
            progress(.downloading(received: received, total: total))
        }
        defer { try? FileManager.default.removeItem(at: archive) }
        try await beforeSwap()
        return try install(fromArchive: archive, progress: progress)
    }

    public func install(fromArchive archive: URL, progress: (InstallStep) -> Void = { _ in }) throws -> URL {
        let fileManager = FileManager.default
        let staging = fileManager.temporaryDirectory.appendingPathComponent("minispot-soloist-\(UUID().uuidString)")
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        progress(.verifying)
        try extractor.extract(archive, into: staging)
        let extracted = staging.appendingPathComponent("soloist")
        guard fileManager.fileExists(atPath: extracted.path) else { throw InstallError.missingExecutable }
        guard try signature.teamIdentifier(ofExecutableAt: extracted) == Self.spotifyTeamID else {
            throw InstallError.notSignedBySpotify
        }

        progress(.installing)
        try fileManager.createDirectory(at: installDirectory, withIntermediateDirectories: true)
        let destination = installDirectory.appendingPathComponent("soloist")
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: extracted.path)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: extracted)
        } else {
            try fileManager.moveItem(at: extracted, to: destination)
        }
        return destination
    }
}

/// Where an install stands, as the wizard shows it under its progress bar.
public enum InstallStep: Sendable, Equatable {
    case downloading(received: Int64, total: Int64)
    case verifying, installing

    public var text: String {
        switch self {
        case .downloading(let received, let total):
            "Téléchargement… \(Self.megabytes(received))\u{00A0}Mo sur \(Self.megabytes(total))"
        case .verifying: "Vérification de la signature de Spotify…"
        case .installing: "Installation…"
        }
    }

    /// The bar fills to 70 % while downloading, then stands at 80 % while checking and 95 % while installing.
    public var fraction: Double {
        switch self {
        case .downloading(let received, let total): total > 0 ? 0.7 * min(1, Double(received) / Double(total)) : 0
        case .verifying: 0.8
        case .installing: 0.95
        }
    }

    /// Megabytes with one decimal, the French way: « 5,0 », « 10,9 ».
    static func megabytes(_ bytes: Int64) -> String {
        let tenths = Int((Double(bytes) / 100_000).rounded())
        return "\(tenths / 10),\(tenths % 10)"
    }
}

public enum ManualDownload {
    public static func isSoloistArchive(_ name: String) -> Bool {
        name.hasPrefix("soloist_release_osx_arm64") && name.hasSuffix(".tar.gz")
    }
}
