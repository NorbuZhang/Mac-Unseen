// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI
import XCTest
@testable import MacUnseen

private var field: FlightSpace {
    FlightSpace(size: CGSize(width: 1000, height: 790), origin: CGPoint(x: 223, y: 53), height: 620)
}

final class ApproachTests: XCTestCase {
    func testIdleFlightSettlesOnlyAfterMotionAndEffectsHaveFinished() {
        var game = Approach()
        XCTAssertFalse(game.isStationary, "The first frame must establish the starting point")
        game.advance(dt: 0.025, roll: 0, pitch: 0, space: field)
        XCTAssertTrue(game.isStationary)
        game.advance(dt: 0.1, roll: 1, pitch: 0, space: field, altitude: 1)
        XCTAssertFalse(game.isStationary)
        for _ in 0..<20 { game.advance(dt: 0.025, roll: 0, pitch: 0, space: field) }
        XCTAssertFalse(game.isStationary, "The plane is still losing altitude")
        for _ in 0..<60 { game.advance(dt: 0.025, roll: 0, pitch: 0, space: field) }
        XCTAssertTrue(game.isStationary)
        XCTAssertTrue(game.trail.isEmpty)
        game.beginLanding()
        XCTAssertFalse(game.isStationary, "Landing continues without input")
    }

    func testIdleCruiseHasNoClockDrivenRoute() {
        var game = Approach()
        for _ in 0..<600 { game.advance(dt: 0.25, roll: 0, pitch: 0, space: field) }
        XCTAssertEqual(game.point, field.start)
        XCTAssertEqual(game.section, .motion)
        XCTAssertTrue(game.visited.isEmpty)
        XCTAssertNil(game.landing)
        XCTAssertNil(game.outcome)
    }

    func testInvalidAndLongFrames() throws {
        var game = Approach()
        for dt in [Double.nan, -.infinity, .infinity, -1, 0] {
            game.advance(dt: dt, roll: 1, pitch: 1, space: field)
        }
        XCTAssertNil(game.point)
        game.advance(dt: 600, roll: .nan, pitch: .infinity, space: field)
        XCTAssertEqual(game.elapsed, 0.25)
        XCTAssertEqual(game.point, field.start)
        var positions = [CGPoint]()
        for fps in [20, 60, 120] {
            var flight = Approach()
            for _ in 0..<fps { flight.advance(dt: 1/Double(fps), roll: 1, pitch: 1, space: field) }
            let p = try XCTUnwrap(flight.point)
            XCTAssertLessThan(hypot(p.x - field.start.x, p.y - field.start.y), 342)
            XCTAssertLessThanOrEqual(flight.trail.count, 17)
            positions.append(p)
        }
        for p in positions {
            XCTAssertEqual(p.x, positions[0].x, accuracy: 2)
            XCTAssertEqual(p.y, positions[0].y, accuracy: 2)
        }
    }

    func testPointerTakesPriorityAndCanTravelIntoSidebar() throws {
        var game = Approach()
        var space = field
        space.map.viewport = CGRect(x: 0, y: 90, width: 222, height: 500)
        space.map.rows[.network] = CGRect(x: 10, y: 288, width: 194, height: 30)
        let goal = CGPoint(x: -90, y: 250)
        for _ in 0..<80 {
            game.advance(dt: 0.02, roll: 1, pitch: -1, space: space, pointer: goal)
        }
        let p = try XCTUnwrap(game.point)
        XCTAssertEqual(p.x, goal.x, accuracy: 0.1)
        XCTAssertEqual(p.y, goal.y, accuracy: 0.1)
        XCTAssertEqual(game.section, .network)
        for _ in 0..<10 { game.advance(dt: 0.1, roll: 1, pitch: 0, space: space) }
        XCTAssertGreaterThan(try XCTUnwrap(game.point).x, 0)
        XCTAssertEqual(game.section, .network)
    }

    func testContactBlocksAndRecoversWithoutEndingFlight() throws {
        let barrier = FlightBarrier(section: .motion, center: CGPoint(x: 672, y: field.start.y),
                                    radius: 27, marker: false)
        var space = field
        space.barriers = [barrier]
        var game = Approach()
        for _ in 0..<4 { game.advance(dt: 0.25, roll: 1, pitch: 0, space: space) }
        XCTAssertGreaterThan(game.impact, 0)
        XCTAssertGreaterThanOrEqual(barrier.distance(try XCTUnwrap(game.point)), Approach.hitRadius)
        XCTAssertNil(game.outcome)
        for _ in 0..<4 { game.advance(dt: 0.25, roll: -1, pitch: 0, space: space) }
        XCTAssertEqual(game.impact, 0)
        XCTAssertLessThan(try XCTUnwrap(game.point).x, field.start.x)
        for altitude in [-1.0, 0, 1.0] {
            var free = Approach()
            if altitude == 0 { free.select(.storage) }
            for _ in 0..<4 {
                free.advance(dt: 0.25, roll: 1, pitch: 0, space: space, altitude: altitude)
            }
            XCTAssertEqual(free.impact, 0)
            XCTAssertGreaterThan(try XCTUnwrap(free.point).x, barrier.frame.maxX)
            if altitude != 0 { XCTAssertGreaterThan(altitude * free.lift, Approach.clearance) }
        }
    }

    func testLandingIsOptionalAndCanBeAbortedOrRetried() {
        var game = Approach()
        game.select(.fans)
        game.advance(dt: 0.1, roll: 1, pitch: 1, space: field)
        let p = game.point
        game.beginLanding()
        XCTAssertEqual(game.zoom, 0)
        XCTAssertEqual(game.velocity, .zero)
        XCTAssertTrue(game.trail.isEmpty)
        game.advance(dt: 0.1, roll: 0, pitch: 0, space: field)
        XCTAssertTrue(game.zoom > 0 && game.zoom < 1)
        let partial = game.zoom
        game.flyAgain()
        XCTAssertEqual(game.zoom, partial)
        game.advance(dt: 0.2, roll: 0, pitch: 0, space: field)
        XCTAssertNil(game.landing)
        XCTAssertEqual(game.point, p)
        XCTAssertEqual(game.section, .fans)
        game.beginLanding()
        for _ in 0..<70 { game.advance(dt: 0.25, roll: 0, pitch: 0, space: field) }
        XCTAssertNotNil(game.outcome)
        game.beginLanding(retry: true)
        XCTAssertEqual(game.zoom, 1)
        XCTAssertNil(game.outcome)
        XCTAssertEqual(game.landing?.distance, FlightLanding().distance)
    }
}

final class SteeringTests: XCTestCase {
    private func sample(_ timestamp: Double, roll: Double, pitch: Double = 0) -> MotionReading {
        MotionReading(accelerometer: VectorReading(timestamp: timestamp),
                      orientation: OrientationReading(roll: roll, pitch: pitch))
    }

    func testInputWakesStationaryFlightButSensorNoiseDoesNot() {
        var steering = Steering()
        XCTAssertFalse(steering.hasCommand)
        steering.held.insert("w")
        XCTAssertTrue(steering.hasCommand)
        steering.held.removeAll()
        steering.pointer = .zero
        XCTAssertTrue(steering.hasCommand)
        steering.pointer = nil
        steering.receive(sample(1, roll: 0))
        XCTAssertTrue(steering.beginFlight())
        steering.receive(sample(1.1, roll: 1))
        XCTAssertFalse(steering.hasCommand)
        steering.receive(sample(1.2, roll: -5))
        XCTAssertTrue(steering.hasCommand)
        steering.receive(sample(1.3, roll: 0))
        XCTAssertFalse(steering.hasCommand)
    }

    func testTiltFollowsNewSamplesAcrossAngleWrapWithoutJitter() {
        var steering = Steering()
        steering.receive(sample(1, roll: 179.8))
        XCTAssertTrue(steering.beginFlight())
        steering.receive(sample(1.1, roll: -179.8, pitch: -0.5))
        XCTAssertEqual(steering.input().0, 0)
        XCTAssertEqual(steering.input().1, 0)
        steering.receive(sample(1.2, roll: -178.2, pitch: -10))
        XCTAssertEqual(steering.input().0, Steering.tilt(2), accuracy: 0.0001)
        XCTAssertEqual(steering.input().1, -0.24)
        steering.receive(sample(1.3, roll: -178.2, pitch: -10))
        XCTAssertEqual(steering.input().1, -1)
        XCTAssertTrue(steering.centreNow())
        steering.receive(sample(1.4, roll: 179.8))
        XCTAssertEqual(steering.input().0, Steering.tilt(-2), accuracy: 0.0001)
    }

    func testRepeatedTimestampDoesNotKeepMotionAlive() {
        let start = Date(timeIntervalSince1970: 100)
        var steering = Steering()
        steering.receive(sample(1, roll: 0), now: start)
        steering.receive(sample(1, roll: 0), now: start.addingTimeInterval(0.8))
        XCTAssertTrue(steering.hasSignal(at: start.addingTimeInterval(0.9)))
        let later = start.addingTimeInterval(1)
        XCTAssertFalse(steering.hasSignal(at: later))
        steering.receive(sample(2, roll: 2), now: later)
        XCTAssertTrue(steering.hasSignal(at: later))
        steering.receive(nil, now: later)
        XCTAssertFalse(steering.hasSignal(at: later))
    }

    func testDragOverridesKeyboardAndKeyboardOverridesTilt() {
        var steering = Steering()
        steering.receive(sample(0, roll: 0))
        steering.beginFlight()
        steering.receive(sample(0.1, roll: -10))
        steering.receive(sample(0.2, roll: -10))
        steering.held = [.rightArrow, .upArrow]
        steering.drag = CGSize(width: 0.5, height: -0.25)
        XCTAssertFalse(steering.tiltControlsFlight)
        XCTAssertEqual(steering.input().0, 0.5)
        XCTAssertEqual(steering.input().1, -0.25)
        steering.drag = nil
        XCTAssertEqual(steering.input().0, 1)
        XCTAssertEqual(steering.input().1, 1)
        steering.held.removeAll()
        XCTAssertTrue(steering.tiltControlsFlight)
        XCTAssertEqual(steering.input().0, -1)
        steering.usingSensor = false
        XCTAssertEqual(steering.input().0, 0)
    }

    func testArrowDragAndTiltCanMoveVerticallyWithoutChangingAltitude() throws {
        for sign in [-1.0, 1.0] {
            var keys = Steering()
            keys.held = [sign > 0 ? .upArrow : .downArrow]
            var drag = Steering()
            drag.drag = CGSize(width: 0, height: sign * 0.8)
            var sensor = Steering()
            sensor.receive(sample(0, roll: 0))
            XCTAssertTrue(sensor.beginFlight())
            sensor.receive(sample(0.1, roll: 0, pitch: sign * 6))
            sensor.receive(sample(0.2, roll: 0, pitch: sign * 6))
            for steering in [keys, drag, sensor] {
                var flight = Approach()
                let (roll, pitch) = steering.input()
                flight.advance(dt: 0.2, roll: roll, pitch: pitch, space: field, tilt: steering.tiltControlsFlight)
                let p = try XCTUnwrap(flight.point)
                XCTAssertEqual(p.x, field.start.x)
                XCTAssertGreaterThan(sign * (field.start.y - p.y), 10)
                XCTAssertEqual(flight.lift, 0)
            }
        }
    }

    func testSmallOffsetsAndProgressiveResponse() {
        for angle in [-1.5, -1.0, -0.01, 0, 1, 1.5] {
            XCTAssertEqual(Steering.tilt(angle), 0)
        }
        XCTAssertEqual(Steering.tilt(1.9, pitch: true), 0)
        XCTAssertLessThan(Steering.tilt(2) * 13.44, 0.6)
        XCTAssertGreaterThan(Steering.tilt(6) * 13.44, 6)
        XCTAssertEqual(Steering.tilt(8.5), 1)
        XCTAssertEqual(Steering.tilt(-10), -1)
        for degree in stride(from: 0.0, through: 10, by: 0.1) {
            XCTAssertEqual(Steering.tilt(degree), -Steering.tilt(-degree))
            XCTAssertLessThanOrEqual(Steering.tilt(degree), Steering.tilt(degree + 0.1))
        }
    }

    func testMedianCalibrationIgnoresSingleKnockAcrossWrap() throws {
        var steering = Steering()
        steering.receive(sample(1.0, roll: 179.9, pitch: 1))
        steering.receive(sample(1.1, roll: -179.9, pitch: 1.1))
        steering.receive(sample(1.2, roll: 169.0, pitch: 10))
        XCTAssertTrue(steering.beginFlight())
        let zero = try XCTUnwrap(steering.zero)
        XCTAssertEqual(zero.roll, 179.9, accuracy: 0.001)
        XCTAssertEqual(zero.pitch, 1.1, accuracy: 0.001)
        steering.receive(sample(1.3, roll: -179.6, pitch: 1.3))
        XCTAssertEqual(steering.input().0, 0)
        XCTAssertEqual(steering.input().1, 0)
    }

    func testAutomaticCentreWaitsForPitchToSettleOnASlope() {
        var steering = Steering()
        for i in 0...2 {
            steering.receive(sample(Double(i) / 10, roll: 0, pitch: Double(i) * 1.5))
        }
        XCTAssertFalse(steering.readyToCentre)
        steering.receive(sample(0.3, roll: 0, pitch: 3.2))
        steering.receive(sample(0.4, roll: 0, pitch: 3.1))
        XCTAssertTrue(steering.readyToCentre)
        XCTAssertTrue(steering.beginFlight())
        XCTAssertEqual(steering.input().1, 0)
    }

    func testExplicitCentringUsesTheCurrentPoseImmediately() {
        var steering = Steering()
        steering.receive(sample(1.0, roll: 0))
        steering.receive(sample(1.1, roll: 0))
        steering.beginFlight()
        steering.receive(sample(1.2, roll: 5, pitch: -4))
        XCTAssertTrue(steering.centreNow())
        XCTAssertEqual(steering.zero?.roll, 5)
        XCTAssertEqual(steering.input().0, 0)
        XCTAssertEqual(steering.input().1, 0)
        steering.receive(sample(1.3, roll: 5, pitch: -4))
        steering.beginFlight()
        XCTAssertEqual(steering.input().0, 0)
    }

    func testPauseDuringATurnKeepsTheOriginalLevel() {
        var steering = Steering()
        steering.receive(sample(0, roll: -1))
        steering.beginFlight()
        for i in 1...4 { steering.receive(sample(Double(i)/10, roll: 4)) }
        XCTAssertTrue(steering.beginFlight())
        XCTAssertEqual(steering.zero?.roll, -1)
        XCTAssertGreaterThan(steering.input().0, 0)
        steering.receive(sample(0.5, roll: -1))
        XCTAssertEqual(steering.input().0, 0)
    }

    func testTransientAndStaleCommandsAreSuppressedBeforeDisconnect() {
        var steering = Steering()
        let start = Date(timeIntervalSince1970: 1000)
        steering.receive(sample(1, roll: 0), now: start)
        steering.beginFlight(now: start)
        let second = start.addingTimeInterval(0.11)
        steering.receive(sample(1.11, roll: 15), now: second)
        for _ in 0..<4 {
            steering.receive(sample(1.11, roll: 15), now: second)
            XCTAssertEqual(steering.input(at: second).0, 0.24)
        }
        let third = start.addingTimeInterval(0.22)
        steering.receive(sample(1.22, roll: 15), now: third)
        XCTAssertEqual(steering.input(at: third).0, 1)
        let stale = third.addingTimeInterval(0.27)
        XCTAssertTrue(steering.hasSignal(at: stale))
        XCTAssertEqual(steering.input(at: stale).0, 0)
        XCTAssertFalse(steering.hasSignal(at: third.addingTimeInterval(1)))
        steering.receive(sample(2.3, roll: 0), now: third.addingTimeInterval(1.1))
        XCTAssertEqual(steering.input(at: third.addingTimeInterval(1.1)).0, 0)
    }

    func testTiltBrakesQuicklyAndReversalHasNoResidualMotion() throws {
        for fps in [30, 40, 60, 120] {
            for tilt in [true, false] {
                var game = Approach()
                for _ in 0..<fps { game.advance(dt: 1/Double(fps), roll: 1, pitch: 0, space: field, tilt: tilt) }
                let released = try XCTUnwrap(game.point)
                var opposite = game
                opposite.advance(dt: 1/Double(fps), roll: -1, pitch: 0, space: field, tilt: true)
                XCTAssertLessThan(try XCTUnwrap(opposite.point).x, released.x)
                for _ in 0..<fps { game.advance(dt: 1/Double(fps), roll: 0, pitch: 0, space: field, tilt: tilt) }
                let coast = try XCTUnwrap(game.point).x - released.x
                XCTAssertLessThan(coast, tilt ? 13 : 19)
                XCTAssertGreaterThan(coast, tilt ? 9 : 14)
                XCTAssertEqual(game.bank, 0, accuracy: 0.01)
            }
        }
    }

    func testTiltOnlyFlightWithIrregularSnapshots() throws {
        for interval in [0.10, 0.11, 0.15, 0.20] {
            let start = Date(timeIntervalSince1970: 1000)
            var game = Approach()
            var steering = Steering()
            steering.receive(sample(1.0, roll: 179.8), now: start)
            steering.beginFlight(now: start)
            var next = interval
            for tick in 1...80 {
                let t = Double(tick)/40
                let time = start.addingTimeInterval(t)
                if t >= next {
                    let jitter = sin(t * 27) * 0.2
                    let tilt = t < 1.2 ? -6.0 : 0.0
                    steering.receive(sample(1+t, roll: (179.8+tilt+jitter).remainder(dividingBy: 360),
                                            pitch: jitter), now: time)
                    next += interval
                }
                let command = steering.input(at: time)
                game.advance(dt: 1/40.0, roll: command.0, pitch: command.1, space: field, tilt: steering.tiltControlsFlight)
            }
            let p = try XCTUnwrap(game.point)
            XCTAssertLessThan(p.x, field.start.x - 90)
            XCTAssertEqual(p.y, field.start.y)
            XCTAssertEqual(game.velocity, .zero)
        }
    }

    func testAltitudeKeysWorkWithTiltAndArrows() {
        var steering = Steering()
        steering.receive(sample(0, roll: 0))
        steering.beginFlight()
        steering.receive(sample(0.1, roll: -6))
        steering.held = ["w"]
        XCTAssertEqual(steering.altitude, 1)
        XCTAssertTrue(steering.tiltControlsFlight)
        XCTAssertLessThan(steering.input().0, 0)
        steering.held = ["s", .rightArrow]
        XCTAssertEqual(steering.altitude, -1)
        XCTAssertEqual(steering.input().0, 1)
        steering.held = ["s", "w"]
        XCTAssertEqual(steering.altitude, 0)
        steering.pointer = .zero
        XCTAssertFalse(steering.tiltControlsFlight)
    }
}
