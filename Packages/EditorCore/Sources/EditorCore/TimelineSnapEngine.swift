import Foundation

/// 時間軸磁吸目標類型（起點、合成尾端、播放頭、片段入出點、關鍵幀、節拍標記）。
public enum TimelineSnapTargetKind: String, Sendable, Equatable, Hashable {
    case origin
    case compositionEnd
    case playhead
    case clipIn
    case clipOut
    case keyframe
    case beatMarker
}

/// 時間軸單一磁吸候選目標點（單位：合成時間秒）。
public struct TimelineSnapTarget: Sendable, Equatable, Hashable {
    public let time: Double
    public let kind: TimelineSnapTargetKind

    public init(time: Double, kind: TimelineSnapTargetKind) {
        self.time = time
        self.kind = kind
    }
}

/// 單時間點磁吸結果（供播放頭拖曳、片段修剪、關鍵幀拖曳與迷你時間軸使用）。
public struct TimelineSnapResult: Sendable, Equatable {
    public let snappedTime: Double
    public let matchedTarget: TimelineSnapTarget?

    public var didSnap: Bool {
        matchedTarget != nil
    }

    public init(snappedTime: Double, matchedTarget: TimelineSnapTarget?) {
        self.snappedTime = snappedTime
        self.matchedTarget = matchedTarget
    }
}

/// 片段移動雙邊（入點／出點）磁吸結果。
public struct TimelineClipMoveSnapResult: Sendable, Equatable {
    public enum Edge: String, Sendable, Equatable {
        case leading
        case trailing
    }

    public let snappedInTime: Double
    public let matchedTarget: TimelineSnapTarget?
    public let matchedEdge: Edge?

    public var didSnap: Bool {
        matchedTarget != nil
    }

    public init(
        snappedInTime: Double,
        matchedTarget: TimelineSnapTarget?,
        matchedEdge: Edge?
    ) {
        self.snappedInTime = snappedInTime
        self.matchedTarget = matchedTarget
        self.matchedEdge = matchedEdge
    }
}

/// Screen distances in points. Keep the slider proportional across the full zoom range.
public enum TimelineScale {
    public static let range = 28.0...1200.0

    public static func zoom(at fraction: Double) -> Double {
        range.lowerBound * pow(range.upperBound / range.lowerBound, min(1, max(0, fraction)))
    }

    public static func position(for zoom: Double) -> Double {
        log(min(range.upperBound, max(range.lowerBound, zoom)) / range.lowerBound)
            / log(range.upperBound / range.lowerBound)
    }

    public static func keyframeRadius(at zoom: Double) -> Double {
        6 / max(1, zoom)
    }

    /// Keep the visible playhead stationary. If offscreen, keep the viewport center instead.
    public static func offset(after zoom: Double, from old: Double, origin: Double,
                              width: Double, playhead: Double) -> Double {
        let x = playhead * old - origin
        let pivot = (0...max(0, width)).contains(x) ? x : width / 2
        return max(0, (origin + pivot) * zoom / max(1, old) - pivot)
    }
}

/// 時間軸全域磁吸引擎（純 Swift、無 UI 框架依賴，支援單點磁吸與片段雙邊磁吸）。
public enum TimelineSnapEngine {
    public static let durationRange = 1.0...600.0

    /// Drag in frame increments but preserve exact timing when snapping to existing edits.
    public static func compositionEnd(rawTime: Double, fps: Double, targets: [TimelineSnapTarget],
                                      threshold: Double, keyframeThreshold: Double? = nil) -> Double {
        let result = snap(rawTime: rawTime, targets: targets.filter { $0.kind != .compositionEnd },
                          threshold: threshold, keyframeThreshold: keyframeThreshold, minTime: durationRange.lowerBound, maxTime: durationRange.upperBound)
        if result.didSnap { return result.snappedTime }
        let rate = fps.isFinite && fps > 0 ? fps : 30
        let seconds = (result.snappedTime * rate).rounded() / rate
        return min(durationRange.upperBound, max(durationRange.lowerBound, seconds))
    }

    /// 單時間點磁吸（播放頭、Trim 邊緣、關鍵幀拖曳、迷你時間軸）。
    public static func snap(
        rawTime: Double,
        targets: [TimelineSnapTarget],
        threshold: Double,
        keyframeThreshold: Double? = nil,
        minTime: Double = 0.0,
        maxTime: Double? = nil
    ) -> TimelineSnapResult {
        let lowerBound = minTime.isFinite ? minTime : 0.0
        let upperBound: Double
        if let maxTime, !maxTime.isNaN {
            upperBound = max(lowerBound, maxTime)
        } else {
            upperBound = .infinity
        }

        let safeRaw = rawTime.isFinite ? rawTime : lowerBound
        let clamped = min(max(safeRaw, lowerBound), upperBound)

        guard threshold.isFinite, threshold > 0.0, !targets.isEmpty else {
            return TimelineSnapResult(snappedTime: clamped, matchedTarget: nil)
        }

        let rangeEps = 1e-6
        var bestTarget: TimelineSnapTarget?
        var bestDist = Double.infinity

        for target in targets {
            guard target.time.isFinite else { continue }
            guard target.time >= lowerBound - rangeEps,
                  target.time <= upperBound + rangeEps else {
                continue
            }
            let dist = abs(target.time - clamped)
            let radius = target.kind == .keyframe ? min(threshold, keyframeThreshold ?? threshold) : threshold
            guard dist <= radius else { continue }
            if bestTarget == nil || dist < bestDist {
                bestDist = dist
                bestTarget = target
            }
        }

        if let bestTarget {
            let snapped = min(max(bestTarget.time, lowerBound), upperBound)
            return TimelineSnapResult(snappedTime: snapped, matchedTarget: bestTarget)
        }
        return TimelineSnapResult(snappedTime: clamped, matchedTarget: nil)
    }

    /// 片段長按移動雙邊磁吸：同時比對片段入點（leading）與出點（trailing）至所有候選目標的最短距離。
    public static func snapClipMove(
        rawInTime: Double,
        duration: Double,
        targets: [TimelineSnapTarget],
        threshold: Double,
        keyframeThreshold: Double? = nil,
        minInTime: Double = 0.0
    ) -> TimelineClipMoveSnapResult {
        let lowerBound = minInTime.isFinite ? minInTime : 0.0
        let safeDuration = duration.isFinite ? max(0.0, duration) : 0.0
        let safeRawIn = rawInTime.isFinite ? rawInTime : lowerBound
        let clampedIn = max(lowerBound, safeRawIn)
        let rawOut = clampedIn + safeDuration

        guard threshold.isFinite, threshold > 0.0, !targets.isEmpty else {
            return TimelineClipMoveSnapResult(
                snappedInTime: clampedIn,
                matchedTarget: nil,
                matchedEdge: nil
            )
        }

        let rangeEps = 1e-6
        let tieEps = 1e-9
        var bestTarget: TimelineSnapTarget?
        var bestEdge: TimelineClipMoveSnapResult.Edge?
        var bestCandidateIn = clampedIn
        var bestDist = Double.infinity

        func consider(
            target: TimelineSnapTarget,
            edge: TimelineClipMoveSnapResult.Edge,
            candidateIn: Double,
            dist: Double
        ) {
            let radius = target.kind == .keyframe ? min(threshold, keyframeThreshold ?? threshold) : threshold
            guard dist <= radius else { return }
            let isBetter: Bool
            if bestTarget == nil {
                isBetter = true
            } else if abs(dist - bestDist) <= tieEps {
                isBetter = (edge == .leading && bestEdge == .trailing)
            } else {
                isBetter = dist < bestDist
            }
            if isBetter {
                bestDist = dist
                bestTarget = target
                bestEdge = edge
                bestCandidateIn = candidateIn
            }
        }

        for target in targets {
            guard target.time.isFinite else { continue }

            // 1. 片段前緣（入點 leading）
            if target.time >= lowerBound - rangeEps {
                let leadingDist = abs(target.time - clampedIn)
                consider(
                    target: target,
                    edge: .leading,
                    candidateIn: target.time,
                    dist: leadingDist
                )
            }

            // 2. 片段後緣（出點 trailing -> 反推新入點為 target.time - safeDuration）
            let trailingCandidateIn = target.time - safeDuration
            if trailingCandidateIn >= lowerBound - rangeEps {
                let trailingDist = abs(target.time - rawOut)
                consider(
                    target: target,
                    edge: .trailing,
                    candidateIn: trailingCandidateIn,
                    dist: trailingDist
                )
            }
        }

        if let bestTarget, let bestEdge {
            return TimelineClipMoveSnapResult(
                snappedInTime: max(lowerBound, bestCandidateIn),
                matchedTarget: bestTarget,
                matchedEdge: bestEdge
            )
        }

        return TimelineClipMoveSnapResult(
            snappedInTime: clampedIn,
            matchedTarget: nil,
            matchedEdge: nil
        )
    }
}

extension TimelineSnapEngine {
    /// Retiming uses the original key time and total drag translation. Snapping
    /// must never merge adjacent keys or push a key past the trimmed clip.
    public static func graphKeyframeTime(
        start: Double, translation: Double, width: Double, clip: ClosedRange<Double>,
        previous: Double?, next: Double?, fps: Double, targets: [TimelineSnapTarget]
    ) -> TimelineSnapResult {
        let duration = clip.upperBound - clip.lowerBound
        guard width > 0, duration > 0, clip.contains(start), translation.isFinite else {
            return TimelineSnapResult(snappedTime: start, matchedTarget: nil)
        }
        let frame = 1 / max(fps, 1)
        let lower = max(clip.lowerBound, previous.map { min(start, $0 + frame) } ?? clip.lowerBound)
        let upper = min(clip.upperBound, next.map { max(start, $0 - frame) } ?? clip.upperBound)
        return snap(rawTime: start + translation * duration / width,
                    targets: targets.filter { (lower...upper).contains($0.time) },
                    threshold: 10 * duration / width, minTime: lower, maxTime: upper)
    }
}
