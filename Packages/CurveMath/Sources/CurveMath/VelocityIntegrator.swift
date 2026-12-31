import Foundation

/// 速度曲線控制點（X 為輸出時間秒數，Y 為播放倍率；支援 0x 定格與負值倒放）。
public struct SpeedControlPoint: Codable, Sendable, Equatable, Hashable {
    public var outputTime: Double
    public var speed: Double
    public var outInfluence: Vec2
    public var inInfluence: Vec2

    public init(
        outputTime: Double,
        speed: Double,
        outInfluence: Vec2 = Vec2(x: 0.33, y: 0.0),
        inInfluence: Vec2 = Vec2(x: 0.33, y: 1.0)
    ) {
        self.outputTime = outputTime
        self.speed = speed
        self.outInfluence = outInfluence
        self.inInfluence = inInfluence
    }
}

/// 輸出給解碼器與 RIFE 光流補幀引擎的精確幀採樣請求。
public struct FrameSampleRequest: Sendable, Equatable {
    public let sourceTime: Double
    public let sourceFrameIndex0: Int
    public let sourceFrameIndex1: Int
    /// 精確小數位置 t ∈ [0.0, 1.0)，直接提供給 RIFE 進行任意時間戳插補。
    public let fractionT: Float
    /// 當下瞬時播放倍率（可連動動態模糊採樣強度）。
    public let instantSpeed: Double

    public init(
        sourceTime: Double,
        sourceFrameIndex0: Int,
        sourceFrameIndex1: Int,
        fractionT: Float,
        instantSpeed: Double
    ) {
        self.sourceTime = sourceTime
        self.sourceFrameIndex0 = sourceFrameIndex0
        self.sourceFrameIndex1 = sourceFrameIndex1
        self.fractionT = fractionT
        self.instantSpeed = instantSpeed
    }
}

/// Speed Ramp 速度曲線數值積分器。
/// 預建每段 128 點 Composite Simpson 累積積分查找表（Prefix-Sum LUT），
/// 執行期查表僅需 O(log N)，確保 120Hz 預覽零開銷與積分誤差 ≤ 1e-4 秒。
public struct VelocityIntegrator: Sendable, Equatable {
    public enum InterpolationSpace: Sendable {
        case speed, logarithmic, professionalGraph
    }

    public let initialSourceTime: Double
    public let controlPoints: [SpeedControlPoint]

    private let sampleTimes: [Double]
    private let sampleSpeeds: [Double]
    private let cumulativeSourceTimes: [Double]

    public init(
        controlPoints: [SpeedControlPoint],
        initialSourceTime: Double = 0.0,
        samplesPerSegment: Int = 128,
        space: InterpolationSpace = .speed
    ) {
        let sorted = controlPoints.sorted { $0.outputTime < $1.outputTime }
        self.initialSourceTime = initialSourceTime
        self.controlPoints = sorted

        guard sorted.count >= 2 else {
            let t0 = sorted.first?.outputTime ?? 0.0
            let s0 = sorted.first?.speed ?? 1.0
            self.sampleTimes = [t0]
            self.sampleSpeeds = [s0]
            self.cumulativeSourceTimes = [initialSourceTime]
            return
        }

        // Composite Simpson 需要偶數子區間數
        let evenSamples = max(2, samplesPerSegment % 2 == 0 ? samplesPerSegment : samplesPerSegment + 1)
        var times: [Double] = []
        var speeds: [Double] = []
        var integrals: [Double] = []

        times.reserveCapacity((sorted.count - 1) * evenSamples + 1)
        speeds.reserveCapacity((sorted.count - 1) * evenSamples + 1)
        integrals.reserveCapacity((sorted.count - 1) * evenSamples + 1)

        var accumulated = initialSourceTime

        for seg in 0..<(sorted.count - 1) {
            let k0 = sorted[seg]
            let k1 = sorted[seg + 1]
            let dt = k1.outputTime - k0.outputTime
            if dt <= 1e-9 {
                continue
            }
            let dv = k1.speed - k0.speed
            let curve = CubicBezierCurve.fromInfluences(
                outInfluence: k0.outInfluence,
                inInfluence: k1.inInfluence
            )

            // Ease in display space, then integrate physical speed (never log speed).
            let useLog = space == .logarithmic && k0.speed > 0 && k1.speed > 0
            let logRatio = useLog ? log(k1.speed / k0.speed) : 0
            // Below 1× the professional axis is already linear, including holds and reverse.
            let useGraph = space == .professionalGraph && max(k0.speed, k1.speed) > 1
            let y0 = useGraph ? SpeedScale.proPosition(k0.speed) : 0
            let y1 = useGraph ? SpeedScale.proPosition(k1.speed) : 0
            func rate(_ x: Double) -> Double {
                if x == 0 || dv == 0 { return k0.speed }
                if x == 1 { return k1.speed }
                let t = curve.evaluate(atX: x)
                if useGraph { return SpeedScale.proSpeed(y0 + (y1 - y0) * t) }
                return useLog ? k0.speed * exp(logRatio * t) : k0.speed + dv * t
            }

            let h = dt / Double(evenSamples)
            if times.isEmpty {
                times.append(k0.outputTime)
                speeds.append(k0.speed)
                integrals.append(accumulated)
            }

            // 每個子區間 [tA, tB] 以三點 Simpson 積分累加至 LUT，兼顧精度與 O(log N) 隨機查表
            for i in 0..<evenSamples {
                let xA = Double(i) / Double(evenSamples)
                let xM = (Double(i) + 0.5) / Double(evenSamples)
                let xB = Double(i + 1) / Double(evenSamples)

                let rA = rate(xA)
                let rM = rate(xM)
                let rB = rate(xB)

                accumulated += (h / 6.0) * (rA + 4.0 * rM + rB)
                times.append(k0.outputTime + xB * dt)
                speeds.append(rB)
                integrals.append(accumulated)
            }
        }

        if times.isEmpty {
            times = [sorted[0].outputTime]
            speeds = [sorted[0].speed]
            integrals = [initialSourceTime]
        }

        self.sampleTimes = times
        self.sampleSpeeds = speeds
        self.cumulativeSourceTimes = integrals
    }

    /// 計算指定輸出時間下的瞬時速度倍率。
    public func instantSpeed(atOutputTime outputTime: Double) -> Double {
        guard let firstTime = sampleTimes.first, let lastTime = sampleTimes.last else {
            return 1.0
        }
        if outputTime <= firstTime { return sampleSpeeds[0] }
        if outputTime >= lastTime { return sampleSpeeds[sampleSpeeds.count - 1] }

        let idx = upperBoundIndex(for: outputTime)
        let t0 = sampleTimes[idx - 1]
        let t1 = sampleTimes[idx]
        let frac = (outputTime - t0) / max(t1 - t0, 1e-12)
        return sampleSpeeds[idx - 1].lerp(to: sampleSpeeds[idx], t: frac)
    }

    /// 計算指定輸出時間對應的來源影片時間（尚未夾限於素材長度）。
    public func rawSourceTime(atOutputTime outputTime: Double) -> Double {
        guard let firstTime = sampleTimes.first, let lastTime = sampleTimes.last else {
            return initialSourceTime + outputTime
        }
        if outputTime <= firstTime {
            return cumulativeSourceTimes[0] + (outputTime - firstTime) * sampleSpeeds[0]
        }
        if outputTime >= lastTime {
            let lastSpeed = sampleSpeeds[sampleSpeeds.count - 1]
            return cumulativeSourceTimes[cumulativeSourceTimes.count - 1] + (outputTime - lastTime) * lastSpeed
        }

        let idx = upperBoundIndex(for: outputTime)
        let t0 = sampleTimes[idx - 1]
        let t1 = sampleTimes[idx]
        let dt = outputTime - t0
        let segDT = max(t1 - t0, 1e-12)
        let s0 = sampleSpeeds[idx - 1]
        let s1 = sampleSpeeds[idx]
        let sAtT = s0 + (s1 - s0) * (dt / segDT)
        // 梯形局部細化積分，誤差低於 O(h^2)
        return cumulativeSourceTimes[idx - 1] + 0.5 * (s0 + sAtT) * dt
    }

    /// 計算夾限於 [0, sourceDuration] 的來源時間。
    public func sourceTime(atOutputTime outputTime: Double, clampedTo sourceDuration: Double? = nil) -> Double {
        let raw = rawSourceTime(atOutputTime: outputTime)
        guard let duration = sourceDuration else {
            return raw
        }
        return raw.clamped(to: 0.0...max(0.0, duration))
    }

    /// 輸出給解碼器與 RIFE 的 FrameSampleRequest。
    public func sampleRequest(
        atOutputTime outputTime: Double,
        sourceFPS: Double,
        sourceDuration: Double
    ) -> FrameSampleRequest {
        let safeFPS = max(sourceFPS, 1e-3)
        let safeDuration = max(sourceDuration, 0.0)
        let totalFrames = max(1, Int(ceil(safeDuration * safeFPS)))
        let maxIndex = totalFrames - 1

        let srcTime = sourceTime(atOutputTime: outputTime, clampedTo: safeDuration)
        let exactFrame = (srcTime * safeFPS).clamped(to: 0.0...Double(maxIndex))
        let index0 = min(Int(floor(exactFrame)), maxIndex)
        let index1 = min(index0 + 1, maxIndex)
        let fraction = Float((exactFrame - Double(index0)).clamped(to: 0.0...1.0))

        return FrameSampleRequest(
            sourceTime: srcTime,
            sourceFrameIndex0: index0,
            sourceFrameIndex1: index1,
            fractionT: index0 == index1 ? 0.0 : fraction,
            instantSpeed: instantSpeed(atOutputTime: outputTime)
        )
    }

    private func upperBoundIndex(for time: Double) -> Int {
        var lo = 0
        var hi = sampleTimes.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if sampleTimes[mid] < time {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return max(1, lo)
    }
}

public extension VelocityIntegrator {
    /// Signed playback within a trimmed source. Each turn starts from the frame
    /// actually reached, discarding any travel beyond the previous boundary.
    struct BoundedPlayback: Sendable {
        public let ramp: VelocityIntegrator
        private let output: ClosedRange<Double>
        private let source: ClosedRange<Double>
        private let offsets: [(time: Double, value: Double)]

        public init(ramp: VelocityIntegrator, output: ClosedRange<Double>, source: ClosedRange<Double>) {
            self.ramp = ramp
            self.output = output
            self.source = source

            let start = output.lowerBound
            var previousTime = start
            var previousSpeed = 0.0
            var changes: [(time: Double, value: Double)] = []
            let rawStart = ramp.rawSourceTime(atOutputTime: start)
            var offset = source.lowerBound - rawStart

            func visit(_ time: Double, _ speed: Double) {
                if changes.isEmpty && speed != 0 {
                    // Leading holds use the edge chosen by the first nonzero speed.
                    let anchor = speed < 0 ? source.upperBound : source.lowerBound
                    offset = anchor - rawStart
                    changes.append((start, offset))
                } else if speed != 0 && (previousSpeed == 0 || speed.sign != previousSpeed.sign) {
                    // The speed LUT is linear between adjacent samples.
                    let fraction = previousSpeed / (previousSpeed - speed)
                    let turn = previousTime + (time - previousTime) * fraction
                    let raw = ramp.rawSourceTime(atOutputTime: turn)
                    let position = raw + offset
                    if !source.contains(position) {
                        offset = position.clamped(to: source) - raw
                        changes.append((turn, offset))
                    }
                }
                previousTime = time
                previousSpeed = speed
            }

            visit(start, ramp.instantSpeed(atOutputTime: start))
            for i in ramp.sampleTimes.indices {
                let t = ramp.sampleTimes[i]
                if t >= output.upperBound { break }
                if t > start { visit(t, ramp.sampleSpeeds[i]) }
            }
            visit(output.upperBound, ramp.instantSpeed(atOutputTime: output.upperBound))
            offsets = changes.isEmpty ? [(start, offset)] : changes
        }

        public func sourceTime(at time: Double) -> Double {
            let t = time.clamped(to: output)
            var lo = 0, hi = offsets.count
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if offsets[mid].time <= t { lo = mid } else { hi = mid }
            }
            return (ramp.rawSourceTime(atOutputTime: t) + offsets[lo].value).clamped(to: source)
        }
    }
}
