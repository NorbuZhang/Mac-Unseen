// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation
import simd

/// A signed horizontal direction in the sensor's XY plane. Only the angle
/// is persisted, not the observations or the player's neutral position.
struct FlightAxes: Equatable {
    let radians: Double
    init?(_ radians: Double) {
        guard radians.isFinite, abs(radians) <= .pi else { return nil }
        self.radians = radians
    }

    /// Apply the player's mounting calibration before calculating the same
    /// side-to-side roll and front-to-back pitch as the upright live dial.
    func mapped(_ motion: MotionReading?) -> MotionReading? {
        guard var motion, let a = motion.accelerometer,
              a.x.isFinite, a.y.isFinite, a.z.isFinite, abs(a.z) > 0.3 else { return nil }
        let right = SIMD2(cos(radians), sin(radians))
        let gravity = SIMD2(a.x, a.y)
        let lateral = simd_dot(gravity, right)
        let longitudinal = simd_dot(gravity, SIMD2(right.y, -right.x))
        motion.orientation = OrientationReading(
            roll: atan2(lateral, abs(a.z)) * 180 / .pi,
            pitch: atan2(longitudinal, hypot(a.z, lateral)) * 180 / .pi,
            yaw: motion.orientation?.yaw ?? 0
        )
        return motion
    }
}

/// The player lifts the right edge, so the observed change points to the
/// left. Keep the original rest pose even when samples stop during the lift.
struct FlightAlignment {
    enum Step { case level, lift, review }
    enum State { case waiting, moving, tooSteep, ready, offline }
    static let target = 4.0
    private static let timeout = 0.85
    private(set) var state: State = .waiting
    private(set) var angle = 0.0
    private(set) var levelSample: MotionReading?
    private(set) var latest: MotionReading?
    private var level = SIMD3<Double>.zero
    private var rest = [SIMD3<Double>]()
    private struct Hold {
        let start: Double
        var vector: SIMD2<Double>
        var count = 1
    }
    private var hold: Hold?
    private var captured: FlightAxes?
    private var stamp: Double?
    private var lastUpdate = Date()

    var step: Step {
        if captured != nil { return .review }
        return levelSample == nil ? .level : .lift
    }
    var holding: Bool { hold != nil }
    var progress: Double {
        if latest == nil || state == .tooSteep { return 0 }
        if step == .level { return Double(rest.count) / 3 }
        return holding || step == .review ? 1 : min(angle / Self.target, 1)
    }
    var canConfirm: Bool {
        latest != nil && (step == .level ? angle <= 20 : step == .review)
    }

    private mutating func interrupt(_ reason: State) {
        state = reason
        rest.removeAll(keepingCapacity: true)
        hold = nil
        latest = nil
    }

    var expiry: Date { lastUpdate.addingTimeInterval(Self.timeout) }

    mutating func expire(now: Date = Date()) {
        if now >= expiry { interrupt(.offline) }
    }

    mutating func receive(_ live: MotionReading?, now: Date = Date()) {
        guard let a = live?.accelerometer, let t = a.timestamp, t.isFinite else {
            interrupt(.offline)
            return
        }
        if t == stamp { expire(now: now); return }
        if let stamp, t < stamp || t - stamp >= Self.timeout || now.timeIntervalSince(lastUpdate) >= Self.timeout {
            interrupt(.waiting)
        }
        stamp = t
        lastUpdate = now
        let raw = SIMD3(a.x, a.y, a.z)
        let magnitude = simd_length(raw)
        guard (0.82...1.18).contains(magnitude) else {
            interrupt(.moving)
            return
        }
        let g = raw / magnitude
        latest = live
        // Preserve the measured axis when the player puts the Mac back down.
        // Only a separate confirm action can commit it to the game.
        if captured != nil {
            state = .ready
            return
        }
        if step == .level {
            angle = acos(min(1, abs(g.z))) * 180 / .pi
            guard angle <= 8 else {
                rest.removeAll(keepingCapacity: true)
                state = .tooSteep
                return
            }
            rest.append(g)
            if rest.contains(where: { simd_distance($0, g) > 0.024 }) {
                state = .moving
                rest = [g]
                return
            }
            state = .waiting
            if rest.count == 3 {
                let average = simd_normalize(rest.reduce(.zero, +))
                // On entry the user might already be holding an edge up.
                // Don't learn the return to the desk as a lift in reverse.
                if abs(average.z) < cos(3 * .pi / 180) {
                    state = .tooSteep
                    rest.removeFirst()
                } else {
                    setLevel(average)
                }
            }
            return
        }

        let delta = level - g
        angle = 2 * asin(min(1, simd_length(delta) / 2)) * 180 / .pi
        guard angle <= 25 else {
            hold = nil
            state = .tooSteep
            return
        }
        state = .ready
        // A near-level starting pose may already be off by up to 3°. The
        // initial lift must exceed that range. Allow a little hand tremor
        // once the gesture has started, without accepting a tap or a bounce.
        let threshold = holding ? Self.target - 0.5 : Self.target
        guard angle + 1e-8 >= threshold else { hold = nil; return }
        let xy = SIMD2(delta.x, delta.y)
        guard simd_length(xy) > 0.01 else { hold = nil; return }
        let v = simd_normalize(xy)
        guard var h = hold else {
            hold = Hold(start: t, vector: v)
            return
        }
        guard simd_dot(simd_normalize(h.vector), v) > 0.88 else {
            hold = nil
            state = .moving
            return
        }
        h.vector += v
        h.count += 1
        guard h.count >= 3, t - h.start >= 0.2 - 1e-8 else {
            hold = h
            return
        }
        captured = direction(h.vector)
        hold = nil
    }

    mutating func confirm(now: Date = Date()) -> FlightAxes? {
        expire(now: now)
        guard canConfirm, let a = latest?.accelerometer else { return nil }
        if let captured { return captured }
        setLevel(simd_normalize(SIMD3(a.x, a.y, a.z)))
        return nil
    }

    private mutating func setLevel(_ reference: SIMD3<Double>) {
        level = reference
        levelSample = latest
        levelSample?.accelerometer = VectorReading(x: reference.x, y: reference.y, z: reference.z, timestamp: stamp)
        angle = 0
        state = .ready
    }

    private func direction(_ v: SIMD2<Double>) -> FlightAxes? {
        let angle = atan2(v.y, v.x)
        let cardinal = (angle / (.pi / 2)).rounded() * (.pi / 2)
        return FlightAxes(abs(angle - cardinal) < .pi / 12 ? cardinal : angle)
    }
}
