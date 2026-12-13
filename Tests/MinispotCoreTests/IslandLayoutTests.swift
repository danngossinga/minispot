import Testing
@testable import MinispotCore

private let notch = 185.0

@Test("repliée pendant la lecture, l'île fait 257 × 30 sous l'encoche : elle ne dépasse que de 36 pt de chaque côté, pour cacher moins d'icônes de la barre des menus")
func collapsedWhilePlaying() {
    let layout = IslandLayout.resolve(mode: .playing, hovering: false, panel: nil, flash: nil, notchWidth: notch)
    #expect(layout.shape == .collapsed)
    #expect(layout.size == IslandSize(width: 257, height: 30))
}

@Test("survolée, l'île s'agrandit à 336 × 168, puis se replie quand le pointeur la quitte")
func hoverThenLeave() {
    let over = IslandLayout.resolve(mode: .playing, hovering: true, panel: nil, flash: nil, notchWidth: notch)
    #expect(over.size == IslandSize(width: 336, height: 168))
    let left = IslandLayout.resolve(mode: .playing, hovering: false, panel: nil, flash: nil, notchWidth: notch)
    #expect(left.size == IslandSize(width: 257, height: 30))
}

@Test("un panneau ouvert déploie l'île à 336 × 372, même quand le pointeur s'en va")
func panelExpands() {
    let open = IslandLayout.resolve(mode: .playing, hovering: false, panel: .queue, flash: nil, notchWidth: notch)
    #expect(open.shape == .expanded)
    #expect(open.size == IslandSize(width: 336, height: 372))
}

@Test("l'assistant montre une étape à la fois dans une île de 336 × 250 qui reste ouverte quand le pointeur s'en va")
func wizardIsPinned() {
    let layout = IslandLayout.resolve(mode: .configuration, hovering: false, panel: nil, flash: nil, notchWidth: notch)
    #expect(layout.shape == .setup)
    #expect(layout.size == IslandSize(width: 336, height: 250))
}

@Test("rien en lecture ou pas connecté, l'île repliée se réduit à l'oreille de 220 pt")
func earWhenNothingPlays() {
    for mode in [IslandMode.idle, .notConnected] {
        let layout = IslandLayout.resolve(mode: mode, hovering: false, panel: nil, flash: nil, notchWidth: 160)
        #expect(layout.shape == .ear)
        #expect(layout.size == IslandSize(width: 220, height: 30))
    }
    let paused = IslandLayout.resolve(mode: .paused, hovering: false, panel: nil, flash: nil, notchWidth: 160)
    #expect(paused.shape == .collapsed)
}

@Test("l'oreille dépasse toujours l'encoche d'au moins 18 pt de chaque côté")
func earClearsAWideNotch() {
    let layout = IslandLayout.resolve(mode: .idle, hovering: false, panel: nil, flash: nil, notchWidth: 200)
    #expect(layout.size.width == 236)
}

@Test("le survol ouvre l'oreille sur le message")
func earOpensOnHover() {
    let layout = IslandLayout.resolve(mode: .idle, hovering: true, panel: nil, flash: nil, notchWidth: notch)
    #expect(layout.shape == .hover)
}

@Test("le message passager remplace la forme repliée, pas le survol")
func flashOnlyWhenCollapsed() {
    let collapsed = IslandLayout.resolve(mode: .paused, hovering: false, panel: nil, flash: "En pause", notchWidth: notch)
    #expect(collapsed.shape == .flash("En pause"))
    let hovered = IslandLayout.resolve(mode: .paused, hovering: true, panel: nil, flash: "En pause", notchWidth: notch)
    #expect(hovered.shape == .hover)
}

@Test("un changement d'état affiche son mot pendant 2,5 s")
func flashLastsTwoAndAHalfSeconds() {
    var flash = FlashMessage()
    flash.modeChanged(from: .playing, to: .paused, at: 100)
    #expect(flash.word(at: 101) == "En pause")
    #expect(flash.word(at: 102.6) == nil)
}

@Test("sans changement d'état, aucun message passager")
func noFlashWithoutChange() {
    var flash = FlashMessage()
    flash.modeChanged(from: .paused, to: .paused, at: 100)
    #expect(flash.word(at: 100.5) == nil)
    flash.modeChanged(from: .paused, to: .remote, at: 100)
    #expect(flash.word(at: 100.5) == "Sur un autre appareil")
}

@Test("sous une encoche de 32 pt, l'île grandit de 2 pt et garde les rayons 9, 20 et 22 du prototype")
func followsTheNotchHeight() {
    let collapsed = IslandLayout.resolve(mode: .playing, hovering: false, panel: nil, flash: nil, notchWidth: 185, notchHeight: 32)
    #expect(collapsed.size == IslandSize(width: 257, height: 32))
    #expect(collapsed.radius == 9)
    let hover = IslandLayout.resolve(mode: .playing, hovering: true, panel: nil, flash: nil, notchWidth: 185, notchHeight: 32)
    #expect(hover.size == IslandSize(width: 336, height: 170))
    #expect(hover.radius == 20)
    let open = IslandLayout.resolve(mode: .playing, hovering: false, panel: .queue, flash: nil, notchWidth: 185, notchHeight: 32)
    #expect(open.size == IslandSize(width: 336, height: 374))
    #expect(open.radius == 22)
}
