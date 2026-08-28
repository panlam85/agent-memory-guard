import Foundation

enum MemoryPressureLevel: String, Codable, Sendable {
    case normal
    case warning
    case critical

    var title: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Warning"
        case .critical: "Critical"
        }
    }
}

enum AppCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case terminal = "Terminal + agents"
    case chatGPT = "ChatGPT"
    case claude = "Claude"
    case chrome = "Google Chrome"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .terminal: "terminal.fill"
        case .chatGPT: "bubble.left.and.text.bubble.right.fill"
        case .claude: "sparkles"
        case .chrome: "globe"
        }
    }
}

struct ProcessIdentity: Hashable, Codable, Sendable {
    let pid: Int32
    let startTime: UInt64
}

struct ProcessRecord: Identifiable, Hashable, Sendable {
    let pid: Int32
    let parentPID: Int32
    let processGroupID: Int32
    let userID: UInt32
    let status: UInt32
    let startTime: UInt64
    let name: String
    let executablePath: String
    let arguments: [String]
    let footprintBytes: UInt64

    var id: ProcessIdentity { identity }
    var identity: ProcessIdentity { ProcessIdentity(pid: pid, startTime: startTime) }
    var commandLine: String { arguments.joined(separator: " ") }
}

struct SystemMemorySnapshot: Sendable {
    let physicalBytes: UInt64
    let usedBytes: UInt64
    let headroomBytes: UInt64
    let compressedBytes: UInt64
}

struct AppMemoryGroup: Identifiable, Sendable {
    let category: AppCategory
    let bytes: UInt64
    let processCount: Int
    let deltaBytes: Int64

    var id: AppCategory { category }
}

enum WorkloadKind: String, Codable, Sendable {
    case compiler
    case codex
    case claude

    var title: String {
        switch self {
        case .compiler: "TypeScript compiler"
        case .codex: "Codex agent"
        case .claude: "Claude agent"
        }
    }
}

struct AgentWorkload: Identifiable, Sendable {
    let root: ProcessRecord
    let kind: WorkloadKind
    let hostCategory: AppCategory?
    let processIdentities: [ProcessIdentity]
    let bytes: UInt64
    let compilerCount: Int

    var id: ProcessIdentity { root.identity }
    var title: String { "\(kind.title) · PID \(root.pid)" }
}

struct InventorySnapshot: Sendable {
    let capturedAt: Date
    let systemMemory: SystemMemorySnapshot
    let records: [ProcessRecord]
    let categoryByPID: [Int32: AppCategory]
    let groups: [AppMemoryGroup]
    let compilerWorkloads: [AgentWorkload]
    let agentWorkloads: [AgentWorkload]
}

struct MemoryTimelineSample: Identifiable, Sendable {
    let id = UUID()
    let capturedAt: Date
    let usedBytes: UInt64
    let headroomBytes: UInt64
    let managedBytes: UInt64
    let categoryBytes: [AppCategory: UInt64]
}

struct PausedWorkload: Identifiable, Codable, Sendable {
    let id: UUID
    let rootIdentity: ProcessIdentity
    let title: String
    let kind: WorkloadKind
    let processIdentities: [ProcessIdentity]
    let bytesBeforePause: UInt64
    let pausedAt: Date
    let reason: String
    let automatic: Bool
}

enum GuardEventSeverity: String, Codable, Sendable {
    case info
    case warning
    case critical
}

struct GuardEvent: Identifiable, Codable, Sendable {
    let id: UUID
    let date: Date
    let severity: GuardEventSeverity
    let title: String
    let detail: String
}

struct GuardSettings: Equatable, Sendable {
    var managedLimitGB: Double = 20
    var minimumGrowthGB: Double = 0.5
    var criticalHeadroomGB: Double = 2
    var resumeHeadroomGB: Double = 6
    var recoverySeconds: Double = 30
    var allowAgentFallback = true

    func normalized() -> GuardSettings {
        var normalized = self
        normalized.resumeHeadroomGB = max(resumeHeadroomGB, criticalHeadroomGB + 1)
        return normalized
    }
}

enum GuardDecision: Equatable, Sendable {
    case none
    case pause(reason: String)
    case resume(reason: String)
}

struct GuardPolicy: Sendable {
    private(set) var healthySince: Date?

    mutating func evaluate(
        now: Date,
        pressure: MemoryPressureLevel,
        headroomBytes: UInt64,
        managedBytes: UInt64,
        managedDeltaBytes: Int64,
        hasAutomaticallyPausedWorkloads: Bool,
        settings: GuardSettings
    ) -> GuardDecision {
        let gib = 1_073_741_824.0
        let criticalBytes = UInt64(settings.criticalHeadroomGB * gib)
        let resumeBytes = UInt64(settings.resumeHeadroomGB * gib)
        let managedLimitBytes = UInt64(settings.managedLimitGB * gib)
        let minimumGrowthBytes = Int64(settings.minimumGrowthGB * gib)

        let criticallyUnsafe = pressure == .critical || headroomBytes <= criticalBytes
        let growingPastLimit = managedBytes >= managedLimitBytes
            && managedDeltaBytes >= minimumGrowthBytes

        if hasAutomaticallyPausedWorkloads {
            if criticallyUnsafe {
                healthySince = nil
                return .pause(
                    reason: pressure == .critical
                        ? "macOS reported critical memory pressure."
                        : "Memory headroom fell below \(settings.criticalHeadroomGB.formatted()) GB."
                )
            }

            if growingPastLimit {
                healthySince = nil
                return .pause(
                    reason: "Agent workload reached \(settings.managedLimitGB.formatted()) GB and is still growing."
                )
            }

            let managedHasRecovered = managedBytes < UInt64(Double(managedLimitBytes) * 0.8)
            let isHealthy = pressure == .normal
                && headroomBytes >= resumeBytes
                && managedHasRecovered

            guard isHealthy else {
                healthySince = nil
                return .none
            }

            if healthySince == nil {
                healthySince = now
                return .none
            }

            if let healthySince, now.timeIntervalSince(healthySince) >= settings.recoverySeconds {
                self.healthySince = nil
                return .resume(reason: "Memory stayed healthy for \(Int(settings.recoverySeconds)) seconds.")
            }
            return .none
        }

        healthySince = nil

        if pressure == .critical {
            return .pause(reason: "macOS reported critical memory pressure.")
        }

        if headroomBytes <= criticalBytes {
            return .pause(reason: "Memory headroom fell below \(settings.criticalHeadroomGB.formatted()) GB.")
        }

        if growingPastLimit {
            return .pause(
                reason: "Agent workload reached \(settings.managedLimitGB.formatted()) GB and is still growing."
            )
        }

        return .none
    }
}

enum MemoryFormatting {
    static let gib = 1_073_741_824.0

    static func gigabytes(_ bytes: UInt64) -> Double {
        Double(bytes) / gib
    }

    static func compact(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    static func signedCompact(_ bytes: Int64) -> String {
        guard bytes != 0 else { return "—" }
        let magnitude = ByteCountFormatter.string(
            fromByteCount: bytes.magnitude > UInt64(Int64.max) ? Int64.max : Int64(bytes.magnitude),
            countStyle: .memory
        )
        return bytes > 0 ? "+\(magnitude)" : "−\(magnitude)"
    }
}
