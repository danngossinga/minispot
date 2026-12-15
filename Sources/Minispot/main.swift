import AppKit
import MinispotCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: AppController!
    private var island: IslandWindow!
    private var statusItem: NSStatusItem!
    private var settings: NSWindow?
    private var picker: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let demo = Demo.isOn ? DemoEngine() : nil
        controller = AppController(demo: demo)
        if let demo { showPicker(demo) }
        island = IslandWindow(controller: controller)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Demo.isOn
            ? NSImage(systemSymbolName: "theatermasks.fill", accessibilityDescription: "minispot, mode états")
            : MenuBarLogo.image
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        controller.launch()
    }

    private func showPicker(_ engine: DemoEngine) {
        let panel = NSPanel(contentViewController: NSHostingController(rootView: DemoPicker(controller: controller, engine: engine)))
        panel.title = "États de minispot"
        panel.styleMask = [.titled, .closable, .utilityWindow]
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        // minispot never comes to the front, so a panel that hides on deactivate would never show.
        panel.hidesOnDeactivate = false
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.minX + 40, y: screen.maxY - 120))
        }
        panel.orderFrontRegardless()
        picker = panel
    }

    /// Rebuilt each time it opens, so the status line, the checkmarks and the greyed command are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let items = TrayMenu.items(demo: Demo.isOn, status: controller.updates.statusLine, installing: controller.updates.busy,
                                   openAtLogin: SMAppService.mainApp.status == .enabled,
                                   automaticUpdates: controller.automaticUpdates, version: version)
        menu.removeAllItems()
        for item in items { menu.addItem(menuItem(item)) }
    }

    private func menuItem(_ item: TrayItem) -> NSMenuItem {
        switch item {
        case .separator:
            return .separator()
        case .info(let text):
            let line = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            line.isEnabled = false
            return line
        case .command(let command, let enabled):
            let line = NSMenuItem(title: command.title, action: #selector(run(_:)), keyEquivalent: command == .settings ? "," : command == .quit ? "q" : "")
            line.representedObject = command.title
            line.isEnabled = enabled
            line.target = self
            return line
        case .setting(let setting, let on):
            let line = NSMenuItem(title: setting.title, action: #selector(toggle(_:)), keyEquivalent: "")
            line.representedObject = setting.title
            line.state = on ? .on : .off
            line.target = self
            return line
        }
    }

    @objc private func run(_ sender: NSMenuItem) {
        switch sender.representedObject as? String {
        case TrayCommand.updateSoloist.title: controller.updateSoloistFromMenu()
        case TrayCommand.settings.title: openSettings()
        case TrayCommand.showStates.title: showStates()
        case TrayCommand.quit.title: NSApp.terminate(nil)
        default: break
        }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        let on = sender.state != .on
        switch sender.representedObject as? String {
        case TraySetting.openAtLogin.title: setOpenAtLogin(on)
        case TraySetting.automaticUpdates.title: controller.automaticUpdates = on
        default: break
        }
    }

    private func setOpenAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            controller.island.show("macOS a refusé de changer l’ouverture de session")
        }
        // macOS may hold a new login item until it is allowed in System Settings.
        if on, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    private func showStates() { picker?.orderFrontRegardless() }

    private func openSettings() {
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(controller: controller)))
            window.title = "Réglages de minispot"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.center()
        settings?.makeKeyAndOrderFront(nil)
    }

    /// Every quit comes here, the menu's included, and stops the Soloist minispot runs, even if its binary is gone.
    /// The reply runs on the main queue, so terminate must never be called from a job already running there (a
    /// main-actor task included): it would wait for a reply that cannot start.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await controller.quit()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// The menu bar icon: minispot's disc with its « m » cut out, as a template image so macOS paints it black on a
/// light bar and white on a dark one.
enum MenuBarLogo {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // The logo is drawn on a 512 pt square, y pointing down like the SVG it comes from.
            context.scaleBy(x: rect.width / 512, y: rect.height / 512)
            context.setFillColor(NSColor.black.cgColor)
            context.fillEllipse(in: CGRect(x: 8, y: 8, width: 496, height: 496))
            let m = CGMutablePath()
            m.move(to: CGPoint(x: 148, y: 333)); m.addLine(to: CGPoint(x: 148, y: 233))
            m.addArc(center: CGPoint(x: 202, y: 233), radius: 54, startAngle: .pi, endAngle: 0, clockwise: false)
            m.addLine(to: CGPoint(x: 256, y: 333))
            m.move(to: CGPoint(x: 256, y: 233))
            m.addArc(center: CGPoint(x: 310, y: 233), radius: 54, startAngle: .pi, endAngle: 0, clockwise: false)
            m.addLine(to: CGPoint(x: 364, y: 333))
            context.setBlendMode(.clear)
            context.setLineWidth(48)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(m)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "minispot"
        return image
    }()
}

struct SettingsView: View {
    let controller: AppController
    @State private var clientID = UserDefaults.standard.string(forKey: "clientID") ?? ""

    var body: some View {
        Form {
            Section("App Spotify") {
                TextField("Client ID", text: $clientID).font(.system(.body, design: .monospaced))
                Text("URI de retour à inscrire dans l’app : \(SpotifyAuth.redirectURI)").font(.caption).foregroundStyle(.secondary)
                if let error = controller.clientIDError { Text(error).font(.caption).foregroundStyle(.orange) }
                Button("Enregistrer") { controller.saveClientID(clientID) }
            }
        }
        .formStyle(.grouped)
        // A grouped form scrolls and has no height of its own: without this the window opens as a bare title bar.
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 420)
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
