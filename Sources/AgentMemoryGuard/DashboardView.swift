import Charts
import SwiftUI

struct DashboardView: View {
    @ObservedObject var monitor: MemoryGuardMonitor

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                dashboardHeader
                overviewCards
                headroomRunway
                appMemorySection

                HStack(alignment: .top, spacing: 16) {
                    workloadsSection
                    guardRulesSection
                }

                activitySection
            }
            .padding(22)
        }
        .background(Color.guardCanvas)
        .frame(minWidth: 880, minHeight: 640)
    }

    private var dashboardHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.guardCyan.opacity(0.16))
                Image(systemName: monitor.pausedWorkloads.isEmpty ? "memorychip.fill" : "pause.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.guardCyan)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 2) {
                Text("Agent Memory Guard")
                    .font(.system(.title, design: .rounded, weight: .bold))
                Text(monitor.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            PressureBadge(level: monitor.pressureLevel)

            Toggle("Automatic guard", isOn: $monitor.isGuarding)
                .toggleStyle(.switch)
                .font(.callout.weight(.medium))
        }
    }

    private var overviewCards: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            MetricCard(
                title: "Headroom",
                value: monitor.currentSystemMemory.map { MemoryFormatting.compact($0.headroomBytes) } ?? "—",
                note: "before recovery threshold",
                color: headroomColor,
                symbol: "gauge.with.dots.needle.33percent"
            )
            MetricCard(
                title: "Agent workloads",
                value: MemoryFormatting.compact(monitor.managedBytes),
                note: "Codex, Claude and compilers",
                color: .guardCyan,
                symbol: "cpu.fill"
            )
            MetricCard(
                title: "Compressed",
                value: monitor.currentSystemMemory.map { MemoryFormatting.compact($0.compressedBytes) } ?? "—",
                note: "memory macOS has compressed",
                color: .guardViolet,
                symbol: "arrow.down.right.and.arrow.up.left"
            )
            MetricCard(
                title: "Paused",
                value: "\(monitor.pausedWorkloads.count)",
                note: "reversible SIGSTOP actions",
                color: monitor.pausedWorkloads.isEmpty ? .secondary : .guardAmber,
                symbol: "pause.circle.fill"
            )
        }
    }

    private var headroomRunway: some View {
        GuardCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading(
                    title: "Headroom runway",
                    subtitle: "Safe space remaining in physical memory. The floor marks where automatic protection acts."
                )

                Chart(Array(monitor.timeline.suffix(180))) { sample in
                    AreaMark(
                        x: .value("Time", sample.capturedAt),
                        y: .value("Headroom", MemoryFormatting.gigabytes(sample.headroomBytes))
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.guardCyan.opacity(0.5), Color.guardCyan.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Time", sample.capturedAt),
                        y: .value("Headroom", MemoryFormatting.gigabytes(sample.headroomBytes))
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .foregroundStyle(Color.guardCyan)
                }
                .chartYScale(domain: 0...physicalMemoryGB)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(.secondary.opacity(0.12))
                        AxisValueLabel {
                            if let amount = value.as(Double.self) {
                                Text("\(amount.formatted(.number.precision(.fractionLength(0)))) GB")
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) {
                        AxisGridLine().foregroundStyle(.clear)
                        AxisValueLabel(format: .dateTime.hour().minute().second())
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if let plotFrame = proxy.plotFrame,
                           let criticalY = proxy.position(forY: monitor.settings.criticalHeadroomGB) {
                            let frame = geometry[plotFrame]
                            Rectangle()
                                .fill(Color.guardCoral.opacity(0.09))
                                .frame(width: frame.width, height: max(0, frame.maxY - criticalY))
                                .position(x: frame.midX, y: criticalY + max(0, frame.maxY - criticalY) / 2)
                        }
                    }
                }
                .frame(height: 190)

                HStack(spacing: 18) {
                    Label("Pause floor · \(monitor.settings.criticalHeadroomGB.formatted()) GB", systemImage: "minus")
                        .foregroundStyle(Color.guardCoral)
                    Label("Resume line · \(monitor.settings.resumeHeadroomGB.formatted()) GB", systemImage: "arrow.up")
                        .foregroundStyle(Color.guardCyan)
                    Spacer()
                    Text("Samples every 5 seconds · last 15 minutes")
                        .foregroundStyle(.tertiary)
                }
                .font(.caption)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Memory headroom timeline")
    }

    private var appMemorySection: some View {
        GuardCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(
                    title: "Big app memory",
                    subtitle: "Each line includes the app and its child processes, so Chrome renderers and Terminal agents stay together."
                )

                HStack(spacing: 20) {
                    ForEach(monitor.groups) { group in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(color(for: group.category))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(group.category.rawValue)
                                    .font(.caption.weight(.medium))
                                Text("\(MemoryFormatting.compact(group.bytes))  \(MemoryFormatting.signedCompact(group.deltaBytes)) / 30s")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Chart(Array(monitor.timeline.suffix(180))) { sample in
                    ForEach(AppCategory.allCases) { category in
                        LineMark(
                            x: .value("Time", sample.capturedAt),
                            y: .value("Memory", MemoryFormatting.gigabytes(sample.categoryBytes[category] ?? 0)),
                            series: .value("App", category.rawValue)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .foregroundStyle(color(for: category))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(.secondary.opacity(0.12))
                        AxisValueLabel {
                            if let amount = value.as(Double.self) {
                                Text("\(amount.formatted(.number.precision(.fractionLength(0...1)))) GB")
                            }
                        }
                    }
                }
                .chartXAxis(.hidden)
                .frame(height: 150)
            }
        }
    }

    private var workloadsSection: some View {
        GuardCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading(
                    title: "Intervention targets",
                    subtitle: "TypeScript is paused first. Agent fallback only uses CLI agents hosted by Terminal."
                )

                let workloads = visibleWorkloads
                if workloads.isEmpty {
                    Label("No active Codex, Claude or TypeScript workload found.", systemImage: "checkmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(workloads.enumerated()), id: \.element.id) { index, workload in
                            WorkloadRow(
                                workload: workload,
                                isPaused: monitor.isPaused(workload),
                                onPause: { monitor.manualPause(workload) }
                            )
                            if index < workloads.count - 1 {
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }

                if !monitor.pausedWorkloads.isEmpty {
                    Divider()
                    ForEach(monitor.pausedWorkloads) { paused in
                        HStack {
                            Image(systemName: "pause.circle.fill")
                                .foregroundStyle(Color.guardAmber)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(paused.title).font(.callout.weight(.semibold))
                                Text(paused.reason).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Resume") { monitor.resume(paused) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var guardRulesSection: some View {
        GuardCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(
                    title: "Guard rules",
                    subtitle: "Hysteresis prevents pause–resume flapping. Changes are saved locally."
                )

                RuleSlider(
                    label: "Growing workload limit",
                    value: binding(\.managedLimitGB),
                    range: 8...80,
                    step: 1,
                    suffix: "GB"
                )
                RuleSlider(
                    label: "Critical headroom",
                    value: binding(\.criticalHeadroomGB),
                    range: 1...12,
                    step: 1,
                    suffix: "GB"
                )
                RuleSlider(
                    label: "Resume headroom",
                    value: binding(\.resumeHeadroomGB),
                    range: 3...24,
                    step: 1,
                    suffix: "GB"
                )
                RuleSlider(
                    label: "Healthy cooldown",
                    value: binding(\.recoverySeconds),
                    range: 10...120,
                    step: 10,
                    suffix: "sec"
                )

                Toggle("Pause a Terminal agent when no compiler is found", isOn: binding(\.allowAgentFallback))
                    .font(.caption)

                Toggle(
                    "Open at login",
                    isOn: Binding(
                        get: { monitor.launchAtLoginEnabled },
                        set: { monitor.setLaunchAtLogin($0) }
                    )
                )
                .font(.caption)
            }
        }
        .frame(width: 365, alignment: .top)
    }

    private var activitySection: some View {
        GuardCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(
                    title: "Guard activity",
                    subtitle: "Only action summaries are stored locally; command lines and Terminal contents are not logged."
                )

                if monitor.events.isEmpty {
                    Text("Automatic and manual pause–resume actions will appear here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(Array(monitor.events.prefix(8).enumerated()), id: \.element.id) { index, event in
                        EventRow(event: event)
                        if index < min(monitor.events.count, 8) - 1 {
                            Divider().opacity(0.45)
                        }
                    }
                }
            }
        }
    }

    private var visibleWorkloads: [AgentWorkload] {
        guard let inventory = monitor.currentInventory else { return [] }
        let compilers = inventory.compilerWorkloads
        let compilerIDs = Set(compilers.map(\.root.identity))
        let agents = inventory.agentWorkloads.filter { !compilerIDs.contains($0.root.identity) }
        return Array((compilers + agents).prefix(7))
    }

    private var physicalMemoryGB: Double {
        max(8, monitor.currentSystemMemory.map { MemoryFormatting.gigabytes($0.physicalBytes) } ?? 32)
    }

    private var headroomColor: Color {
        guard let memory = monitor.currentSystemMemory else { return .secondary }
        if memory.headroomBytes <= UInt64(monitor.settings.criticalHeadroomGB * MemoryFormatting.gib) {
            return .guardCoral
        }
        if monitor.pressureLevel == .warning { return .guardAmber }
        return .guardCyan
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<GuardSettings, Value>) -> Binding<Value> {
        Binding(
            get: { monitor.settings[keyPath: keyPath] },
            set: { monitor.settings[keyPath: keyPath] = $0 }
        )
    }

    private func color(for category: AppCategory) -> Color {
        switch category {
        case .terminal: .guardCyan
        case .chatGPT: .guardViolet
        case .claude: .guardAmber
        case .chrome: .guardCoral
        }
    }
}

private struct GuardCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.guardCard)
                    .shadow(color: .black.opacity(0.035), radius: 12, y: 4)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.primary.opacity(0.055), lineWidth: 1)
            }
    }
}

private struct SectionHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(.headline, design: .rounded, weight: .semibold))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let note: String
    let color: Color
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol).foregroundStyle(color)
            }
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(note)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.guardCard)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(color.opacity(0.75))
                .frame(height: 2)
                .clipShape(.rect(bottomLeadingRadius: 14, bottomTrailingRadius: 14))
        }
    }
}

private struct PressureBadge: View {
    let level: MemoryPressureLevel

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("Pressure \(level.title)")
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color.opacity(0.12), in: Capsule())
        .foregroundStyle(color)
    }

    private var color: Color {
        switch level {
        case .normal: .guardCyan
        case .warning: .guardAmber
        case .critical: .guardCoral
        }
    }
}

private struct WorkloadRow: View {
    let workload: AgentWorkload
    let isPaused: Bool
    let onPause: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: workload.kind == .compiler ? "hammer.fill" : "cpu")
                .frame(width: 22)
                .foregroundStyle(workload.kind == .compiler ? Color.guardAmber : Color.guardCyan)
            VStack(alignment: .leading, spacing: 2) {
                Text(workload.title)
                    .font(.callout.weight(.semibold))
                HStack(spacing: 7) {
                    Text(workload.hostCategory?.rawValue ?? "Local process")
                    Text("·")
                    Text("\(workload.processIdentities.count) processes")
                    if workload.compilerCount > 0, workload.kind != .compiler {
                        Text("· \(workload.compilerCount) tsc")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(MemoryFormatting.compact(workload.bytes))
                .font(.system(.caption, design: .monospaced, weight: .medium))
            Button(isPaused ? "Paused" : "Pause") { onPause() }
                .disabled(isPaused)
                .controlSize(.small)
        }
        .padding(.vertical, 7)
    }
}

private struct RuleSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let suffix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                Text("\(value.formatted(.number.precision(.fractionLength(0...1)))) \(suffix)")
                    .font(.system(.caption, design: .monospaced, weight: .medium))
            }
            .font(.caption)
            Slider(value: $value, in: range, step: step)
                .tint(.guardCyan)
        }
    }
}

private struct EventRow: View {
    let event: GuardEvent

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.callout.weight(.medium))
                Text(event.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(event.date.formatted(date: .abbreviated, time: .standard))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private var color: Color {
        switch event.severity {
        case .info: .guardCyan
        case .warning: .guardAmber
        case .critical: .guardCoral
        }
    }
}

private extension Color {
    static let guardCanvas = Color(nsColor: .windowBackgroundColor)
    static let guardCard = Color(nsColor: .controlBackgroundColor)
    static let guardCyan = Color(red: 0.12, green: 0.68, blue: 0.72)
    static let guardViolet = Color(red: 0.49, green: 0.42, blue: 0.90)
    static let guardAmber = Color(red: 0.92, green: 0.61, blue: 0.16)
    static let guardCoral = Color(red: 0.92, green: 0.31, blue: 0.30)
}
