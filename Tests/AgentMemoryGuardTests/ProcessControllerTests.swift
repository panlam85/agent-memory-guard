import Foundation
import XCTest
@testable import AgentMemoryGuard

final class ProcessControllerTests: XCTestCase {
    func testStopsAndContinuesOnlyMatchingControlledChild() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()

        let scanner = ProcessScanner()
        let controller = ProcessController(scanner: scanner)
        defer {
            if let record = scanner.scan().records.first(where: { $0.pid == child.processIdentifier }) {
                _ = controller.resume(identities: [record.identity])
            }
            child.terminate()
            child.waitUntilExit()
        }

        let deadline = Date().addingTimeInterval(2)
        var record: ProcessRecord?
        repeat {
            record = scanner.scan().records.first { $0.pid == child.processIdentifier }
            if record == nil { Thread.sleep(forTimeInterval: 0.02) }
        } while record == nil && Date() < deadline

        let liveRecord = try XCTUnwrap(record)
        XCTAssertEqual(controller.pause(identities: [liveRecord.identity]), [liveRecord.identity])
        XCTAssertTrue(
            controller.pause(identities: [liveRecord.identity]).isEmpty,
            "A process already stopped by any source must not be claimed a second time"
        )
        XCTAssertEqual(controller.resume(identities: [liveRecord.identity]), [liveRecord.identity])

        let staleIdentity = ProcessIdentity(
            pid: liveRecord.pid,
            startTime: liveRecord.startTime &+ 1
        )
        XCTAssertTrue(controller.pause(identities: [staleIdentity]).isEmpty)
    }
}
