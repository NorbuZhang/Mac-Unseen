// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class FlightAxesTests: XCTestCase {
    // Model the package mounted at different angles, including reversed axes.
    // Supply legacy angles to verify the controls still use raw gravity.
    private func sample(_ timestamp: Double, right: Double, bank: Double, pitch: Double = 0) -> MotionReading {
        let lateral = sin(bank * .pi / 180)
        let longitudinal = sin(pitch * .pi / 180)
        let x = lateral * cos(right) + longitudinal * sin(right)
        let y = lateral * sin(right) - longitudinal * cos(right)
        let z = -sqrt(1 - x*x - y*y)
        return MotionReading(accelerometer: VectorReading(x: x, y: y, z: z, timestamp: timestamp),
                             orientation: OrientationReading(roll: atan2(y, z) * 180 / .pi,
                                                             pitch: atan2(-x, hypot(y,z)) * 180 / .pi))
    }

    private func levelled(right: Double = 0, bank: Double = 0, now: Date = Date()) -> FlightAlignment {
        var alignment = FlightAlignment()
        for time in [0.0, 0.1, 0.2] {
            alignment.receive(sample(time, right: right, bank: bank), now: now)
        }
        XCTAssertEqual(alignment.step, .lift)
        return alignment
    }

    func testSnapshotAndDefaultFlightAxesAgreeDuringTilt() throws {
        let axes = try XCTUnwrap(FlightAxes(0))
        for (roll, pitch) in [(0.0, 0.0), (8, 0), (-8, 0), (0, 6), (0, -6), (-9, 7)] {
            let r = roll * .pi / 180, p = pitch * .pi / 180
            let accel = ["x": sin(r) * cos(p), "y": -sin(p), "z": -cos(r) * cos(p), "timestamp": 2]
            let gyro = ["x": -2.0, "y": 3, "z": 4, "timestamp": 2.01]
            let angles = ["roll": roll, "pitch": pitch, "yaw": 23]
            let payload = ["motion": ["accelerometer": accel, "gyroscope": gyro, "orientation": angles]]
            let data = try JSONSerialization.data(withJSONObject: payload)
            let live = try XCTUnwrap(AdvancedSnapshotParser.parse(data)?.motion)
            XCTAssertEqual(live.gyroscope, VectorReading(x: -2, y: 3, z: 4, timestamp: 2.01))
            let dial = try XCTUnwrap(live.orientation)
            let flight = try XCTUnwrap(axes.mapped(live)?.orientation)
            XCTAssertEqual(flight.roll, dial.roll, accuracy: 1e-8)
            XCTAssertEqual(flight.pitch, dial.pitch, accuracy: 1e-8)
            XCTAssertEqual(flight.yaw, dial.yaw)
        }
    }

    func testBothDirectionsAndPitchIsolationAcrossMounts() throws {
        for angle in [0.0, Double.pi/2, -.pi/2, .pi, .pi/4] {
            var alignment = levelled(right: angle)
            for t in [0.30, 0.41, 0.52] {
                alignment.receive(sample(t, right: angle, bank: -5.5))
            }
            XCTAssertEqual(alignment.step, .review)
            var time = 0.63
            alignment.receive(sample(time, right: angle, bank: 0))
            let saved = try XCTUnwrap(alignment.confirm())
            let axes = try XCTUnwrap(FlightAxes(saved.radians))
            var steering = Steering()
            steering.receive(axes.mapped(alignment.levelSample))
            XCTAssertTrue(steering.beginFlight())
            for degrees in [-6.0, 6, -6, 6] {
                for _ in 0..<2 {
                    time += 0.11
                    steering.receive(axes.mapped(sample(time, right: angle, bank: degrees)))
                    XCTAssertGreaterThan(steering.input().0 * degrees, 0)
                }
                XCTAssertEqual(steering.input().0, Steering.tilt(degrees), accuracy: 0.001)
                XCTAssertEqual(steering.input().1, 0)
            }
            for sign in [-1.0, 1.0] {
                var flight = Approach()
                let area = FlightSpace(size:CGSize(width:997,height:787),origin:.zero,height:618)
                for _ in 0..<10 {
                    time += 0.1
                    steering.receive(axes.mapped(sample(time, right: angle, bank: 0, pitch: sign * 6)))
                    let command = steering.input()
                    XCTAssertEqual(command.0, 0)
                    XCTAssertGreaterThan(command.1 * sign, 0)
                    flight.advance(dt: 0.1, roll: command.0, pitch: command.1, space:area, tilt: true)
                }
                XCTAssertGreaterThan((area.start.y - (flight.point?.y ?? area.start.y))*sign, 60)
                XCTAssertEqual(flight.point?.x, area.start.x)
            }
        }
    }

    func testPuttingDownSlightlyTiltedMacAndSmallMovementsNeverEnableConfirmation() {
        // The old 2° trigger was smaller than the accepted 3° rest angle.
        for initial in [-2.6, 2.6, 0] {
            var alignment = levelled(bank: initial)
            for i in 3...12 {
                alignment.receive(sample(Double(i) / 10, right: 0, bank: 0))
            }
            XCTAssertEqual(alignment.step, .lift)
            XCTAssertFalse(alignment.canConfirm)
            XCTAssertNil(alignment.confirm())
        }
        var alignment = levelled()
        for (index, bank) in [-1.0, -2.2, -2.4, -3, -3.9, -3.9, -3.9, -3.9, -3.9].enumerated() {
            alignment.receive(sample(0.3 + 0.11 * Double(index), right: 0, bank: bank))
            XCTAssertEqual(alignment.step, .lift)
            XCTAssertFalse(alignment.canConfirm)
            XCTAssertNil(alignment.confirm())
        }
    }

    func testRejectsDuplicateFramesAndConflictingDirections() {
        var alignment = FlightAlignment()
        for _ in 0..<20 { alignment.receive(sample(0, right: 0, bank: 0)) }
        XCTAssertEqual(alignment.step, .level)
        alignment.receive(sample(0.1, right: 0, bank: 0))
        alignment.receive(sample(0.2, right: 0, bank: 0))
        XCTAssertEqual(alignment.step, .lift)
        for _ in 0..<20 { alignment.receive(sample(0.3, right: 0, bank: -5)) }
        alignment.receive(sample(0.53, right: 0, bank: -5))
        XCTAssertFalse(alignment.canConfirm, "Only two distinct samples, even though 0.2 seconds have elapsed")
        alignment.receive(sample(0.64, right: 0, bank: 5))
        alignment.receive(sample(0.75, right: 0, bank: 0, pitch: 7))
        alignment.receive(sample(0.86, right: 0, bank: 0))
        XCTAssertEqual(alignment.step, .lift)
        XCTAssertFalse(alignment.canConfirm)
        XCTAssertNil(alignment.confirm())
        XCTAssertNil(FlightAxes(.nan))
        XCTAssertNil(FlightAxes(10))
    }

    func testBriefKnocksAndFastSamplingCannotSkipTheHold() {
        var alignment = levelled()
        for (i, bank) in [-7.0, -8, 0, -5, -6, 0].enumerated() {
            alignment.receive(sample(0.3 + 0.11 * Double(i), right: 0, bank: bank))
            XCTAssertEqual(alignment.step, .lift)
            XCTAssertFalse(alignment.canConfirm)
        }
        for i in 0..<20 {
            alignment.receive(sample(1 + 0.01 * Double(i), right: 0, bank: -5))
            XCTAssertEqual(alignment.step, .lift)
            XCTAssertNil(alignment.confirm())
        }
        alignment.receive(sample(1.21, right: 0, bank: -5))
        XCTAssertEqual(alignment.step, .review)
        XCTAssertTrue(alignment.canConfirm)
    }

    func testCrossingTargetAllowsSmallWobblesAndWaitsForConfirmationAfterLowering() throws {
        var alignment = levelled()
        alignment.receive(sample(0.30, right: 0, bank: -4))
        alignment.receive(sample(0.41, right: 0, bank: -3.6))
        alignment.receive(sample(0.52, right: 0, bank: -3.8))
        XCTAssertEqual(alignment.step, .review)
        // Subsequent changes in direction must not replace the captured lift.
        for (i, bank) in [-2.0, -0.5, 0, 0, 5, 5, 5, 0].enumerated() {
            alignment.receive(sample(0.63 + 0.11 * Double(i), right: 0, bank: bank))
            XCTAssertEqual(alignment.step, .review)
            XCTAssertTrue(alignment.canConfirm)
        }
        XCTAssertEqual(try XCTUnwrap(alignment.confirm()).radians, 0, accuracy: 0.001)
    }

    func testNoisyLiftUsesOnlyGravityAndPreservesInitialZero() throws {
        var alignment = FlightAlignment()
        func feed(_ time: Double, _ bank: Double, _ pitch: Double) {
            var motion = sample(time, right: 0, bank: bank, pitch: pitch)
            motion.orientation = nil
            motion.gyroscope = VectorReading(magnitude: 38)
            alignment.receive(motion)
        }
        feed(0.0, 1.1, 0)
        feed(0.1, 0.9, 0.1)
        feed(0.2, 1.0, 0)
        XCTAssertEqual(alignment.step, .lift)
        feed(0.3, -0.3, 0.1)
        XCTAssertEqual(alignment.angle, 1.3, accuracy: 0.2)
        feed(0.4, -1.7, -0.25)
        feed(0.5, -4.5, 0.4)
        feed(0.61, -4.8, -0.3)
        feed(0.72, -4.6, 0.1)
        let axes = try XCTUnwrap(alignment.confirm())
        var steering = Steering()
        steering.receive(axes.mapped(alignment.levelSample))
        XCTAssertTrue(steering.centreNow())
        XCTAssertEqual(try XCTUnwrap(steering.zero?.roll), 1, accuracy: 0.15)
        steering.receive(axes.mapped(sample(0.83, right: 0, bank: -4.5)))
        XCTAssertLessThan(steering.input().0, 0)
        steering.receive(axes.mapped(sample(0.94, right: 0, bank: 1)))
        XCTAssertEqual(steering.input().0, 0)
    }

    func testMissingOrInvalidSamplesOnlyDiscardPendingLift() throws {
        var alignment = levelled()
        let level = try XCTUnwrap(alignment.levelSample)
        alignment.receive(sample(0.3, right: 0, bank: -5))
        alignment.receive(nil)
        XCTAssertFalse(alignment.canConfirm)
        alignment.receive(sample(0.4, right: 0, bank: -4))
        var invalid = sample(0.5, right: 0, bank: -4)
        invalid.accelerometer?.x = .nan
        alignment.receive(invalid)
        XCTAssertFalse(alignment.canConfirm)
        XCTAssertNil(alignment.confirm())
        XCTAssertEqual(alignment.step, .lift)
        XCTAssertEqual(alignment.levelSample, level)
        alignment.receive(sample(0.6, right: 0, bank: -5))
        alignment.receive(sample(0.71, right: 0, bank: -5))
        XCTAssertFalse(alignment.canConfirm)
        alignment.receive(sample(0.82, right: 0, bank: -5))
        XCTAssertEqual(alignment.step, .review)
        XCTAssertNotNil(alignment.confirm())
    }

    func testSteepOrUnsteadyReadingsRecoverWithVisibleProgress() {
        var alignment = FlightAlignment()
        alignment.receive(sample(0, right: 0, bank: 31))
        XCTAssertEqual(alignment.state, .tooSteep)
        XCTAssertFalse(alignment.canConfirm)
        alignment.receive(sample(0.1, right: 0, bank: 4))
        alignment.receive(sample(0.2, right: 0, bank: 0))
        XCTAssertEqual(alignment.state, .moving)
        alignment.receive(sample(0.3, right: 0, bank: 0))
        alignment.receive(sample(0.4, right: 0, bank: 0))
        XCTAssertEqual(alignment.step, .lift)
        alignment.receive(sample(0.5, right: 0, bank: -32))
        XCTAssertEqual(alignment.state, .tooSteep)
        XCTAssertFalse(alignment.canConfirm)
        alignment.receive(sample(0.6, right: 0, bank: -2))
        XCTAssertEqual(alignment.state, .ready)
        XCTAssertEqual(alignment.progress, 0.5, accuracy: 0.001)
        alignment.receive(sample(0.7, right: 0, bank: -4))
        XCTAssertFalse(alignment.canConfirm)
        alignment.receive(sample(0.81, right: 0, bank: -4))
        alignment.receive(sample(0.92, right: 0, bank: -4))
        XCTAssertEqual(alignment.progress, 1, accuracy: 0.001)
        XCTAssertEqual(alignment.step, .review)
    }

    func testFrozenTimestampExpiresAndResumesWithoutRepeatingLevel() throws {
        let start = Date()
        var alignment = levelled(now: start)
        let frame = sample(0.3, right: 0, bank: -4)
        alignment.receive(frame, now: start)
        alignment.receive(frame, now: start.addingTimeInterval(0.7))
        let stale = start.addingTimeInterval(1)
        alignment.expire(now: stale)
        XCTAssertEqual(alignment.state, .offline)
        XCTAssertEqual(alignment.step, .lift)
        XCTAssertFalse(alignment.canConfirm)
        XCTAssertNil(alignment.confirm(now: stale))
        alignment.receive(sample(0.4, right: 0, bank: -5), now: stale)
        XCTAssertNotEqual(alignment.state, .offline)
        alignment.receive(sample(0.51, right: 0, bank: -5), now: stale)
        XCTAssertFalse(alignment.canConfirm)
        alignment.receive(sample(0.62, right: 0, bank: -5), now: stale)
        let axes = try XCTUnwrap(alignment.confirm(now: stale))
        XCTAssertEqual(axes.radians, 0, accuracy: 0.001)
    }

    func testManualLevelAndReviewRequireLiveReadings() throws {
        var alignment = FlightAlignment()
        let start = Date()
        alignment.receive(sample(0, right: 0, bank: 6), now: start)
        XCTAssertTrue(alignment.canConfirm)
        XCTAssertNil(alignment.confirm(now: start))
        XCTAssertEqual(alignment.step, .lift)
        alignment.receive(sample(0.1, right: 0, bank: 3), now: start)
        XCTAssertFalse(alignment.canConfirm)
        XCTAssertNil(alignment.confirm(now: start))
        for t in [0.2, 0.31, 0.42] {
            alignment.receive(sample(t, right: 0, bank: 1), now: start)
        }
        XCTAssertEqual(alignment.step, .review)
        XCTAssertTrue(alignment.canConfirm)
        let stale = start.addingTimeInterval(1)
        XCTAssertNil(alignment.confirm(now: stale))
        XCTAssertFalse(alignment.canConfirm)
        XCTAssertEqual(alignment.step, .review)
        alignment.receive(sample(1.5, right: 0, bank: 6), now: stale)
        XCTAssertEqual(alignment.step, .review)
        let axes = try XCTUnwrap(alignment.confirm(now: stale))
        XCTAssertEqual(axes.radians, 0, accuracy: 0.001)
    }

    func testAlreadyRaisedAtEntryDoesNotCalibrateOnTheWayDown() throws {
        var a = FlightAlignment()
        for frame in 0..<8 {
            a.receive(sample(Double(frame)/10, right: 0, bank: -5))
        }
        XCTAssertEqual(a.step, .level)
        XCTAssertEqual(a.state, .tooSteep)
        for frame in 8..<14 {
            a.receive(sample(Double(frame)/10, right: 0, bank: 0))
        }
        XCTAssertEqual(a.step, .lift)
        for t in [1.4, 1.51, 1.62] {
            a.receive(sample(t, right: 0, bank: -5))
        }
        XCTAssertEqual(try XCTUnwrap(a.confirm()).radians, 0)
    }

    func testSwapBothWaysPreservesPhysicalZeroOnASlope() throws {
        var steering = Steering()
        let axes = try XCTUnwrap(FlightAxes(0))
        steering.receive(axes.mapped(sample(0, right: 0, bank: 2.5)))
        XCTAssertTrue(steering.centreNow())
        steering.receive(axes.mapped(sample(0.1, right: 0, bank: 6)))
        let previous = steering.input().0
        XCTAssertGreaterThan(previous, 0)
        steering.reverseAxes()
        XCTAssertEqual(steering.input().0, -previous, accuracy: 0.0001)
        let corrected = try XCTUnwrap(FlightAxes(.pi))
        steering.receive(corrected.mapped(sample(0.2, right: 0, bank: 2.5)))
        XCTAssertEqual(steering.input().0, 0)
        steering.reverseAxes()
        XCTAssertEqual(try XCTUnwrap(steering.zero?.roll), 2.5, accuracy: 0.0001)
    }

    func testRetryWhileBankedDoesNotRelearnZeroOrReverseDirection() {
        for sign in [-1.0, 1] {
            var steering = Steering()
            let axes = FlightAxes(0)!
            steering.receive(axes.mapped(sample(0, right: 0, bank: 0)))
            steering.beginFlight()
            for index in 1...5 {
                steering.receive(axes.mapped(sample(0.1 * Double(index), right: 0, bank: 5*sign)))
            }
            steering.beginFlight()
            steering.receive(axes.mapped(sample(0.6, right: 0, bank: 2*sign)))
            XCTAssertGreaterThan(steering.input().0 * sign, 0)
        }
    }

    func testFirstFrameOfOppositeTurnMovesInRequestedDirection() {
        for sign in [-1.0, 1] {
            var flight = Approach()
            let area = FlightSpace(size:CGSize(width:997,height:787),origin:.zero,height:618)
            flight.advance(dt: 0.2, roll: sign, pitch: 0, space:area, tilt: true)
            let oldX = flight.point!.x
            flight.advance(dt: 0.025, roll: -0.24*sign, pitch: 0, space:area, tilt: true)
            XCTAssertLessThan(flight.bank*sign, 0)
            XCTAssertLessThan((flight.point!.x-oldX)*sign, 0)
        }
    }
}
