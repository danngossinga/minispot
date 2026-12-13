import AppKit
import MinispotCore
import SwiftUI

/// One step at a time, with a stepper above it, so the island stays short and leaves the middle
/// of the screen to the permission dialogs macOS shows during setup.
/// One step at a time under a stepper, so the island stays short and leaves the middle of the screen
/// to the permission dialogs macOS shows during setup. Type, colours and spacing follow the prototype's
/// wizard: 22 pt sides, the current step in a #16161b card that reaches 8 pt past them, white buttons.
struct WizardView: View {
    let controller: AppController

    var body: some View {
        let wizard = controller.wizard
        let index = wizard.current.flatMap { id in wizard.steps.firstIndex { $0.id == id } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Configurer minispot").font(.system(size: 15, weight: .bold))
                Spacer(minLength: 8)
                Text(index.map { "Étape \($0 + 1) sur \(wizard.steps.count)" } ?? "Terminé")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            Stepper(steps: wizard.steps, current: wizard.current)
                .padding(.top, 8)
            Group {
                if let current = wizard.current, let step = wizard.steps.first(where: { $0.id == current }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.system(size: 13, weight: .bold))
                        StepDetail(controller: controller, id: current)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tout est prêt").font(.system(size: 13, weight: .bold))
                        Text("minispot est configuré. Tu peux lancer la musique.")
                            .font(.system(size: 11.5)).foregroundStyle(Palette.soft)
                            .padding(.bottom, 6)
                        Button("Commencer l’écoute") { controller.finishSetup() }
                            .buttonStyle(PillButtonStyle(fill: .white))
                    }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 8, bottom: 9, trailing: 8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card))
            .padding(.horizontal, -8)
            .padding(.top, 12)
        }
        .padding(.top, 40 + controller.dy)
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            controller.island.setupHeight = Double(height)
        }
    }
}

/// The seven steps as the prototype's 18 pt badges: grey with their number, dark green with ✓ once done,
/// – when skipped, white for the current one.
private struct Stepper: View {
    let steps: [WizardStep]
    let current: WizardStepID?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                badge(number: index + 1, step: step)
                if index < steps.count - 1 {
                    Rectangle().fill(Palette.well).frame(height: 1).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func badge(number: Int, step: WizardStep) -> some View {
        let isCurrent = step.id == current
        let (text, fill, ink, help): (String, Color, Color, String) = switch step.status {
        case .done(let label): ("✓", Color(red: 0x1f / 255, green: 0x4d / 255, blue: 0x2c / 255), Color(red: 0x8f / 255, green: 0xd6 / 255, blue: 0xa4 / 255), label)
        case .skipped(let label): ("–", Color(red: 0x1f / 255, green: 0x4d / 255, blue: 0x2c / 255), Color(red: 0x8f / 255, green: 0xd6 / 255, blue: 0xa4 / 255), label)
        case .todo: ("\(number)", isCurrent ? .white : Palette.well, isCurrent ? .black : Color(red: 0xcf / 255, green: 0xd0 / 255, blue: 0xd8 / 255), step.title)
        }
        return Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(ink)
            .frame(width: 18, height: 18)
            .background(Circle().fill(fill))
            .help(help)
    }
}

/// Actions side by side with 10 pt between them, wrapping to a second line when they do not fit.
private struct ActionRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }
}

/// The prototype's text field: 28 pt tall, 8 pt corners, #0e0e12 on a #3a3a42 border.
private struct WizardFieldStyle: TextFieldStyle {
    var monospaced = false
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: monospaced ? .monospaced : .default))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0x0e / 255, green: 0x0e / 255, blue: 0x12 / 255)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(red: 0x3a / 255, green: 0x3a / 255, blue: 0x42 / 255)))
    }
}

private struct StepDetail: View {
    @Bindable var controller: AppController
    let id: WizardStepID
    @State private var manualKey = ""
    @State private var clientID = ""

    private var accent: Color { Color(nsColor: controller.accent) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(explanation).font(.system(size: 11.5)).foregroundStyle(Palette.soft).lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
    }

    private var explanation: String {
        switch id {
        case .soloist:
            "minispot joue la musique avec Soloist, le lecteur officiel de Spotify. minispot le télécharge depuis le serveur de Spotify, vérifie qu’il est bien signé par Spotify, puis l’installe. Rien à faire de ton côté."
        case .key:
            "Sur le site de Spotify (compte Premium), crée ta clé et copie-la. minispot la lit dans le presse-papier, l’enregistre pour Soloist, puis vide le presse-papier."
        case .app:
            "Dans le Dashboard Spotify, crée une app Personal, ajoute l’URI de retour ci-dessous, puis colle son Client ID ici."
        case .network:
            "macOS va te demander si minispot peut trouver des appareils sur ton réseau. Réponds « Autoriser » : sans cet accès, ton téléphone ne voit pas minispot."
        case .connect:
            "Ouvre Spotify sur ton téléphone ou ton ordinateur, sur le même Wi-Fi. Touche l’icône des appareils et choisis « minispot »."
        case .web:
            "Pour lister tes playlists et les sorties des artistes, minispot lit ton compte avec l’API Web de Spotify. Ton navigateur s’ouvre pour que tu donnes ton accord."
        case .shortcuts:
            "Contrôle la musique au clavier, même quand minispot n’est pas au premier plan : ⌃⌥Espace pour lecture/pause, ⌃⌥→ et ⌃⌥← pour suivant et précédent."
        }
    }

    @ViewBuilder private var actions: some View {
        switch id {
        case .soloist:
            if let progress = controller.installProgress {
                InstallBar(text: progress, fraction: controller.installFraction)
            } else if controller.waitingForManualDownload {
                WaitingLabel(text: "En attente du fichier dans Téléchargements…", accent: accent)
            } else {
                ActionRow {
                    Button("Installer Soloist") { controller.installSoloist() }.buttonStyle(PillButtonStyle(fill: .white))
                    Button("Télécharger depuis la page de Spotify") { controller.downloadManually() }.buttonStyle(LinkButtonStyle())
                }
            }
            errorText(controller.installError)
        case .key:
            switch controller.keyPhase {
            case .instructions:
                Button("Ouvrir le site de Spotify") { controller.openKeyPage() }.buttonStyle(PillButtonStyle(fill: .white))
            case .waitingForCopy:
                if controller.keyReading {
                    WaitingLabel(text: "Lecture du presse-papier…", accent: accent)
                } else {
                    ActionRow {
                        Button("J’ai copié la clé") { controller.keyCopied() }.buttonStyle(PillButtonStyle(fill: .white))
                        Button("Coller à la main") { controller.keyPhase = .manual }.buttonStyle(LinkButtonStyle())
                    }
                }
            case .manual:
                HStack(spacing: 6) {
                    SecureField("Colle ta clé ici", text: $manualKey)
                        .textFieldStyle(WizardFieldStyle())
                        .onSubmit(validateKey)
                    Button("Valider", action: validateKey).buttonStyle(PillButtonStyle(fill: .white))
                }
            }
            errorText(controller.keyError)
        case .app:
            HStack(spacing: 6) {
                Text(SpotifyAuth.redirectURI).font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Palette.well))
                Button("Copier") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SpotifyAuth.redirectURI, forType: .string)
                }.buttonStyle(LinkButtonStyle())
                Button("Ouvrir le Dashboard") { NSWorkspace.shared.open(AppController.dashboard) }.buttonStyle(LinkButtonStyle())
            }
            HStack(spacing: 6) {
                TextField("Client ID", text: $clientID)
                    .textFieldStyle(WizardFieldStyle(monospaced: true))
                    .onSubmit { controller.saveClientID(clientID) }
                Button("Enregistrer") { controller.saveClientID(clientID) }.buttonStyle(PillButtonStyle(fill: .white))
            }
            errorText(controller.clientIDError)
        case .network:
            if controller.networkDenied {
                Text("macOS a refusé l’accès. Ouvre Réglages Système › Confidentialité et sécurité › Réseau local, puis active minispot.")
                    .font(.system(size: 11.5)).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
                ActionRow {
                    Button("Ouvrir Réglages Système") { controller.openLocalNetworkSettings() }.buttonStyle(PillButtonStyle(fill: .white))
                    Button("Vérifier de nouveau") { controller.allowLocalNetwork() }.buttonStyle(LinkButtonStyle())
                }
            } else if controller.networkWaiting {
                WaitingLabel(text: "En attente de ta réponse à macOS…", accent: accent)
            } else {
                Button("Continuer") { controller.allowLocalNetwork() }.buttonStyle(PillButtonStyle(fill: .white))
            }
        case .connect:
            WaitingLabel(text: "En attente de Spotify…", accent: accent)
            Button("Soloist ne se connecte pas ? Changer la clé") { controller.changeKey() }.buttonStyle(LinkButtonStyle())
        case .web:
            if controller.webWaiting {
                WaitingLabel(text: "En attente du navigateur…", accent: accent)
            } else {
                ActionRow {
                    Button("Se connecter dans le navigateur") { controller.connectWeb() }.buttonStyle(PillButtonStyle(fill: .white))
                    Button("Plus tard") { controller.skipWeb() }.buttonStyle(LinkButtonStyle())
                }
            }
            errorText(controller.webError)
        case .shortcuts:
            ActionRow {
                Button("Activer") { controller.enableShortcuts() }.buttonStyle(PillButtonStyle(fill: .white))
                Button("Passer") { controller.skipShortcuts() }.buttonStyle(LinkButtonStyle())
            }
        }
    }

    private func validateKey() {
        controller.saveKey(manualKey) { manualKey = "" }
    }

    @ViewBuilder
    private func errorText(_ message: String?) -> some View {
        if let message {
            Text(message).font(.system(size: 11.5)).foregroundStyle(Palette.amber).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The download's 6 pt white bar, and under it the phase: megabytes received, the signature check, the install.
private struct InstallBar: View {
    let text: String
    let fraction: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.well)
                    Capsule().fill(Color.white).frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 6)
            .animation(.linear(duration: 0.1), value: fraction)
            Text(text).font(.system(size: 11)).foregroundStyle(Palette.soft)
        }
        .frame(maxWidth: .infinity)
    }
}
