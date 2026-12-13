import Foundation
import Testing
@testable import MinispotCore

private struct FakeDownloader: SoloistDownloading {
    let archiveBytes = Data("archive".utf8)
    func download(from url: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        progress(5_000_000, 10_940_133)
        progress(10_940_133, 10_940_133)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tar.gz")
        try archiveBytes.write(to: file)
        return file
    }
}

private struct FakeExtractor: ArchiveExtracting {
    func extract(_ archive: URL, into directory: URL) throws {
        try Data("#!/bin/sh\necho soloist\n".utf8).write(to: directory.appendingPathComponent("soloist"))
    }
}

private struct FakeSignature: SignatureChecking {
    let team: String?
    func teamIdentifier(ofExecutableAt url: URL) throws -> String? { team }
}

private final class ProgressLog: @unchecked Sendable {
    var lines: [String] = []
}

private func installDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("minispot-tests-\(UUID().uuidString)")
}

@Test("l'installation télécharge Soloist, vérifie la signature de Spotify et l'installe")
func installsSignedSoloist() async throws {
    let dir = installDir()
    let installer = SoloistInstaller(downloader: FakeDownloader(), extractor: FakeExtractor(),
                                     signature: FakeSignature(team: "2FNC3A47ZF"), installDirectory: dir)
    let log = ProgressLog()
    let binary = try await installer.install { log.lines.append($0.text) }
    #expect(binary == dir.appendingPathComponent("soloist"))
    #expect(try String(contentsOf: binary, encoding: .utf8) == "#!/bin/sh\necho soloist\n")
    #expect(FileManager.default.isExecutableFile(atPath: binary.path))
    #expect(log.lines.first == "Téléchargement… 5,0\u{00A0}Mo sur 10,9")
}

@Test("un fichier qui n'est pas signé par Spotify est supprimé sans être installé")
func rejectsForeignSignature() async throws {
    let dir = installDir()
    let installer = SoloistInstaller(downloader: FakeDownloader(), extractor: FakeExtractor(),
                                     signature: FakeSignature(team: "ABCDE12345"), installDirectory: dir)
    await #expect(throws: InstallError.notSignedBySpotify) { try await installer.install { _ in } }
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("soloist").path) == false)
    #expect(InstallError.notSignedBySpotify.message == "Ce fichier n’est pas signé par Spotify")
}

@Test("une archive téléchargée à la main passe par la même vérification")
func installsFromManualDownload() throws {
    let dir = installDir()
    let archive = FileManager.default.temporaryDirectory.appendingPathComponent("soloist_release_osx_arm64.tar.gz")
    try Data("archive".utf8).write(to: archive)
    let signed = SoloistInstaller(downloader: FakeDownloader(), extractor: FakeExtractor(),
                                  signature: FakeSignature(team: "2FNC3A47ZF"), installDirectory: dir)
    #expect(try signed.install(fromArchive: archive) == dir.appendingPathComponent("soloist"))
    let unsigned = SoloistInstaller(downloader: FakeDownloader(), extractor: FakeExtractor(),
                                    signature: FakeSignature(team: nil), installDirectory: installDir())
    #expect(throws: InstallError.notSignedBySpotify) { try unsigned.install(fromArchive: archive) }
}

@Test("on reconnaît l'archive de Soloist dans les téléchargements")
func recognizesDownloadedArchive() {
    #expect(ManualDownload.isSoloistArchive("soloist_release_osx_arm64.tar.gz"))
    #expect(ManualDownload.isSoloistArchive("soloist_release_osx_arm64 (1).tar.gz"))
    #expect(ManualDownload.isSoloistArchive("soloist_release_osx_arm64.tar.gz.download") == false)
    #expect(ManualDownload.isSoloistArchive("photo.jpg") == false)
}

@Test("pendant une mise à jour, le lecteur n'est arrêté qu'une fois l'archive téléchargée")
func stopsPlayerOnlyAfterDownload() async throws {
    let installer = SoloistInstaller(downloader: FakeDownloader(), extractor: FakeExtractor(),
                                     signature: FakeSignature(team: "2FNC3A47ZF"), installDirectory: installDir())
    let log = ProgressLog()
    _ = try await installer.install(progress: { log.lines.append($0.text) }, beforeSwap: { log.lines.append("arrêt du lecteur") })
    #expect(Array(log.lines.prefix(3)) == ["Téléchargement… 5,0\u{00A0}Mo sur 10,9", "Téléchargement… 10,9\u{00A0}Mo sur 10,9", "arrêt du lecteur"])
}

@Test("l'installation annonce ses étapes : téléchargement en Mo, vérification de la signature, installation ; la barre avance avec elles")
func installSteps() async throws {
    let installer = SoloistInstaller(downloader: FakeDownloader(), extractor: FakeExtractor(),
                                     signature: FakeSignature(team: "2FNC3A47ZF"), installDirectory: installDir())
    let log = ProgressLog()
    let bar = BarLog()
    _ = try await installer.install(progress: { step in log.lines.append(step.text); bar.values.append(step.fraction) })
    #expect(log.lines == ["Téléchargement… 5,0\u{00A0}Mo sur 10,9", "Téléchargement… 10,9\u{00A0}Mo sur 10,9",
                          "Vérification de la signature de Spotify…", "Installation…"])
    // 5,0 Mo sur 10,9 fills 70 % × 5/10,94 of the bar; the download ends at 70 %, the check at 80 %, the install at 95 %.
    let expected = [0.32, 0.70, 0.80, 0.95]
    #expect(bar.values.count == expected.count)
    #expect(zip(bar.values, expected).allSatisfy { abs($0 - $1) < 0.001 })
}

private final class BarLog: @unchecked Sendable {
    var values: [Double] = []
}
