public enum MessageAction: Sendable, Equatable {
    case resume, restart, retryUpdate, update

    public var label: String {
        switch self {
        case .resume: "Reprendre"
        case .restart: "Relancer"
        case .retryUpdate: "Réessayer la mise à jour"
        case .update: "Mettre à jour"
        }
    }
}

public struct IslandMessage: Sendable, Equatable {
    public var glyph: String
    public var title: String
    public var text: String
    public var action: MessageAction?

    public init(glyph: String, title: String, text: String, action: MessageAction?) {
        self.glyph = glyph; self.title = title; self.text = text; self.action = action
    }

    public init?(mode: IslandMode, automaticUpdates: Bool = true, deviceName: String = DeviceName.text(macName: nil)) {
        switch mode {
        case .idle:
            self.init(glyph: "music.note", title: "Rien en lecture", text: "Reprends ta dernière écoute.", action: .resume)
        case .notConnected:
            self.init(glyph: "dot.radiowaves.left.and.right", title: "Connecte minispot à Spotify",
                      text: "Dans l’app Spotify, touche l’icône des appareils et choisis « \(deviceName) ».", action: nil)
        case .stopped:
            self.init(glyph: "exclamationmark.triangle.fill", title: "Le lecteur s’est arrêté",
                      text: "minispot l’a relancé une fois, sans succès.", action: .restart)
        case .expired where !automaticUpdates:
            self.init(glyph: "arrow.down.circle.fill", title: "Mise à jour requise", text: "Soloist a dépassé ses 90 jours.", action: .update)
        case .expired:
            self.init(glyph: "arrow.down.circle.fill", title: "Mise à jour requise",
                      text: "Soloist a dépassé ses 90 jours et la mise à jour automatique a échoué.", action: .retryUpdate)
        case .configuration, .remote, .buffering, .ad, .episode, .paused, .playing:
            return nil
        }
    }
}
