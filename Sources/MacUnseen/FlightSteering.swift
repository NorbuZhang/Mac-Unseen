// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

/// The sensor publishes more slowly than the simulation. Filter once per
/// accelerometer sample and let the game read the command between samples.
struct Steering {
    var held = Set<KeyEquivalent>()
    var drag: CGSize?
    var usingSensor = false
    private(set) var zero: OrientationReading?
    private var recent = [OrientationReading]()
    private var stamp: Double?
    private var lastSample = Date.distantPast

    // A missed update should not keep steering the plane for the entire
    // disconnect timeout. Leave enough margin for one skipped 10 Hz poll.
    private static let coastLimit = 0.25
    private static let disconnect = 0.95

    var readyToCentre: Bool {
        guard recent.count == 3 else { return false }
        return recent.allSatisfy {
            abs($0.roll) < 2 && abs(($0.roll - recent[0].roll).remainder(dividingBy: 360)) < 0.8
                && abs(($0.pitch - recent[0].pitch).remainder(dividingBy: 360)) < 0.8
        }
    }

    var pointer: CGPoint?
    var released = false
    var altitude: Double { (held.contains("w") ? 1 : 0) - (held.contains("s") ? 1 : 0) }
    private var arrows: Bool {
        held.contains(.leftArrow) || held.contains(.rightArrow) || held.contains(.upArrow) || held.contains(.downArrow)
    }
    var tiltControlsFlight: Bool { usingSensor && !arrows && drag == nil && pointer == nil }

    var hasCommand: Bool {
        if pointer != nil || drag != nil || !held.isEmpty { return true }
        guard usingSensor else { return false }
        let (roll, pitch) = input()
        return roll != 0 || pitch != 0
    }

    mutating func receive(_ live: MotionReading?, now: Date = Date()) {
        guard let reading = live?.orientation, reading.roll.isFinite, reading.pitch.isFinite,
              let timestamp = live?.accelerometer?.timestamp, timestamp.isFinite else {
            recent.removeAll(keepingCapacity: true)
            stamp = nil
            lastSample = .distantPast
            return
        }
        guard timestamp != stamp else { return }
        if let stamp, timestamp < stamp || timestamp - stamp > Self.coastLimit ||
            now.timeIntervalSince(lastSample) > Self.coastLimit {
            recent.removeAll(keepingCapacity: true)
        }
        stamp = timestamp
        lastSample = now
        if recent.count == 3 { recent.removeFirst() }
        recent.append(reading)
    }

    func hasSignal(at now: Date = Date()) -> Bool {
        !recent.isEmpty && now.timeIntervalSince(lastSample) < Self.disconnect
    }

    var fresh: Bool {
        !recent.isEmpty && Date().timeIntervalSince(lastSample) <= Self.coastLimit
    }

    func expiry(inFlight: Bool) -> Date {
        lastSample.addingTimeInterval(inFlight ? Self.disconnect : Self.coastLimit)
    }

    // A 180° change of sensor coordinates negates both mapped angles.
    // Keep the neutral physical pose and the freshness of the last reading.
    mutating func reverseAxes() {
        func reversed(_ r: OrientationReading) -> OrientationReading {
            OrientationReading(roll: -r.roll, pitch: -r.pitch)
        }
        zero = zero.map(reversed)
        recent = recent.map(reversed)
    }

    // An explicit C press means "this angle, now", even if the last two
    // samples came from a different position. Forget the previous turn.
    mutating func centreNow(at now: Date = Date()) -> Bool {
        guard let latest = recent.last, now.timeIntervalSince(lastSample) <= Self.coastLimit else { return false }
        zero = latest
        recent = [latest]
        usingSensor = true
        return true
    }

    // Reuse one level reference across retries and pauses. Restarting while
    // banked must not turn "slightly less left" into "right".
    @discardableResult
    mutating func beginFlight(now: Date = Date()) -> Bool {
        guard let newest = recent.last, now.timeIntervalSince(lastSample) <= Self.coastLimit else {
            usingSensor = false
            return false
        }
        if zero == nil {
            // Median in an unwrapped neighbourhood, so +179.9 and -179.9
            // stay close and a single knock at launch cannot bias the flight.
            func centre(_ key: KeyPath<OrientationReading, Double>) -> Double {
                let ref = newest[keyPath: key]
                guard recent.count == 3 else { return ref }
                let a = (recent[0][keyPath: key] - ref).remainder(dividingBy: 360)
                let b = (recent[1][keyPath: key] - ref).remainder(dividingBy: 360)
                return ref + [a, b, 0].sorted()[1]
            }
            zero = OrientationReading(roll: centre(\.roll), pitch: centre(\.pitch))
        }
        usingSensor = true
        return true
    }

    /// Ease in near level. A 6° bank can reach the opposite gate in under
    /// five seconds and a 6° pitch can clear a component in under a second.
    static func tilt(_ angle: Double, pitch: Bool = false) -> Double {
        guard angle.isFinite else { return 0 }
        let delta = angle.remainder(dividingBy: 360)
        let threshold = pitch ? 2.0 : 1.5
        let span = pitch ? 5.0 : 7.0
        let x = min(1, max(0, (abs(delta) - threshold) / span))
        return (delta < 0 ? -1 : 1) * x * (0.5 + 0.5 * x)
    }

    func input(at now: Date = Date()) -> (Double, Double) {
        if let drag { return (drag.width, drag.height) }
        if arrows {
            return ((held.contains(.rightArrow) ? 1 : 0) - (held.contains(.leftArrow) ? 1 : 0),
                    (held.contains(.upArrow) ? 1 : 0) - (held.contains(.downArrow) ? 1 : 0))
        }
        guard usingSensor, let newest = recent.last, let zero,
              now.timeIntervalSince(lastSample) <= Self.coastLimit else { return (0, 0) }

        func axis(_ key: KeyPath<OrientationReading, Double>, pitch: Bool = false) -> Double {
            func command(_ value: OrientationReading) -> Double {
                Self.tilt(value[keyPath: key] - zero[keyPath: key], pitch: pitch)
            }
            let next = command(newest)
            // Limit a sudden increase just until the next distinct sample.
            // Never delay a release or keep pushing in the old direction.
            let prior = recent.dropLast().last.map(command) ?? 0
            let confirmed = prior * next > 0 ? abs(prior) : 0
            return min(abs(next), confirmed + 0.24) * (next < 0 ? -1 : 1)
        }
        return (axis(\.roll), axis(\.pitch, pitch: true))
    }
}

// AppKit keeps delivering the drag to its originating view, even after the
// pointer leaves the document and moves over a sidebar button.
struct FlightPointer: NSViewRepresentable {
    let scroll: (Double) -> Void
    let input: (CGPoint,CGSize,Bool) -> Void
    final class Surface: NSView {
        override var isFlipped: Bool { true }
        var wheel: ((Double) -> Void)?
        override func scrollWheel(with event: NSEvent) {
            wheel?(-event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 1 : 20))
        }
        var start = CGPoint.zero
        var send: ((CGPoint,CGSize,Bool) -> Void)?
        override func mouseDown(with event: NSEvent) {
            start = convert(event.locationInWindow,from:nil)
            mouseDragged(with:event)
        }
        override func mouseDragged(with event: NSEvent) {
            let p = convert(event.locationInWindow,from:nil)
            send?(p,CGSize(width:p.x-start.x,height:p.y-start.y),false)
        }
        override func mouseUp(with event: NSEvent) {
            send?(convert(event.locationInWindow,from:nil),.zero,true)
        }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface,context: Context) { view.send = input; view.wheel = scroll }
}
