import Foundation

enum ProcessClassifier {
    static func directCategory(for record: ProcessRecord) -> AppCategory? {
        let haystack = "\(record.executablePath) \(record.commandLine)".lowercased()

        if haystack.contains("/chatgpt.app/") {
            return .chatGPT
        }
        if haystack.contains("/claude.app/") {
            return .claude
        }
        if haystack.contains("/google chrome.app/") {
            return .chrome
        }
        if haystack.contains("/terminal.app/") {
            return .terminal
        }
        return nil
    }

    static func categoriesByPID(
        records: [ProcessRecord],
        ancestorLookup: ((Int32) -> ProcessRecord?)? = nil
    ) -> [Int32: AppCategory] {
        var recordsByPID = Dictionary(uniqueKeysWithValues: records.map { ($0.pid, $0) })

        if let ancestorLookup {
            var pending = records.map(\.parentPID)
            var attempted = Set<Int32>()
            while let pid = pending.popLast() {
                guard pid > 1, attempted.insert(pid).inserted else { continue }
                if let known = recordsByPID[pid] {
                    pending.append(known.parentPID)
                    continue
                }
                guard let ancestor = ancestorLookup(pid) else { continue }
                recordsByPID[pid] = ancestor
                pending.append(ancestor.parentPID)
            }
        }

        var result: [Int32: AppCategory] = [:]

        for record in records {
            if let direct = directCategory(for: record) {
                result[record.pid] = direct
                continue
            }

            var visited = Set<Int32>()
            var cursor = record.parentPID
            while cursor > 1, visited.insert(cursor).inserted {
                if let known = result[cursor] {
                    result[record.pid] = known
                    break
                }
                guard let parent = recordsByPID[cursor] else {
                    break
                }
                if let direct = directCategory(for: parent) {
                    result[record.pid] = direct
                    break
                }
                cursor = parent.parentPID
            }
        }

        return result
    }

    static func isTypeScriptCompiler(_ record: ProcessRecord) -> Bool {
        let executableBasename = URL(fileURLWithPath: record.executablePath).lastPathComponent.lowercased()
        if executableBasename == "tsc" || record.name.lowercased() == "tsc" {
            return true
        }

        if record.arguments.contains(where: { rawToken in
            let token = rawToken.lowercased()
            return token.hasSuffix("/typescript/bin/tsc")
                || token.hasSuffix("/typescript/bin/tsc.js")
                || token.hasSuffix("/typescript/lib/tsc.js")
        }) {
            return true
        }

        let runner = record.arguments.first.map {
            URL(fileURLWithPath: $0.lowercased()).lastPathComponent
        }
        let packageRunners: Set<String> = ["npx", "npm", "pnpm", "yarn", "bunx"]
        guard let runner, packageRunners.contains(runner) else { return false }
        return record.arguments.dropFirst().prefix(3).contains { $0.lowercased() == "tsc" }
    }

    static func agentKind(for record: ProcessRecord) -> WorkloadKind? {
        let basename = URL(fileURLWithPath: record.executablePath).lastPathComponent.lowercased()
        let processName = record.name.lowercased()
        let firstOperation = record.arguments.dropFirst().first?.lowercased()

        if basename == "codex" || processName == "codex" {
            if record.executablePath.lowercased().contains("/codex.app/") {
                return nil
            }
            let nonInteractiveOperations: Set<String> = [
                "app-server", "sandbox", "mcp-server", "completion",
            ]
            if let firstOperation, nonInteractiveOperations.contains(firstOperation) {
                return nil
            }
            if record.executablePath.lowercased().contains("codex computer use.app") {
                return nil
            }
            return .codex
        }

        if basename == "claude" || processName == "claude" {
            if record.executablePath.lowercased().contains("/claude.app/") {
                return nil
            }
            return .claude
        }

        return nil
    }
}
