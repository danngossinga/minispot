public enum TrayCommand: Sendable, Equatable {
    case updateSoloist, settings, showStates, quit

    public var title: String {
        switch self {
        case .updateSoloist: "Mettre à jour Soloist"
        case .settings: "Réglages…"
        case .showStates: "Afficher les états…"
        case .quit: "Quitter minispot"
        }
    }
}

public enum TraySetting: Sendable, Equatable {
    case openAtLogin, automaticUpdates

    public var title: String {
        switch self {
        case .openAtLogin: "Ouvrir à l'ouverture de session"
        case .automaticUpdates: "Mettre à jour Soloist automatiquement"
        }
    }
}

/// One line of the menu bar icon's menu: greyed text, a command, a setting with its checkmark, or a separator.
public enum TrayItem: Sendable, Equatable {
    case info(String)
    case command(TrayCommand, enabled: Bool)
    case setting(TraySetting, on: Bool)
    case separator

    public var title: String {
        switch self {
        case .info(let text): text
        case .command(let command, _): command.title
        case .setting(let setting, _): setting.title
        case .separator: "—"
        }
    }
}

public enum TrayMenu {
    static let demoLabel = "Mode états : faux lecteur, sans son"

    public static func items(demo: Bool, status: String?, installing: Bool, openAtLogin: Bool, automaticUpdates: Bool,
                             version: String) -> [TrayItem] {
        if demo {
            return [.info(demoLabel), .command(.showStates, enabled: true), .separator, .command(.quit, enabled: true)]
        }
        return (status.map { [TrayItem.info($0)] } ?? []) + [
            .command(.updateSoloist, enabled: !installing), .separator,
            .setting(.openAtLogin, on: openAtLogin), .setting(.automaticUpdates, on: automaticUpdates), .separator,
            .command(.settings, enabled: true), .separator,
            .info("minispot \(version)"), .command(.quit, enabled: true),
        ]
    }
}
