import AppKit
import SwiftUI

@MainActor
final class AgentMemoryGuardAppDelegate: NSObject, NSApplicationDelegate {
    static weak var monitor: MemoryGuardMonitor?

    func applicationWillTerminate(_ notification: Notification) {
        Self.monitor?.prepareForTermination()
    }
}

@main
struct AgentMemoryGuardApp: App {
    private static let menuBarPositionKey = "NSStatusItem Preferred Position Item-0"
    private static let visibleMenuBarPosition = 275

    @NSApplicationDelegateAdaptor(AgentMemoryGuardAppDelegate.self) private var appDelegate
    @StateObject private var monitor: MemoryGuardMonitor

    init() {
        let monitor = MemoryGuardMonitor()
        _monitor = StateObject(wrappedValue: monitor)
        AgentMemoryGuardAppDelegate.monitor = monitor

        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.menuBarPositionKey) == nil {
            defaults.set(Self.visibleMenuBarPosition, forKey: Self.menuBarPositionKey)
        }

        let firstDashboardKey = "hasOpenedDashboard"
        let shouldOpenDashboard = defaults.object(forKey: firstDashboardKey) == nil
            || CommandLine.arguments.contains("--dashboard")
        defaults.set(true, forKey: firstDashboardKey)
        if shouldOpenDashboard {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                monitor.openDashboard()
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MemoryGuardMenu(monitor: monitor)
        } label: {
            Image(systemName: menuBarSymbol)
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel("Agent Memory Guard")
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarSymbol: String {
        if !monitor.pausedWorkloads.isEmpty {
            return "pause.circle.fill"
        }
        return monitor.isGuarding ? "memorychip.fill" : "memorychip"
    }
}
