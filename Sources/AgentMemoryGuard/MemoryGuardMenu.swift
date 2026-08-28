import AppKit
import SwiftUI

struct MemoryGuardMenu: View {
    @ObservedObject var monitor: MemoryGuardMonitor

    var body: some View {
        Button("Open Memory Dashboard…") {
            monitor.openDashboard()
        }
        .keyboardShortcut("d")

        Button(monitor.isGuarding ? "Turn Automatic Guard Off" : "Turn Automatic Guard On") {
            monitor.isGuarding.toggle()
        }

        Divider()

        Text(monitor.statusMessage)

        if let memory = monitor.currentSystemMemory {
            Text("Headroom: \(MemoryFormatting.compact(memory.headroomBytes))")
            Text("Agent workloads: \(MemoryFormatting.compact(monitor.managedBytes))")
        }

        if !monitor.pausedWorkloads.isEmpty {
            Button("Resume All Paused Workloads") {
                monitor.resumeAll()
            }
        }

        Button(monitor.isScanning ? "Scanning…" : "Scan Now") {
            monitor.scanNow()
        }
        .disabled(monitor.isScanning)

        Toggle(
            "Open at Login",
            isOn: Binding(
                get: { monitor.launchAtLoginEnabled },
                set: { monitor.setLaunchAtLogin($0) }
            )
        )

        Divider()

        Text("Agent Memory Guard 0.1.0")

        Button("Quit and Resume Everything") {
            monitor.prepareForTermination()
            NSApplication.shared.terminate(nil)
        }
    }
}
