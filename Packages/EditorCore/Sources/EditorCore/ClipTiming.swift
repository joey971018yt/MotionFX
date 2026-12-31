import Foundation
import CurveMath

public enum SpeedTemplate: String, CaseIterable, Sendable {
    case custom, montage, hero, bullet, jump, flashIn, flashOut

    public var title: String {
        switch self {
        case .custom: "自訂"
        case .montage: "蒙太奇"
        case .hero: "英雄時刻"
        case .bullet: "子彈時間"
        case .jump: "跳接"
        case .flashIn: "閃進"
        case .flashOut: "閃出"
        }
    }

    public var points: [SimpleSpeedPoint] {
        let values: [Double] = switch self {
        case .custom: [1, 1]
        case .montage: [1, 4, 0.5, 3, 1]
        case .hero: [1, 2, 0.25, 0.25, 1]
        case .bullet: [3, 1, 0.1, 0.1, 1, 3]
        case .jump: [1, 1, 8, 1, 1]
        case .flashIn: [8, 2, 1, 1]
        case .flashOut: [1, 1, 2, 8]
        }
        return values.enumerated().map {
            SimpleSpeedPoint(normalizedTime: Double($0.offset) / Double(values.count - 1), speed: $0.element)
        }
    }
}

public extension TimeRemapTrack {
    var isSimple: Bool { curveStyle == .simpleCapCut && mode == .speedRamp }

    mutating func normalizeSimplePoints() {
        simplePoints.sort { $0.normalizedTime < $1.normalizedTime }
        if simplePoints.count < 2 { simplePoints = SpeedTemplate.custom.points }
        let last = simplePoints.count - 1
        let gap = min(0.001, 0.5 / Double(last))
        for i in simplePoints.indices {
            let lo = i == 0 ? 0 : simplePoints[i-1].normalizedTime + gap
            let hi = 1 - Double(last - i) * gap
            simplePoints[i].normalizedTime = min(hi, max(lo, simplePoints[i].normalizedTime))
            simplePoints[i].speed = simplePoints[i].speed.clamped(to: 0.1...10)
        }
        simplePoints[0].normalizedTime = 0
        simplePoints[last].normalizedTime = 1
    }

    // The zero-slope cubic 3u²−2u³ is monotone on each interval. Reuse the
    // composite Simpson LUT for both duration and random-access sampling.
    var simpleIntegrator: VelocityIntegrator {
        VelocityIntegrator(controlPoints: simplePoints.map {
            SpeedControlPoint(outputTime: $0.normalizedTime, speed: $0.speed.clamped(to: 0.1...10),
                              outInfluence: Vec2(x: 1.0/3, y: 0), inInfluence: Vec2(x: 1.0/3, y: 1))
        }, space: logarithmicSimpleSpeed ? .logarithmic : .speed)
    }

    func proIntegrator(head: Double) -> VelocityIntegrator {
        VelocityIntegrator(controlPoints: speedPoints.map {
            SpeedControlPoint(outputTime: $0.outputTime.seconds, speed: $0.speed.clamped(to: -2...10),
                              outInfluence: $0.outInfluence, inInfluence: $0.inInfluence)
        }, initialSourceTime: head, space: usesProGraphScale ? .professionalGraph : .speed)
    }

    mutating func shift(by delta: RationalTime) {
        for i in speedPoints.indices { speedPoints[i].outputTime = speedPoints[i].outputTime + delta }
        for i in sourceTimeKeyframes.keyframes.indices {
            sourceTimeKeyframes.keyframes[i].time = sourceTimeKeyframes.keyframes[i].time + delta
        }
    }
}

public extension Layer {
    var supportsSpeed: Bool { type == .video || type == .audio || type == .precomp }
    var supportsReverse: Bool { type == .video || type == .audio }
    var usesCurve: Bool { (timeRemap?.mode ?? .disabled) != .disabled }
    var linearSpeed: Double { abs(stretch) > 0.0001 ? 1 / abs(stretch) : 1 }
    var outputSpan: Double { max(1.0 / 60000, (outPoint - inPoint).seconds) }

    var sourceWindow: (head: Double, span: Double) {
        if usesCurve, let track = timeRemap {
            return (max(0, track.sourceHead ?? (inPoint - startTime).seconds),
                    max(1.0 / 60000, track.sourceSpan ?? outputSpan))
        }
        return (max(0, (inPoint - startTime).seconds * linearSpeed), outputSpan * linearSpeed)
    }

    mutating func setLinearSpeed(_ speed: Double) {
        guard supportsSpeed, !usesCurve, speed.isFinite else { return }
        let window = sourceWindow
        stretch = 1 / speed.clamped(to: 0.1...10)
        startTime = inPoint - .fromSeconds(window.head * stretch)
        outPoint = inPoint + .fromSeconds(max(1.0 / 60000, window.span * stretch))
        frameInterpolation.prebakeCacheKey = nil
    }

    mutating func setCurveEnabled(_ enabled: Bool) {
        guard supportsSpeed, usesCurve != enabled else { return }
        var track = timeRemap ?? TimeRemapTrack()
        if enabled {
            track.mode = track.savedMode == .keyframeMap ? .keyframeMap : .speedRamp
        } else {
            track.savedMode = track.mode
            track.mode = .disabled
        }
        applyTrack(track)
    }

    mutating func applyTrack(_ input: TimeRemapTrack) {
        guard supportsSpeed else { return }
        let window = sourceWindow
        var track = input
        track.sourceHead = window.head
        track.sourceSpan = window.span
        frameInterpolation.prebakeCacheKey = nil
        if track.mode == .disabled {
            startTime = inPoint - .fromSeconds(window.head / linearSpeed)
            outPoint = inPoint + .fromSeconds(window.span / linearSpeed)
        } else if track.isSimple {
            track.normalizeSimplePoints()
            let average = track.simpleIntegrator.rawSourceTime(atOutputTime: 1).clamped(to: 0.1...10)
            outPoint = inPoint + .fromSeconds(max(1.0 / 60000, window.span / average))
        } else {
            if !usesCurve || timeRemap?.isSimple == true {
                outPoint = inPoint + .fromSeconds(window.span)
            }
            if track.speedPoints.isEmpty {
                track.speedPoints = [inPoint, outPoint].map { SpeedPoint(outputTime: $0, speed: 1) }
            }
            if track.sourceTimeKeyframes.keyframes.isEmpty {
                track.sourceTimeKeyframes.keyframes = [
                    Keyframe(time: inPoint, value: window.head, interpolation: .linear),
                    Keyframe(time: outPoint, value: window.head + window.span, interpolation: .linear)
                ]
            }
        }
        timeRemap = track
    }

    mutating func shiftClip(by delta: RationalTime) {
        startTime = startTime + delta
        inPoint = inPoint + delta
        outPoint = outPoint + delta
        timeRemap?.shift(by: delta)
        frameInterpolation.prebakeCacheKey = nil
    }
}

/// Shared by preview, export, compound traversal and PCM mixing. Build once per audio path.
public struct ClipTimeMap: Sendable {
    public let head: Double
    public let tail: Double
    public let start: Double
    public let end: Double
    private let reversed: Bool
    private let linear: Double
    private let simpleRamp: VelocityIntegrator?
    private let proPlayback: VelocityIntegrator.BoundedPlayback?
    private let map: AnimatableProperty<Double>?
    private let span: Double
    private let average: Double

    public init(_ layer: Layer, duration: Double) {
        let window = layer.sourceWindow
        let limit = max(0, duration)
        head = min(window.head, limit)
        tail = max(head, min(window.head + window.span, limit))
        start = layer.inPoint.seconds
        end = max(start, layer.outPoint.seconds)
        span = window.span
        reversed = layer.isReversed
        let track = layer.usesCurve ? layer.timeRemap : nil
        linear = track == nil ? layer.linearSpeed : 1
        map = track?.mode == .keyframeMap ? track?.sourceTimeKeyframes : nil
        simpleRamp = track?.isSimple == true ? track?.simpleIntegrator : nil
        average = max(0.1, simpleRamp?.rawSourceTime(atOutputTime: 1) ?? 1)
        if let track, track.mode == .speedRamp, !track.isSimple {
            proPlayback = .init(ramp: track.proIntegrator(head: head), output: start...end, source: head...tail)
        } else {
            proPlayback = nil
        }
    }

    public func source(at seconds: Double) -> Double {
        let t = min(end, max(start, seconds))
        if let ramp = simpleRamp {
            let u = (t - start) / max(1e-12, end - start)
            let distance = u >= 1 ? span : span * ramp.rawSourceTime(atOutputTime: u) / average
            let forward = min(tail, max(head, head + distance))
            return reversed ? head + (tail - forward) : forward
        }
        let output = reversed ? start + (end - t) : t
        if let map {
            return map.evaluate(at: .fromSeconds(output, timescale: 24_000_000)).clamped(to: head...tail)
        }
        if let proPlayback { return proPlayback.sourceTime(at: output) }
        if t == start { return reversed ? tail : head }
        if t == end { return reversed ? head : tail }
        let distance = (t - start) * linear
        return (reversed ? tail - distance : head + distance).clamped(to: head...tail)
    }

    public func sample(at seconds: Double, fps: Double) -> FrameSampleRequest {
        let rate = fps.isFinite && fps > 0 ? fps : 30
        let time = source(at: seconds)
        let first = Int(ceil(head * rate - 1e-7))
        let last = max(first, Int(floor(tail * rate + 1e-7)))
        let exact = (time * rate).clamped(to: Double(first)...Double(last))
        let f0 = Int(floor(exact))
        let f1 = min(f0 + 1, last)
        let dt = 0.5 / rate
        let speed: Double
        if let ramp = simpleRamp {
            let u = (seconds - start) / max(1e-12, end - start)
            speed = ramp.instantSpeed(atOutputTime: u) * (reversed ? -1 : 1)
        } else if let proPlayback {
            let t = reversed ? start + end - seconds : seconds
            speed = proPlayback.ramp.instantSpeed(atOutputTime: t) * (reversed ? -1 : 1)
        } else if map != nil {
            let lo = max(start, seconds - dt), hi = min(end, seconds + dt)
            speed = (source(at: hi) - source(at: lo)) / max(1e-12, hi - lo)
        } else {
            speed = reversed ? -linear : linear
        }
        return FrameSampleRequest(sourceTime: time, sourceFrameIndex0: f0, sourceFrameIndex1: f1,
                                  fractionT: f0 == f1 ? 0 : Float(exact - Double(f0)), instantSpeed: speed)
    }
}

public extension ClipTimeMap {
    // Child layers use a half-open activity interval. A held end key must
    // sample the final active tick instead of an empty composition.
    func childSeconds(at seconds: Double) -> Double {
        min(source(at: seconds), max(head, tail - 1 / Double(RationalTime.defaultTimescale)))
    }

    func childTime(at time: RationalTime) -> RationalTime {
        .fromSeconds(childSeconds(at: time.seconds))
    }
}

public extension FrameSampleRequest {
    // AVAssetReader returns the first sample at or after its target. Request
    // an actual frame inside the trim, even when the end is between frames.
    func nearestSourceTime(fps: Double) -> Double {
        guard fps.isFinite, fps > 0 else { return sourceTime }
        return Double(fractionT >= 0.5 ? sourceFrameIndex1 : sourceFrameIndex0) / fps
    }
}
