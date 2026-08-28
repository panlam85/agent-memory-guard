import Darwin
import Foundation

struct ProcessScanner: Sendable {
    private let currentUserID = UInt32(geteuid())

    func scan(capturedAt: Date = Date()) -> InventorySnapshot {
        let records = processRecords()
        let recordsByPID = Dictionary(uniqueKeysWithValues: records.map { ($0.pid, $0) })
        let childrenByParent = Dictionary(grouping: records, by: \.parentPID)
        let categoryByPID = ProcessClassifier.categoriesByPID(records: records) { pid in
            ancestryRecord(pid: pid)
        }

        let groupTotals = Dictionary(grouping: records.compactMap { record -> (AppCategory, ProcessRecord)? in
            guard let category = categoryByPID[record.pid] else { return nil }
            return (category, record)
        }, by: \.0)

        let groups = AppCategory.allCases.map { category in
            let groupedRecords = groupTotals[category, default: []].map(\.1)
            return AppMemoryGroup(
                category: category,
                bytes: groupedRecords.reduce(0) { $0 &+ $1.footprintBytes },
                processCount: groupedRecords.count,
                deltaBytes: 0
            )
        }

        let compilerRoots = records.filter(ProcessClassifier.isTypeScriptCompiler).filter { candidate in
            !hasAncestor(candidate, recordsByPID: recordsByPID, matching: ProcessClassifier.isTypeScriptCompiler)
        }
        let compilerWorkloads = compilerRoots.map { root in
            makeWorkload(
                root: root,
                kind: .compiler,
                recordsByPID: recordsByPID,
                childrenByParent: childrenByParent,
                categoryByPID: categoryByPID
            )
        }

        let agentRoots = records.compactMap { record -> (ProcessRecord, WorkloadKind)? in
            guard let kind = ProcessClassifier.agentKind(for: record) else { return nil }
            return (record, kind)
        }.filter { candidate in
            !hasAncestor(candidate.0, recordsByPID: recordsByPID) {
                ProcessClassifier.agentKind(for: $0) != nil
            }
        }
        let agentWorkloads = agentRoots.map { root, kind in
            makeWorkload(
                root: root,
                kind: kind,
                recordsByPID: recordsByPID,
                childrenByParent: childrenByParent,
                categoryByPID: categoryByPID
            )
        }

        return InventorySnapshot(
            capturedAt: capturedAt,
            systemMemory: systemMemorySnapshot(),
            records: records,
            categoryByPID: categoryByPID,
            groups: groups,
            compilerWorkloads: compilerWorkloads.sorted { $0.bytes > $1.bytes },
            agentWorkloads: agentWorkloads.sorted { $0.bytes > $1.bytes }
        )
    }

    func identityMatches(_ identity: ProcessIdentity) -> Bool {
        guard let bsdInfo = bsdInfo(pid: identity.pid) else { return false }
        return bsdInfo.pbi_start_tvsec == identity.startTime
            && bsdInfo.pbi_uid == currentUserID
    }

    func isStopped(_ identity: ProcessIdentity) -> Bool {
        guard let bsdInfo = bsdInfo(pid: identity.pid),
              bsdInfo.pbi_start_tvsec == identity.startTime,
              bsdInfo.pbi_uid == currentUserID else {
            return false
        }
        return Int32(bsdInfo.pbi_status) == SSTOP
    }

    private func processRecords() -> [ProcessRecord] {
        var pids = [pid_t](repeating: 0, count: 8_192)
        let byteCount = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(
                UInt32(PROC_ALL_PIDS),
                0,
                buffer.baseAddress,
                Int32(buffer.count)
            )
        }
        guard byteCount > 0 else { return [] }

        let count = min(Int(byteCount) / MemoryLayout<pid_t>.stride, pids.count)
        return pids.prefix(count).compactMap { processRecord(pid: $0) }
    }

    private func processRecord(pid: pid_t, requireCurrentUser: Bool = true) -> ProcessRecord? {
        guard pid > 1, pid != getpid(), let info = bsdInfo(pid: pid) else { return nil }
        if requireCurrentUser {
            guard info.pbi_uid == currentUserID else { return nil }
        }

        let name = processName(info: info, pid: pid)
        let needsPath = needsExecutablePath(name: name)
        let executablePath = needsPath ? processPath(pid: pid) : ""
        let arguments = needsArguments(name: name, executablePath: executablePath)
            ? processArguments(pid: pid)
            : []

        return ProcessRecord(
            pid: pid,
            parentPID: Int32(info.pbi_ppid),
            processGroupID: Int32(info.pbi_pgid),
            userID: UInt32(info.pbi_uid),
            status: info.pbi_status,
            startTime: info.pbi_start_tvsec,
            name: name,
            executablePath: executablePath,
            arguments: arguments,
            footprintBytes: physicalFootprint(pid: pid)
        )
    }

    private func needsExecutablePath(name: String) -> Bool {
        let candidate = name.lowercased()
        return [
            "terminal", "chatgpt", "claude", "chrome", "codex",
            "node", "npm", "npx", "pnpm", "yarn", "bun", "tsc",
        ].contains { candidate.contains($0) }
    }

    private func needsArguments(name: String, executablePath: String) -> Bool {
        let processName = name.lowercased()
        let basename = URL(fileURLWithPath: executablePath).lastPathComponent.lowercased()
        let candidates: Set<String> = [
            "node", "npm", "npx", "pnpm", "yarn", "bun", "bunx",
            "tsc", "codex", "claude",
        ]
        return candidates.contains(processName) || candidates.contains(basename)
    }

    private func bsdInfo(pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let copied = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(
                pid,
                PROC_PIDTBSDINFO,
                0,
                pointer,
                Int32(MemoryLayout<proc_bsdinfo>.size)
            )
        }
        return copied == MemoryLayout<proc_bsdinfo>.size ? info : nil
    }

    private func ancestryRecord(pid: pid_t) -> ProcessRecord? {
        if let record = processRecord(pid: pid, requireCurrentUser: false) {
            return record
        }

        guard let parentPID = processTableParentPID(pid: pid) else { return nil }
        return ProcessRecord(
            pid: pid,
            parentPID: parentPID,
            processGroupID: pid,
            userID: 0,
            status: 0,
            startTime: 0,
            name: "Process \(pid)",
            executablePath: "",
            arguments: [],
            footprintBytes: 0
        )
    }

    private func processTableParentPID(pid: pid_t) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            sysctl(&mib, UInt32(mib.count), pointer, &size, nil, 0)
        }
        guard result == 0, size == MemoryLayout<kinfo_proc>.size else { return nil }
        return Int32(info.kp_eproc.e_ppid)
    }

    private func processName(info: proc_bsdinfo, pid: pid_t) -> String {
        var mutableInfo = info
        let registeredName = withUnsafeBytes(of: &mutableInfo.pbi_name) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        if !registeredName.isEmpty { return registeredName }

        let commandName = withUnsafeBytes(of: &mutableInfo.pbi_comm) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        return commandName.isEmpty ? "Process \(pid)" : commandName
    }

    private func processPath(pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let copied = buffer.withUnsafeMutableBufferPointer { pointer in
            proc_pidpath(pid, pointer.baseAddress, UInt32(pointer.count))
        }
        guard copied > 0 else { return "" }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func processArguments(pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        var bytes = [UInt8](repeating: 0, count: size)
        let copied = bytes.withUnsafeMutableBytes { buffer in
            sysctl(&mib, 3, buffer.baseAddress, &size, nil, 0)
        }
        guard copied == 0 else { return [] }

        let argumentCount = bytes.withUnsafeBytes { buffer in
            buffer.loadUnaligned(as: Int32.self)
        }
        guard argumentCount > 0 else { return [] }

        var cursor = MemoryLayout<Int32>.size
        while cursor < size, bytes[cursor] != 0 { cursor += 1 }
        while cursor < size, bytes[cursor] == 0 { cursor += 1 }

        var arguments: [String] = []
        for _ in 0..<argumentCount where cursor < size {
            let start = cursor
            while cursor < size, bytes[cursor] != 0 { cursor += 1 }
            if cursor > start {
                arguments.append(String(decoding: bytes[start..<cursor], as: UTF8.self))
            }
            while cursor < size, bytes[cursor] == 0 { cursor += 1 }
        }
        return arguments
    }

    private func physicalFootprint(pid: pid_t) -> UInt64 {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(
                to: Optional<UnsafeMutableRawPointer>.self,
                capacity: 1
            ) { reboundPointer in
                proc_pid_rusage(pid, RUSAGE_INFO_V2, reboundPointer)
            }
        }
        guard result == 0 else { return 0 }
        return usage.ri_phys_footprint
    }

    private func systemMemorySnapshot() -> SystemMemorySnapshot {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { integerPointer in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, integerPointer, &count)
            }
        }

        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS else {
            return SystemMemorySnapshot(
                physicalBytes: total,
                usedBytes: total,
                headroomBytes: 0,
                compressedBytes: 0
            )
        }

        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else {
            return SystemMemorySnapshot(
                physicalBytes: total,
                usedBytes: total,
                headroomBytes: 0,
                compressedBytes: 0
            )
        }
        let pageBytes = UInt64(pageSize)
        let usedPages = UInt64(statistics.active_count)
            + UInt64(statistics.wire_count)
            + UInt64(statistics.compressor_page_count)
        let used = min(total, usedPages &* pageBytes)
        let compressed = UInt64(statistics.compressor_page_count) &* pageBytes

        return SystemMemorySnapshot(
            physicalBytes: total,
            usedBytes: used,
            headroomBytes: total - used,
            compressedBytes: compressed
        )
    }

    private func hasAncestor(
        _ record: ProcessRecord,
        recordsByPID: [Int32: ProcessRecord],
        matching predicate: (ProcessRecord) -> Bool
    ) -> Bool {
        var cursor = record.parentPID
        var visited = Set<Int32>()
        while cursor > 1, visited.insert(cursor).inserted, let parent = recordsByPID[cursor] {
            if predicate(parent) { return true }
            cursor = parent.parentPID
        }
        return false
    }

    private func makeWorkload(
        root: ProcessRecord,
        kind: WorkloadKind,
        recordsByPID: [Int32: ProcessRecord],
        childrenByParent: [Int32: [ProcessRecord]],
        categoryByPID: [Int32: AppCategory]
    ) -> AgentWorkload {
        let records = processTree(root: root, childrenByParent: childrenByParent)
        return AgentWorkload(
            root: root,
            kind: kind,
            hostCategory: categoryByPID[root.pid],
            processIdentities: records.map(\.identity),
            bytes: records.reduce(0) { $0 &+ $1.footprintBytes },
            compilerCount: records.filter(ProcessClassifier.isTypeScriptCompiler).count
        )
    }

    private func processTree(
        root: ProcessRecord,
        childrenByParent: [Int32: [ProcessRecord]]
    ) -> [ProcessRecord] {
        var result: [ProcessRecord] = []
        var pending = [root]
        var visited = Set<Int32>()

        while let current = pending.popLast(), visited.insert(current.pid).inserted {
            result.append(current)
            pending.append(contentsOf: childrenByParent[current.pid, default: []])
        }
        return result
    }
}
