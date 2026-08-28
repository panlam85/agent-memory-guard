import AppKit
import Combine
import Dispatch
import Foundation
import ServiceManagement

@MainActor
final class MemoryGuardMonitor: ObservableObject {
    private enum DefaultsKey {
        static let isGuarding = "isGuarding"
        static let managedLimitGB = "managedLimitGB"
        static let minimumGrowthGB = "minimumGrowthGB"
        static let criticalHeadroomGB = "criticalHeadroomGB"
        static let resumeHeadroomGB = "resumeHeadroomGB"
        static let recoverySeconds = "recoverySeconds"
        static let allowAgentFallback = "allowAgentFallback"
    }

    @Published var isGuarding: Bool {
        didSet {
            defaults.set(isGuarding, forKey: DefaultsKey.isGuarding)
            if !isGuarding, oldValue {
                resumeAutomaticallyPaused(reason: "Automatic guarding was turned off.")
            }
            statusMessage = isGuarding ? "Watching memory pressure." : "Watching only; automatic pauses are off."
        }
    }

    @Published private(set) var settings: GuardSettings {
        didSet {
            persistSettings()
        }
    }

    @Published private(set) var pressureLevel: MemoryPressureLevel = .normal
    @Published private(set) var currentInventory: InventorySnapshot?
    @Published private(set) var groups: [AppMemoryGroup] = AppCategory.allCases.map {
        AppMemoryGroup(category: $0, bytes: 0, processCount: 0, deltaBytes: 0)
    }
    @Published private(set) var timeline: [MemoryTimelineSample] = []
    @Published private(set) var pausedWorkloads: [PausedWorkload] = []
    @Published private(set) var events: [GuardEvent] = []
    @Published private(set) var statusMessage = "Starting memory monitor…"
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var isScanning = false

    private let defaults: UserDefaults
    private let scanner: ProcessScanner
    private let processController: ProcessController
    private let stateStore: LocalStateStore
    private let dashboardWindowController = DashboardWindowController()
    private var policy = GuardPolicy()
    private var monitorTask: Task<Void, Never>?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var lastAutomaticPauseAt: Date?

    var currentSystemMemory: SystemMemorySnapshot? { currentInventory?.systemMemory }
    var managedBytes: UInt64 { timeline.last?.managedBytes ?? 0 }
    var automaticPausedCount: Int { pausedWorkloads.filter(\.automatic).count }

    init(
        defaults: UserDefaults = .standard,
        scanner: ProcessScanner = ProcessScanner(),
        processController: ProcessController? = nil,
        stateStore: LocalStateStore = LocalStateStore(),
        startMonitoring: Bool = true
    ) {
        self.defaults = defaults
        self.scanner = scanner
        self.processController = processController ?? ProcessController(scanner: scanner)
        self.stateStore = stateStore

        self.isGuarding = defaults.object(forKey: DefaultsKey.isGuarding) != nil
            ? defaults.bool(forKey: DefaultsKey.isGuarding)
            : false
        self.settings = GuardSettings(
            managedLimitGB: defaults.object(forKey: DefaultsKey.managedLimitGB) != nil
                ? defaults.double(forKey: DefaultsKey.managedLimitGB) : 20,
            minimumGrowthGB: defaults.object(forKey: DefaultsKey.minimumGrowthGB) != nil
                ? defaults.double(forKey: DefaultsKey.minimumGrowthGB) : 0.5,
            criticalHeadroomGB: defaults.object(forKey: DefaultsKey.criticalHeadroomGB) != nil
                ? defaults.double(forKey: DefaultsKey.criticalHeadroomGB) : 2,
            resumeHeadroomGB: defaults.object(forKey: DefaultsKey.resumeHeadroomGB) != nil
                ? defaults.double(forKey: DefaultsKey.resumeHeadroomGB) : 6,
            recoverySeconds: defaults.object(forKey: DefaultsKey.recoverySeconds) != nil
                ? defaults.double(forKey: DefaultsKey.recoverySeconds) : 30,
            allowAgentFallback: defaults.object(forKey: DefaultsKey.allowAgentFallback) != nil
                ? defaults.bool(forKey: DefaultsKey.allowAgentFallback) : true
        ).normalized()
        self.events = stateStore.loadEvents()
        self.launchAtLoginEnabled = SMAppService.mainApp.status == .enabled

        recoverStrandedProcesses()
        if startMonitoring {
            startPressureMonitoring()
            startSampling()
        }
    }

    deinit {
        monitorTask?.cancel()
        pressureSource?.cancel()
    }

    func scanNow() {
        guard !isScanning else { return }
        captureSnapshot()
    }

    func openDashboard() {
        dashboardWindowController.show(monitor: self)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
            recordEvent(
                severity: .info,
                title: launchAtLoginEnabled ? "Open at login enabled" : "Open at login disabled",
                detail: "Agent Memory Guard launch behavior changed."
            )
        } catch {
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
            statusMessage = "Launch-at-login change failed: \(error.localizedDescription)"
        }
    }

    func updateSetting<Value>(_ keyPath: WritableKeyPath<GuardSettings, Value>, to value: Value) {
        var updated = settings
        updated[keyPath: keyPath] = value
        settings = updated.normalized()
    }

    func manualPause(_ workload: AgentWorkload) {
        pause(workload, reason: "Paused manually.", automatic: false)
    }

    func resume(_ paused: PausedWorkload, reason: String = "Resumed manually.") {
        let resumed = processController.resume(identities: paused.processIdentities)
        pausedWorkloads.removeAll { $0.id == paused.id }
        stateStore.savePausedWorkloads(pausedWorkloads)
        recordEvent(
            severity: .info,
            title: "Resumed \(paused.title)",
            detail: "\(reason) Continued \(resumed.count) process\(resumed.count == 1 ? "" : "es")."
        )
    }

    func resumeAll(reason: String = "Resumed manually.") {
        let workloads = pausedWorkloads
        for paused in workloads {
            resume(paused, reason: reason)
        }
    }

    func prepareForTermination() {
        guard !pausedWorkloads.isEmpty else { return }
        for workload in pausedWorkloads {
            _ = processController.resume(identities: workload.processIdentities)
        }
        pausedWorkloads = []
        stateStore.savePausedWorkloads([])
    }

    func isPaused(_ workload: AgentWorkload) -> Bool {
        pausedWorkloads.contains { paused in
            paused.processIdentities.contains(workload.root.identity)
        }
    }

    private func startSampling() {
        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.captureSnapshot()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func captureSnapshot() {
        guard !isScanning else { return }
        isScanning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let scanner = self.scanner
            let inventory = await Task.detached(priority: .utility) {
                scanner.scan()
            }.value
            self.apply(inventory)
            self.isScanning = false
        }
    }

    private func apply(_ inventory: InventorySnapshot) {
        currentInventory = inventory
        let previousReference = timeline.last { sample in
            sample.capturedAt <= inventory.capturedAt.addingTimeInterval(-30)
        } ?? timeline.first

        let categoryBytes = Dictionary(uniqueKeysWithValues: inventory.groups.map {
            ($0.category, $0.bytes)
        })
        groups = inventory.groups.map { group in
            let oldBytes = previousReference?.categoryBytes[group.category] ?? group.bytes
            return AppMemoryGroup(
                category: group.category,
                bytes: group.bytes,
                processCount: group.processCount,
                deltaBytes: signedDifference(group.bytes, oldBytes)
            )
        }

        let managed = managedFootprint(in: inventory)
        timeline.append(
            MemoryTimelineSample(
                capturedAt: inventory.capturedAt,
                usedBytes: inventory.systemMemory.usedBytes,
                headroomBytes: inventory.systemMemory.headroomBytes,
                managedBytes: managed,
                categoryBytes: categoryBytes
            )
        )
        if timeline.count > 180 {
            timeline.removeFirst(timeline.count - 180)
        }

        statusMessage = statusText(inventory: inventory, managed: managed)
        evaluateGuard(inventory: inventory, managed: managed, reference: previousReference)
    }

    private func evaluateGuard(
        inventory: InventorySnapshot,
        managed: UInt64,
        reference: MemoryTimelineSample?
    ) {
        guard isGuarding else { return }

        let pausedIdentities = Set(
            pausedWorkloads.filter(\.automatic).flatMap(\.processIdentities)
        )
        let pausedBytes = inventory.records.reduce(UInt64(0)) { partial, record in
            pausedIdentities.contains(record.identity) ? partial &+ record.footprintBytes : partial
        }
        let activeManaged = managed >= pausedBytes ? managed - pausedBytes : 0
        let oldManaged = reference?.managedBytes ?? activeManaged
        let managedDelta = signedDifference(activeManaged, oldManaged)

        let decision = policy.evaluate(
            now: inventory.capturedAt,
            pressure: pressureLevel,
            headroomBytes: inventory.systemMemory.headroomBytes,
            managedBytes: activeManaged,
            managedDeltaBytes: managedDelta,
            hasAutomaticallyPausedWorkloads: automaticPausedCount > 0,
            settings: settings
        )

        switch decision {
        case .none:
            break
        case let .pause(reason):
            if let lastAutomaticPauseAt,
               inventory.capturedAt.timeIntervalSince(lastAutomaticPauseAt) < 10 {
                return
            }
            guard let candidate = automaticPauseCandidate(in: inventory) else {
                statusMessage = "Pressure is high, but no safe agent or TypeScript workload was found to pause."
                return
            }
            lastAutomaticPauseAt = inventory.capturedAt
            pause(candidate, reason: reason, automatic: true)
        case let .resume(reason):
            resumeAutomaticallyPaused(reason: reason)
        }
    }

    private func automaticPauseCandidate(in inventory: InventorySnapshot) -> AgentWorkload? {
        let alreadyPaused = Set(pausedWorkloads.flatMap(\.processIdentities))
        if let compiler = inventory.compilerWorkloads.first(where: {
            !alreadyPaused.contains($0.root.identity)
        }) {
            return compiler
        }

        guard settings.allowAgentFallback else { return nil }
        return inventory.agentWorkloads.first {
            $0.hostCategory == .terminal && !alreadyPaused.contains($0.root.identity)
        }
    }

    private func pause(_ workload: AgentWorkload, reason: String, automatic: Bool) {
        guard !isPaused(workload) else { return }

        let provisional = PausedWorkload(
            id: UUID(),
            rootIdentity: workload.root.identity,
            title: workload.title,
            kind: workload.kind,
            processIdentities: workload.processIdentities,
            bytesBeforePause: workload.bytes,
            pausedAt: Date(),
            reason: reason,
            automatic: automatic
        )

        pausedWorkloads.append(provisional)
        stateStore.savePausedWorkloads(pausedWorkloads)
        let stopped = processController.pause(identities: workload.processIdentities)

        guard !stopped.isEmpty else {
            pausedWorkloads.removeAll { $0.id == provisional.id }
            stateStore.savePausedWorkloads(pausedWorkloads)
            statusMessage = "The selected workload ended before it could be paused."
            return
        }

        if stopped != provisional.processIdentities {
            let confirmed = PausedWorkload(
                id: provisional.id,
                rootIdentity: provisional.rootIdentity,
                title: provisional.title,
                kind: provisional.kind,
                processIdentities: stopped,
                bytesBeforePause: provisional.bytesBeforePause,
                pausedAt: provisional.pausedAt,
                reason: provisional.reason,
                automatic: provisional.automatic
            )
            if let index = pausedWorkloads.firstIndex(where: { $0.id == provisional.id }) {
                pausedWorkloads[index] = confirmed
            }
            stateStore.savePausedWorkloads(pausedWorkloads)
        }

        statusMessage = "Paused \(workload.title). \(reason)"
        recordEvent(
            severity: automatic ? .critical : .warning,
            title: "Paused \(workload.title)",
            detail: "\(reason) Stopped \(stopped.count) process\(stopped.count == 1 ? "" : "es") with SIGSTOP."
        )
    }

    private func resumeAutomaticallyPaused(reason: String) {
        let automatic = pausedWorkloads.filter(\.automatic)
        for paused in automatic {
            resume(paused, reason: reason)
        }
    }

    private func recoverStrandedProcesses() {
        let stranded = stateStore.loadPausedWorkloads()
        guard !stranded.isEmpty else { return }

        var resumedCount = 0
        for workload in stranded {
            resumedCount += processController.resume(identities: workload.processIdentities).count
        }
        stateStore.savePausedWorkloads([])
        recordEvent(
            severity: .warning,
            title: "Recovered paused processes",
            detail: "Resumed \(resumedCount) matching process\(resumedCount == 1 ? "" : "es") left by an earlier app exit."
        )
    }

    private func startPressureMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            guard let source else { return }
            let data = source.data
            Task { @MainActor [weak self] in
                guard let self else { return }
                if data.contains(.critical) {
                    self.pressureLevel = .critical
                } else if data.contains(.warning) {
                    self.pressureLevel = .warning
                } else {
                    self.pressureLevel = .normal
                }
                if self.isGuarding, self.pressureLevel != .normal {
                    self.captureSnapshot()
                }
            }
        }
        pressureSource = source
        source.resume()
    }

    private func managedFootprint(in inventory: InventorySnapshot) -> UInt64 {
        let identities = Set(
            inventory.compilerWorkloads.flatMap(\.processIdentities)
                + inventory.agentWorkloads.flatMap(\.processIdentities)
        )
        return inventory.records.reduce(UInt64(0)) { partial, record in
            identities.contains(record.identity) ? partial &+ record.footprintBytes : partial
        }
    }

    private func statusText(inventory: InventorySnapshot, managed: UInt64) -> String {
        if !pausedWorkloads.isEmpty {
            return "\(pausedWorkloads.count) workload\(pausedWorkloads.count == 1 ? "" : "s") paused; waiting for healthy headroom."
        }
        if pressureLevel == .critical {
            return "Critical memory pressure detected."
        }
        let headroom = MemoryFormatting.compact(inventory.systemMemory.headroomBytes)
        let agentMemory = MemoryFormatting.compact(managed)
        return "\(headroom) headroom · \(agentMemory) in agent workloads."
    }

    private func persistSettings() {
        defaults.set(settings.managedLimitGB, forKey: DefaultsKey.managedLimitGB)
        defaults.set(settings.minimumGrowthGB, forKey: DefaultsKey.minimumGrowthGB)
        defaults.set(settings.criticalHeadroomGB, forKey: DefaultsKey.criticalHeadroomGB)
        defaults.set(settings.resumeHeadroomGB, forKey: DefaultsKey.resumeHeadroomGB)
        defaults.set(settings.recoverySeconds, forKey: DefaultsKey.recoverySeconds)
        defaults.set(settings.allowAgentFallback, forKey: DefaultsKey.allowAgentFallback)
    }

    private func recordEvent(severity: GuardEventSeverity, title: String, detail: String) {
        events.insert(
            GuardEvent(
                id: UUID(),
                date: Date(),
                severity: severity,
                title: title,
                detail: detail
            ),
            at: 0
        )
        if events.count > 200 {
            events.removeLast(events.count - 200)
        }
        stateStore.saveEvents(events)
    }

    private func signedDifference(_ current: UInt64, _ previous: UInt64) -> Int64 {
        if current >= previous {
            return Int64(clamping: current - previous)
        }
        return -Int64(clamping: previous - current)
    }
}
