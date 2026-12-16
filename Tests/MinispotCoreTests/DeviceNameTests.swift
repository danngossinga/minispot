import Testing
@testable import MinispotCore

@Test("l'appareil porte le nom du Mac, coupé au milieu au-delà de 30 caractères", arguments: [
    ("Bureau", "minispot · Bureau"),
    ("MacBook Pro de Dan", "minispot · MacBook Pro de Dan"),
    ("MacBook Pro de Léa2", "minispot · MacBook Pro de Léa2"),
    ("MacBook Pro de Dan (2)", "minispot · MacBook Pro…Dan (2)"),
    ("MacBook Air de Dan (2)", "minispot · MacBook Air…Dan (2)"),
    ("MacBook Pro de Marie-Hélène", "minispot · MacBook Pro…-Hélène"),
])
func deviceNamedAfterMac(macName: String, expected: String) {
    #expect(DeviceName.text(macName: macName) == expected)
    #expect(expected.count <= 30)
}

@Test("un Mac sans nom donne « minispot », sans point médian", arguments: [nil, "", "  "])
func deviceNameWithoutMacName(macName: String?) {
    #expect(DeviceName.text(macName: macName) == "minispot")
    #expect(DeviceName.text(macName: "Bureau") == "minispot · Bureau")
}

@MainActor
@Test("l'assistant et l'île « Pas connecté » disent de choisir exactement le nom affiché dans Spotify")
func instructionsNameTheDevice() {
    let name = DeviceName.text(macName: "MacBook Pro de Dan (2)")
    let island = IslandModel(engine: FakeEngine(), setupDone: true, notchWidth: 185, clock: { 0 })
    island.deviceName = name
    island.receive(.authState(loggedIn: false, isActive: false))
    #expect(island.message?.text == "Dans l’app Spotify, touche l’icône des appareils et choisis « minispot · MacBook Pro…Dan (2) ».")
    #expect(WizardStepID.connectExplanation(deviceName: name) == "Ouvre Spotify sur ton téléphone ou ton ordinateur, sur le même Wi-Fi. Touche l’icône des appareils et choisis « minispot · MacBook Pro…Dan (2) ».")
}
