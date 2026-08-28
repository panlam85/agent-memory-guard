import Foundation
import XCTest
@testable import AgentMemoryGuard

final class MemoryGuardMonitorTests: XCTestCase {
    @MainActor
    func testEveryGuardRuleCanChangeAndPersistsWithoutRecursiveSettingsUpdates() throws {
        let suiteName = "AgentMemoryGuardTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentMemoryGuardTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let monitor = MemoryGuardMonitor(
            defaults: defaults,
            stateStore: LocalStateStore(directoryURL: directory),
            startMonitoring: false
        )

        monitor.updateSetting(\.managedLimitGB, to: 24)
        monitor.updateSetting(\.criticalHeadroomGB, to: 7)
        XCTAssertEqual(monitor.settings.resumeHeadroomGB, 8)

        monitor.updateSetting(\.resumeHeadroomGB, to: 10)
        monitor.updateSetting(\.recoverySeconds, to: 40)
        monitor.updateSetting(\.allowAgentFallback, to: false)

        XCTAssertEqual(monitor.settings.managedLimitGB, 24)
        XCTAssertEqual(monitor.settings.criticalHeadroomGB, 7)
        XCTAssertEqual(monitor.settings.resumeHeadroomGB, 10)
        XCTAssertEqual(monitor.settings.recoverySeconds, 40)
        XCTAssertFalse(monitor.settings.allowAgentFallback)

        XCTAssertEqual(defaults.double(forKey: "managedLimitGB"), 24)
        XCTAssertEqual(defaults.double(forKey: "criticalHeadroomGB"), 7)
        XCTAssertEqual(defaults.double(forKey: "resumeHeadroomGB"), 10)
        XCTAssertEqual(defaults.double(forKey: "recoverySeconds"), 40)
        XCTAssertFalse(defaults.bool(forKey: "allowAgentFallback"))
    }

    @MainActor
    func testResumeHeadroomCannotBeSavedBelowCriticalHysteresisBoundary() throws {
        let suiteName = "AgentMemoryGuardTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentMemoryGuardTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let monitor = MemoryGuardMonitor(
            defaults: defaults,
            stateStore: LocalStateStore(directoryURL: directory),
            startMonitoring: false
        )

        monitor.updateSetting(\.criticalHeadroomGB, to: 8)
        monitor.updateSetting(\.resumeHeadroomGB, to: 3)

        XCTAssertEqual(monitor.settings.resumeHeadroomGB, 9)
        XCTAssertEqual(defaults.double(forKey: "resumeHeadroomGB"), 9)
    }
}
