import Testing
@testable import MinispotCore

@Test("le menu de l'icône montre l'état de Soloist, « Mettre à jour Soloist », les deux réglages, « Réglages… », la version et « Quitter minispot », dans cet ordre")
func trayMenuInOrder() {
    let items = TrayMenu.items(demo: false, status: "Soloist à jour", installing: false, openAtLogin: false,
                               automaticUpdates: true, version: "0.1.0")
    #expect(items.map(\.title) == ["Soloist à jour", "Mettre à jour Soloist", "—", "Ouvrir à l'ouverture de session",
                                   "Mettre à jour Soloist automatiquement", "—", "Réglages…", "—", "minispot 0.1.0",
                                   "Quitter minispot"])
    #expect(items == [.info("Soloist à jour"), .command(.updateSoloist, enabled: true), .separator,
                      .setting(.openAtLogin, on: false), .setting(.automaticUpdates, on: true), .separator,
                      .command(.settings, enabled: true), .separator, .info("minispot 0.1.0"), .command(.quit, enabled: true)])
}

@Test("pendant une installation, « Mettre à jour Soloist » est grisé ; sans état sûr, la ligne d'état n'apparaît pas")
func trayMenuWhileInstallingAndWithoutStatus() {
    let busy = TrayMenu.items(demo: false, status: "Mise à jour de Soloist en cours…", installing: true, openAtLogin: true,
                              automaticUpdates: false, version: "0.1.0")
    #expect(Array(busy.prefix(5)) == [.info("Mise à jour de Soloist en cours…"), .command(.updateSoloist, enabled: false), .separator,
                                      .setting(.openAtLogin, on: true), .setting(.automaticUpdates, on: false)])
    let unknown = TrayMenu.items(demo: false, status: nil, installing: false, openAtLogin: false, automaticUpdates: true, version: "0.1.0")
    #expect(unknown.first == .command(.updateSoloist, enabled: true))
}

@Test("en mode « états », le menu garde son étiquette, « Afficher les états… » et « Quitter minispot »")
func trayMenuInDemo() {
    let items = TrayMenu.items(demo: true, status: "Soloist à jour", installing: false, openAtLogin: true, automaticUpdates: true, version: "0.1.0")
    #expect(items.map(\.title) == ["Mode états : faux lecteur, sans son", "Afficher les états…", "—", "Quitter minispot"])
}
