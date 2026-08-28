import XCTest
@testable import AgentMemoryGuard

final class GuardPolicyTests: XCTestCase {
    private let gib = UInt64(1_073_741_824)
    private let settings = GuardSettings(
        managedLimitGB: 20,
        minimumGrowthGB: 0.5,
        criticalHeadroomGB: 2,
        resumeHeadroomGB: 6,
        recoverySeconds: 30,
        allowAgentFallback: true
    )

    func testPausesOnCriticalPressureRegardlessOfWorkloadSize() {
        var policy = GuardPolicy()

        let decision = policy.evaluate(
            now: Date(),
            pressure: .critical,
            headroomBytes: 12 * gib,
            managedBytes: 2 * gib,
            managedDeltaBytes: 0,
            hasAutomaticallyPausedWorkloads: false,
            settings: settings
        )

        guard case .pause = decision else {
            return XCTFail("Expected a pause decision")
        }
    }

    func testGrowingWorkloadMustCrossBothSizeAndDeltaThresholds() {
        var policy = GuardPolicy()
        let now = Date()

        XCTAssertEqual(
            policy.evaluate(
                now: now,
                pressure: .normal,
                headroomBytes: 8 * gib,
                managedBytes: 21 * gib,
                managedDeltaBytes: 100_000_000,
                hasAutomaticallyPausedWorkloads: false,
                settings: settings
            ),
            .none
        )

        let decision = policy.evaluate(
            now: now,
            pressure: .normal,
            headroomBytes: 8 * gib,
            managedBytes: 21 * gib,
            managedDeltaBytes: Int64(gib),
            hasAutomaticallyPausedWorkloads: false,
            settings: settings
        )
        guard case .pause = decision else {
            return XCTFail("Expected the large growing workload to pause")
        }
    }

    func testResumeRequiresSustainedHealthyHysteresis() {
        var policy = GuardPolicy()
        let start = Date()

        XCTAssertEqual(
            policy.evaluate(
                now: start,
                pressure: .normal,
                headroomBytes: 8 * gib,
                managedBytes: 10 * gib,
                managedDeltaBytes: 0,
                hasAutomaticallyPausedWorkloads: true,
                settings: settings
            ),
            .none
        )
        XCTAssertEqual(
            policy.evaluate(
                now: start.addingTimeInterval(29),
                pressure: .normal,
                headroomBytes: 8 * gib,
                managedBytes: 10 * gib,
                managedDeltaBytes: 0,
                hasAutomaticallyPausedWorkloads: true,
                settings: settings
            ),
            .none
        )

        let decision = policy.evaluate(
            now: start.addingTimeInterval(30),
            pressure: .normal,
            headroomBytes: 8 * gib,
            managedBytes: 10 * gib,
            managedDeltaBytes: 0,
            hasAutomaticallyPausedWorkloads: true,
            settings: settings
        )
        guard case .resume = decision else {
            return XCTFail("Expected resume after a full healthy cooldown")
        }
    }

    func testPersistentCriticalPressureCanRequestAnotherPause() {
        var policy = GuardPolicy()
        let decision = policy.evaluate(
            now: Date(),
            pressure: .critical,
            headroomBytes: gib,
            managedBytes: 10 * gib,
            managedDeltaBytes: 0,
            hasAutomaticallyPausedWorkloads: true,
            settings: settings
        )

        guard case .pause = decision else {
            return XCTFail("Expected another pause while pressure remains critical")
        }
    }
}
