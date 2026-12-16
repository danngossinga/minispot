import Foundation

public struct ClientID: Sendable, Equatable {
    public let value: String

    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 32, trimmed.allSatisfy(\.isHexDigit) else { return nil }
        value = trimmed
    }
}

public struct SoloistKey: Sendable, Equatable {
    public let value: String

    public static func parse(_ raw: String) -> Result<SoloistKey, SoloistKeyError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .failure(.empty) : .success(SoloistKey(value: trimmed))
    }
}

public enum SoloistKeyError: Error, Sendable, Equatable {
    case empty
    case rejected

    public var message: String {
        switch self {
        case .empty: "Colle d’abord ta clé"
        case .rejected: "Soloist n’a pas accepté cette clé"
        }
    }
}

public enum OptionalStep: Sendable, Equatable { case connected, skipped }
public enum ShortcutsChoice: Sendable, Equatable { case enabled, skipped }

public struct SetupFacts: Sendable, Equatable {
    public var soloistInstalled = false
    public var keySaved = false
    public var clientID: ClientID?
    public var networkAllowed = false
    public var paired = false
    public var web: OptionalStep?
    public var shortcuts: ShortcutsChoice?
    public init() {}
}

public enum WizardStepID: Sendable, Equatable, CaseIterable {
    case soloist, key, app, network, connect, web, shortcuts

    public var title: String {
        switch self {
        case .soloist: "Installer Soloist"
        case .key: "Créer ta clé Soloist"
        case .app: "Créer ton app Spotify"
        case .network: "Autoriser le réseau local"
        case .connect: "Choisir minispot dans Spotify"
        case .web: "Afficher tes playlists"
        case .shortcuts: "Raccourcis clavier (facultatif)"
        }
    }

    /// What to do in Spotify for the « connect » step, with the name Spotify shows for this Mac.
    public static func connectExplanation(deviceName: String) -> String {
        "Ouvre Spotify sur ton téléphone ou ton ordinateur, sur le même Wi-Fi. Touche l’icône des appareils et choisis « \(deviceName) »."
    }

    var doneLabel: String {
        switch self {
        case .soloist: "Soloist 2.0 installé, signature de Spotify vérifiée"
        case .key: "Clé enregistrée"
        case .app: "App Spotify enregistrée"
        case .network: "Réseau local autorisé"
        case .connect: "Connecté à Spotify"
        case .web: "Playlists accessibles"
        case .shortcuts: "Raccourcis activés"
        }
    }

    var skippedLabel: String {
        switch self {
        case .shortcuts: "Raccourcis clavier (passé)"
        default: "\(title) (passé)"
        }
    }
}

public enum StepStatus: Sendable, Equatable {
    case todo
    case done(String)
    case skipped(String)

    public var isSettled: Bool { self != .todo }
}

public struct WizardStep: Sendable, Equatable {
    public var id: WizardStepID
    public var title: String
    public var status: StepStatus
}

public struct Wizard: Sendable, Equatable {
    public var facts: SetupFacts

    public init(facts: SetupFacts) { self.facts = facts }

    public var steps: [WizardStep] {
        WizardStepID.allCases.map { WizardStep(id: $0, title: $0.title, status: status(of: $0)) }
    }

    public func status(of id: WizardStepID) -> StepStatus {
        let done: Bool
        switch id {
        case .soloist: done = facts.soloistInstalled
        case .key: done = facts.keySaved
        case .app: done = facts.clientID != nil
        case .network: done = facts.networkAllowed
        case .connect: done = facts.paired
        case .web:
            if facts.web == .skipped { return .skipped(id.skippedLabel) }
            done = facts.web == .connected
        case .shortcuts:
            if facts.shortcuts == .skipped { return .skipped(id.skippedLabel) }
            done = facts.shortcuts == .enabled
        }
        return done ? .done(id.doneLabel) : .todo
    }

    public var current: WizardStepID? {
        WizardStepID.allCases.first { !status(of: $0).isSettled }
    }

    public var canFinish: Bool { current == nil }
}

public enum SetupFinish: Sendable, Equatable {
    case resume, openPlaylists

    public static func action(for player: PlayerState) -> SetupFinish {
        player.item == nil ? .openPlaylists : .resume
    }
}
