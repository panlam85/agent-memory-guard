import XCTest
@testable import AgentMemoryGuard

final class ProcessClassifierTests: XCTestCase {
    func testAssignsTerminalCategoryToDescendantAgentAndCompiler() {
        let terminal = record(
            pid: 100,
            parentPID: 1,
            name: "Terminal",
            path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
        )
        let shell = record(pid: 101, parentPID: 100, name: "zsh", path: "/bin/zsh")
        let codex = record(
            pid: 102,
            parentPID: 101,
            name: "codex",
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "resume"]
        )
        let tsc = record(
            pid: 103,
            parentPID: 102,
            name: "node",
            path: "/usr/local/bin/node",
            arguments: ["node", "/repo/node_modules/typescript/lib/tsc.js", "--noEmit"]
        )

        let categories = ProcessClassifier.categoriesByPID(records: [terminal, shell, codex, tsc])

        XCTAssertEqual(categories[100], .terminal)
        XCTAssertEqual(categories[102], .terminal)
        XCTAssertEqual(categories[103], .terminal)
    }

    func testFindsTerminalAcrossRootOwnedLoginShimOmittedFromUserProcessList() {
        let terminal = record(
            pid: 100,
            parentPID: 1,
            name: "Terminal",
            path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
        )
        let login = record(
            pid: 101,
            parentPID: 100,
            userID: 0,
            name: "login",
            path: "/usr/bin/login"
        )
        let shell = record(pid: 102, parentPID: 101, name: "zsh", path: "/bin/zsh")
        let codex = record(
            pid: 103,
            parentPID: 102,
            name: "codex",
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "resume"]
        )
        let sibling = record(pid: 104, parentPID: 102, name: "node", path: "/usr/local/bin/node")

        let categories = ProcessClassifier.categoriesByPID(
            records: [terminal, shell, codex, sibling],
            ancestorLookup: { $0 == login.pid ? login : nil }
        )

        XCTAssertEqual(categories[103], .terminal)
    }

    func testRecognizesOnlyRealTypeScriptCompilerTokens() {
        let compiler = record(
            name: "node",
            path: "/usr/local/bin/node",
            arguments: ["node", "/repo/node_modules/typescript/bin/tsc", "--noEmit"]
        )
        let textSearch = record(
            name: "rg",
            path: "/usr/bin/rg",
            arguments: ["rg", "tsc", "Sources"]
        )

        XCTAssertTrue(ProcessClassifier.isTypeScriptCompiler(compiler))
        XCTAssertFalse(ProcessClassifier.isTypeScriptCompiler(textSearch))
    }

    func testCodexAppServerIsNotAnAgentRoot() {
        let cli = record(
            name: "codex",
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "resume"]
        )
        let appServer = record(
            name: "codex",
            path: "/Applications/ChatGPT.app/Contents/Resources/codex",
            arguments: ["codex", "app-server", "--listen", "stdio://"]
        )

        XCTAssertEqual(ProcessClassifier.agentKind(for: cli), .codex)
        XCTAssertNil(ProcessClassifier.agentKind(for: appServer))
    }

    private func record(
        pid: Int32 = 42,
        parentPID: Int32 = 1,
        userID: UInt32 = 501,
        name: String,
        path: String,
        arguments: [String] = []
    ) -> ProcessRecord {
        ProcessRecord(
            pid: pid,
            parentPID: parentPID,
            processGroupID: pid,
            userID: userID,
            status: 2,
            startTime: 1_000,
            name: name,
            executablePath: path,
            arguments: arguments,
            footprintBytes: 100
        )
    }
}
