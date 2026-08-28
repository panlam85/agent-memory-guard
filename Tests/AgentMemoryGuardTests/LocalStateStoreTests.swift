import Foundation
import XCTest
@testable import AgentMemoryGuard

final class LocalStateStoreTests: XCTestCase {
    func testPersistsRecoverablePausedIdentityAndMinimalEventLog() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentMemoryGuardTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalStateStore(directoryURL: directory)

        let paused = PausedWorkload(
            id: UUID(),
            rootIdentity: ProcessIdentity(pid: 123, startTime: 456),
            title: "TypeScript compiler · PID 123",
            kind: .compiler,
            processIdentities: [ProcessIdentity(pid: 123, startTime: 456)],
            bytesBeforePause: 1_000,
            pausedAt: Date(timeIntervalSince1970: 1_700_000_000),
            reason: "Test pressure.",
            automatic: true
        )
        let event = GuardEvent(
            id: UUID(),
            date: Date(timeIntervalSince1970: 1_700_000_001),
            severity: .critical,
            title: "Paused compiler",
            detail: "Stopped one process with SIGSTOP."
        )

        store.savePausedWorkloads([paused])
        store.saveEvents([event])

        let loadedPaused = try XCTUnwrap(store.loadPausedWorkloads().first)
        XCTAssertEqual(loadedPaused.rootIdentity, paused.rootIdentity)
        XCTAssertEqual(loadedPaused.processIdentities, paused.processIdentities)
        XCTAssertEqual(loadedPaused.reason, paused.reason)
        XCTAssertEqual(store.loadEvents().first?.title, event.title)

        let permissions = try FileManager.default.attributesOfItem(
            atPath: directory.appendingPathComponent("paused-workloads.json").path
        )[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }
}
