import CoreGraphics
import Foundation

nonisolated struct PageDismissScrub {
    private struct Sample {
        let point: CGPoint
        let time: Date
    }

    private static let minimumTravel: CGFloat = 26
    private static let maximumStrokeTime: TimeInterval = 0.40
    private static let maximumSequenceTime: TimeInterval = 0.92

    private let trackingArea: CGRect
    private var isTracking: Bool
    private var matched = false
    private var strokeStart: Sample
    private var tip: Sample
    private var sequenceStart: Date?

    init(start: CGPoint, at time: Date, viewport: CGSize) {
        let area = CGRect(x: 16, y: 20, width: max(0, viewport.width - 32),
                          height: max(0, viewport.height - 56))
        trackingArea = area
        isTracking = area.contains(start)
        strokeStart = Sample(point: start, time: time)
        tip = strokeStart
    }

    mutating func advance(to point: CGPoint, at time: Date) -> Bool {
        guard !matched else { return false }
        let sample = Sample(point: point, time: time)
        if !isTracking {
            guard trackingArea.contains(point) else { return false }
            isTracking = true
            restart(at: sample)
            return false
        }

        if time.timeIntervalSince(tip.time) > Self.maximumStrokeTime {
            restart(at: sample)
            return false
        }

        let dx = tip.point.x - strokeStart.point.x
        let dy = tip.point.y - strokeStart.point.y
        let length = hypot(dx, dy)
        if length < Self.minimumTravel {
            if time.timeIntervalSince(strokeStart.time) > Self.maximumStrokeTime {
                restart(at: sample)
            } else if hypot(point.x - strokeStart.point.x, point.y - strokeStart.point.y) >= length {
                tip = sample
            }
            return false
        }

        // Measure the reversal along the thumb's stroke, including diagonal strokes.
        let stepX = point.x - tip.point.x
        let stepY = point.y - tip.point.y
        let forward = (stepX * dx + stepY * dy) / length
        if forward > 0 {
            tip = sample
            return false
        }
        let sideways = abs(stepX * dy - stepY * dx) / length
        guard -forward >= Self.minimumTravel, sideways <= -forward * 1.5 else { return false }

        let quick = isQuick(distance: length, duration: tip.time.timeIntervalSince(strokeStart.time))
            && isQuick(distance: -forward, duration: time.timeIntervalSince(tip.time))
        matched = quick && sequenceStart.map {
            time.timeIntervalSince($0) <= Self.maximumSequenceTime
        } == true
        sequenceStart = quick ? strokeStart.time : nil
        strokeStart = tip
        tip = sample
        return matched
    }

    private func isQuick(distance: CGFloat, duration: TimeInterval) -> Bool {
        duration <= Self.maximumStrokeTime && distance >= duration * 100
    }

    private mutating func restart(at sample: Sample) {
        strokeStart = sample
        tip = sample
        sequenceStart = nil
    }
}
