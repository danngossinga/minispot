public enum TrayCommand: Sendable, Equatable {
    case settings, showStates, quit
    /// With the version it installs, once one is known.
    case updateMinispot(to: String?)

    public var title: String {
        switch self {
        case .settings: "Réglages…"
        case .showStates: "Afficher les états…"
        case .quit: "Quitter minispot"
        case .updateMinispot(let version): "Mettre à jour minispot" + (version.map { " vers \($0)" } ?? "")
        }
    }
}

public enum TraySetting: Sendable, Equatable {
    case openAtLogin

    public var title: String {
        switch self {
        case .openAtLogin: "Ouvrir à l'ouverture de session"
        }
    }
}

/// One line of the menu bar icon's menu: greyed text, a command, a setting with its checkmark, or a separator.
public enum TrayItem: Sendable, Equatable {
    case info(String)
    case command(TrayCommand)
    case setting(TraySetting, on: Bool)
    case separator

    public var title: String {
        switch self {
        case .info(let text): text
        case .command(let command): command.title
        case .setting(let setting, _): setting.title
        case .separator: "—"
        }
    }
}

public enum TrayMenu {
    static let demoLabel = "Mode états : faux lecteur, sans son"

    public static func items(demo: Bool, openAtLogin: Bool, version: String, newVersion: String?, updating: Bool) -> [TrayItem] {
        if demo {
            let update = newVersion.map { [TrayItem.command(.updateMinispot(to: $0))] } ?? []
            return [.info(demoLabel), .command(.showStates)] + update + [.separator, .command(.quit)]
        }
        return [
            .info("minispot \(version)"),
            updating ? .info("Mise à jour de minispot en cours…") : .command(.updateMinispot(to: newVersion)), .separator,
            .setting(.openAtLogin, on: openAtLogin), .command(.settings), .separator,
            .command(.quit),
        ]
    }
}
