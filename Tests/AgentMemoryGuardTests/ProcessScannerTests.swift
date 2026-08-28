import Darwin
import XCTest
@testable import AgentMemoryGuard

final class ProcessScannerTests: XCTestCase {
    func testLiveScanReturnsConsistentLocalSnapshot() {
        let snapshot = ProcessScanner().scan()

        XCTAssertGreaterThan(snapshot.systemMemory.physicalBytes, 0)
        XCTAssertLessThanOrEqual(snapshot.systemMemory.usedBytes, snapshot.systemMemory.physicalBytes)
        XCTAssertEqual(
            snapshot.systemMemory.usedBytes + snapshot.systemMemory.headroomBytes,
            snapshot.systemMemory.physicalBytes
        )
        XCTAssertTrue(snapshot.records.allSatisfy { $0.userID == UInt32(geteuid()) })
        XCTAssertEqual(Set(snapshot.records.map(\.identity)).count, snapshot.records.count)
        XCTAssertEqual(snapshot.groups.map(\.category), AppCategory.allCases)
    }
}
