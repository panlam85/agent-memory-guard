import AppKit
import SwiftUI

@MainActor
final class DashboardWindowController {
    private var windowController: NSWindowController?

    func show(monitor: MemoryGuardMonitor) {
        NSApplication.shared.setActivationPolicy(.accessory)

        if let windowController {
            windowController.showWindow(nil)
            windowController.window?.makeKeyAndOrderFront(nil)
            windowController.window?.orderFrontRegardless()
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(
            rootView: DashboardView(monitor: monitor)
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Agent Memory Guard"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 1_080, height: 760))
        window.minSize = NSSize(width: 880, height: 640)
        window.center()
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor.windowBackgroundColor

        let controller = NSWindowController(window: window)
        windowController = controller
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
