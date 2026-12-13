import AppKit
import MinispotCore
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A transparent panel pinned to the top centre of the screen that holds the notch.
/// It lets clicks through everywhere except over the island itself.
@MainActor
final class IslandWindow {
    static let canvas = NSSize(width: 640, height: 440)

    let panel: IslandPanel
    private let controller: AppController
    private var monitors: [Any] = []
    /// Trackpad motion not yet turned into a volume step, so slow swipes still add up.
    private var scrollCarry: CGFloat = 0

    static func targetScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    static func notchWidth() -> Double {
        let screen = targetScreen()
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return 0 }
        return Double(screen.frame.width - left.width - right.width)
    }

    static func notchHeight() -> Double {
        let inset = Double(targetScreen().safeAreaInsets.top)
        return inset > 0 ? inset : 0
    }

    init(controller: AppController) {
        self.controller = controller
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: IslandRoot(controller: controller))
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        panel.contentView = host
        place()
        panel.orderFrontRegardless()
        IslandSpace.shared.hold(panel)

        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseExited]) { [weak self] event in
            MainActor.assumeIsolated { self?.trackPointer() }
            return event
        } as Any)
        // A click anywhere else on screen folds an open panel back to the mini island.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.scrolled(event) ?? event }
        } as Any)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.place()
                self?.controller.island.notchWidth = Self.notchWidth()
            }
        }
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
    }

    private func place() {
        let screen = Self.targetScreen().frame
        panel.setFrameOrigin(NSPoint(x: screen.midX - Self.canvas.width / 2, y: screen.maxY - Self.canvas.height))
    }

    private var islandRect: NSRect {
        let size = controller.island.layout.size
        let frame = panel.frame
        return NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    private func trackPointer() {
        let inside = islandRect.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        let island = controller.island
        if inside && !island.hovering {
            island.pointerEntered()
        } else if !inside && island.hovering {
            island.pointerExited()
        }
    }

    private func clickedOutside() {
        guard !islandRect.contains(NSEvent.mouseLocation) else { return }
        controller.island.closePanel()
    }

    private func scrolled(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel else { return event }
        let island = controller.island
        switch island.layout.shape {
        case .hover, .collapsed, .flash, .announce, .ear:
            break
        case .expanded:
            // Over the open list the wheel scrolls the list; above it, it sets the volume.
            let fromTop = islandRect.maxY - NSEvent.mouseLocation.y
            let listTop = (IslandMessage(mode: island.state.mode) == nil ? 166 : 100) + controller.dy
            guard fromTop < listTop else { return event }
        case .setup:
            return event
        }
        // A trackpad reports points: 1 % of volume per 8 pt, as in the prototype (one 2 % step per 16 pt).
        // A mouse wheel reports notches: one step each.
        scrollCarry += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 16 : event.scrollingDeltaY
        let steps = scrollCarry.rounded(.towardZero)
        guard steps != 0 else { return nil }
        scrollCarry -= steps
        Task { await controller.island.scroll(deltaY: Double(steps)) }
        return nil
    }
}

// MARK: - A space above every desktop

private typealias CGSConnectionID = UInt
private typealias CGSSpaceID = UInt64
@_silgen_name("_CGSDefaultConnection") private func _CGSDefaultConnection() -> CGSConnectionID
@_silgen_name("CGSSpaceCreate") private func CGSSpaceCreate(_ cid: CGSConnectionID, _ flag: Int, _ options: NSDictionary?) -> CGSSpaceID
@_silgen_name("CGSSpaceSetAbsoluteLevel") private func CGSSpaceSetAbsoluteLevel(_ cid: CGSConnectionID, _ space: CGSSpaceID, _ level: Int)
@_silgen_name("CGSAddWindowsToSpaces") private func CGSAddWindowsToSpaces(_ cid: CGSConnectionID, _ windows: NSArray, _ spaces: NSArray)
@_silgen_name("CGSShowSpaces") private func CGSShowSpaces(_ cid: CGSConnectionID, _ spaces: NSArray)

/// Windows that only join all spaces still slide away and back when the user swipes between desktops
/// or Cmd-Tabs to an app on another one. A window placed in its own system space, above the desktops,
/// stays still like the notch. This uses private WindowServer calls, as other notch apps do.
@MainActor
final class IslandSpace {
    static let shared = IslandSpace()
    private let identifier: CGSSpaceID

    private init() {
        let connection = _CGSDefaultConnection()
        identifier = CGSSpaceCreate(connection, 1, nil)
        CGSSpaceSetAbsoluteLevel(connection, identifier, Int(Int32.max))
        CGSShowSpaces(connection, [identifier] as NSArray)
    }

    func hold(_ window: NSWindow) {
        CGSAddWindowsToSpaces(_CGSDefaultConnection(), [window.windowNumber] as NSArray, [identifier] as NSArray)
    }
}
