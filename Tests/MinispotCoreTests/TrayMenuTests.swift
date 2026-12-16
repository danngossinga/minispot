import Testing
@testable import MinispotCore

@Test("le menu de l'icône montre la version, « Mettre à jour minispot », l'ouverture de session, « Réglages… » et « Quitter minispot », dans cet ordre, sans jamais nommer Soloist")
func trayMenuInOrder() {
    let items = TrayMenu.items(demo: false, openAtLogin: false, version: "0.1.0", newVersion: nil, updating: false)
    #expect(items.map(\.title) == ["minispot 0.1.0", "Mettre à jour minispot", "—", "Ouvrir à l'ouverture de session", "Réglages…", "—",
                                   "Quitter minispot"])
    #expect(items == [.info("minispot 0.1.0"), .command(.updateMinispot(to: nil)), .separator,
                      .setting(.openAtLogin, on: false), .command(.settings), .separator, .command(.quit)])
    let opening = TrayMenu.items(demo: false, openAtLogin: true, version: "0.1.0", newVersion: nil, updating: false)
    #expect(opening.contains(.setting(.openAtLogin, on: true)))
}

@Test("avec une version plus récente, la commande devient « Mettre à jour minispot vers 0.2.0 » ; pendant l'installation, « Mise à jour de minispot en cours… », grisée")
func trayMenuOffersNewerMinispot() {
    let offered = TrayMenu.items(demo: false, openAtLogin: false, version: "0.1.0", newVersion: "0.2.0", updating: false)
    #expect(offered.map(\.title) == ["minispot 0.1.0", "Mettre à jour minispot vers 0.2.0", "—", "Ouvrir à l'ouverture de session",
                                     "Réglages…", "—", "Quitter minispot"])
    #expect(offered[1] == .command(.updateMinispot(to: "0.2.0")))
    let updating = TrayMenu.items(demo: false, openAtLogin: false, version: "0.1.0", newVersion: "0.2.0", updating: true)
    #expect(updating[1] == .info("Mise à jour de minispot en cours…"))
    #expect(updating.count == 7)
}

@Test("en mode « états », le menu garde son étiquette, « Afficher les états… » et « Quitter minispot » ; la scène « minispot 0.2.0 disponible » y ajoute « Mettre à jour minispot vers 0.2.0 »")
func trayMenuInDemo() {
    let items = TrayMenu.items(demo: true, openAtLogin: true, version: "0.1.0", newVersion: nil, updating: false)
    #expect(items.map(\.title) == ["Mode états : faux lecteur, sans son", "Afficher les états…", "—", "Quitter minispot"])
    let offered = TrayMenu.items(demo: true, openAtLogin: false, version: "0.1.0", newVersion: "0.2.0", updating: false)
    #expect(offered.map(\.title) == ["Mode états : faux lecteur, sans son", "Afficher les états…", "Mettre à jour minispot vers 0.2.0", "—",
                                     "Quitter minispot"])
}
