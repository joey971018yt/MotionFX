import Foundation
import EditorCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if canImport(AVFoundation) && canImport(CoreMedia)
@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
#endif

/// 音訊波形包絡與自動節拍偵測分析結果。
public struct AudioAnalysisResult: Sendable, Equatable {
    public let peaks: [Float]
    public let beatMarkers: [BeatMarker]
    public let durationSeconds: Double

    public init(
        peaks: [Float],
        beatMarkers: [BeatMarker],
        durationSeconds: Double
    ) {
        self.peaks = peaks
        self.beatMarkers = beatMarkers
        self.durationSeconds = durationSeconds
    }
}

/// 音訊波形分析錯誤類型。
public enum AudioAnalysisError: Error, Sendable, LocalizedError {
    case noAudioTrack
    case readerCreationFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "素材中找不到音訊軌。"
        case .readerCreationFailed(let reason):
            return "建立音訊讀取器失敗：\(reason)"
        case .cancelled:
            return "音訊分析作業已被取消。"
        }
    }
}

/// 讀取音訊 PCM 樣本並產生正規化波形包絡與能量突變節拍標記。
public enum AudioWaveformAnalyzer {
    /// 標準分析取樣率與視窗步長（約 11.6 ms / 幀）。
    private static let analysisSampleRate: Double = 44_100.0
    private static let analysisHopSize: Int = 512

    #if canImport(AVFoundation) && canImport(CoreMedia)
    /// 以 AVAssetReaderAudioMixOutput 分析音訊檔案，計算波形包絡與自動節拍標記。
    public static func analyze(
        url: URL,
        binCount: Int = 256,
        sensitivity: Double = 0.5,
        minBeatIntervalSeconds: Double = 0.25
    ) async throws -> AudioAnalysisResult {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        if Task.isCancelled {
            throw AudioAnalysisError.cancelled
        }
        guard !audioTracks.isEmpty else {
            throw AudioAnalysisError.noAudioTrack
        }

        let loadedDuration = try await asset.load(.duration)
        if Task.isCancelled {
            throw AudioAnalysisError.cancelled
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw AudioAnalysisError.readerCreationFailed(error.localizedDescription)
        }

        // 由 CoreAudio 自動混音為單聲道 32-bit Float PCM，方便能量與峰值計算。
        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: analysisSampleRate
        ]

        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcmSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AudioAnalysisError.readerCreationFailed("AVAssetReader 無法加入音訊輸出。")
        }
        reader.add(output)

        guard reader.startReading() else {
            let message = reader.error?.localizedDescription ?? "startReading() 回傳 false"
            throw AudioAnalysisError.readerCreationFailed(message)
        }

        var hopPeaks: [Float] = []
        var hopFullEnergies: [Float] = []
        var hopLowEnergies: [Float] = []

        var windowCount = 0
        var windowPeak: Float = 0
        var windowFullEnergySum: Double = 0
        var windowLowEnergySum: Double = 0
        var totalSamples: Int64 = 0

        // 一階低通濾波器（約 200 Hz）以強化鼓聲與低頻節奏辨識。
        let lowPassAlpha: Float = 0.028
        var lowPassState: Float = 0

        var copyBuffer: [Float] = []

        while let sampleBuffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw AudioAnalysisError.cancelled
            }

            guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                continue
            }
            let totalLength = CMBlockBufferGetDataLength(dataBuffer)
            guard totalLength >= MemoryLayout<Float>.size else {
                continue
            }

            let sampleCount = totalLength / MemoryLayout<Float>.size
            var lengthAtOffset = 0
            var totalBytes = 0
            var rawPointer: UnsafeMutablePointer<CChar>?

            let pointerStatus = CMBlockBufferGetDataPointer(
                dataBuffer,
                atOffset: 0,
                lengthAtOffsetOut: &lengthAtOffset,
                totalLengthOut: &totalBytes,
                dataPointerOut: &rawPointer
            )

            if pointerStatus == kCMBlockBufferNoErr,
               lengthAtOffset == totalLength,
               let rawPointer {
                rawPointer.withMemoryRebound(to: Float.self, capacity: sampleCount) { floatPtr in
                    processSamples(
                        UnsafeBufferPointer(start: floatPtr, count: sampleCount),
                        lowPassAlpha: lowPassAlpha,
                        lowPassState: &lowPassState,
                        windowCount: &windowCount,
                        windowPeak: &windowPeak,
                        windowFullEnergySum: &windowFullEnergySum,
                        windowLowEnergySum: &windowLowEnergySum,
                        totalSamples: &totalSamples,
                        hopPeaks: &hopPeaks,
                        hopFullEnergies: &hopFullEnergies,
                        hopLowEnergies: &hopLowEnergies
                    )
                }
            } else {
                if copyBuffer.count < sampleCount {
                    copyBuffer = [Float](repeating: 0, count: sampleCount)
                }
                let byteCount = sampleCount * MemoryLayout<Float>.size
                let copyStatus = copyBuffer.withUnsafeMutableBytes { rawBuf -> OSStatus in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return CMBlockBufferCopyDataBytes(
                        dataBuffer,
                        atOffset: 0,
                        dataLength: byteCount,
                        destination: base
                    )
                }
                if copyStatus == kCMBlockBufferNoErr {
                    copyBuffer.prefix(sampleCount).withUnsafeBufferPointer { slicePtr in
                        processSamples(
                            slicePtr,
                            lowPassAlpha: lowPassAlpha,
                            lowPassState: &lowPassState,
                            windowCount: &windowCount,
                            windowPeak: &windowPeak,
                            windowFullEnergySum: &windowFullEnergySum,
                            windowLowEnergySum: &windowLowEnergySum,
                            totalSamples: &totalSamples,
                            hopPeaks: &hopPeaks,
                            hopFullEnergies: &hopFullEnergies,
                            hopLowEnergies: &hopLowEnergies
                        )
                    }
                }
            }
        }

        if reader.status == .failed {
            let message = reader.error?.localizedDescription ?? "讀取 PCM 樣本失敗"
            throw AudioAnalysisError.readerCreationFailed(message)
        }

        // 將尾端不足一個 hop 的樣本納入最後一幀。
        if windowCount > 0 {
            let invCount = 1.0 / Double(windowCount)
            hopPeaks.append(windowPeak)
            hopFullEnergies.append(Float(sqrt(windowFullEnergySum * invCount)))
            hopLowEnergies.append(Float(sqrt(windowLowEnergySum * invCount)))
        }

        let computedDuration = Double(totalSamples) / analysisSampleRate
        let durationSeconds = loadedDuration.seconds.isFinite && loadedDuration.seconds > 0
            ? loadedDuration.seconds
            : computedDuration
        let hopDuration = Double(analysisHopSize) / analysisSampleRate

        let peaks = computeNormalizedPeaks(from: hopPeaks, binCount: binCount)
        let beats = detectBeatMarkers(
            fullBandEnergies: hopFullEnergies,
            lowBandEnergies: hopLowEnergies,
            hopDurationSeconds: hopDuration,
            sensitivity: sensitivity,
            minBeatIntervalSeconds: minBeatIntervalSeconds
        )

        return AudioAnalysisResult(
            peaks: peaks,
            beatMarkers: beats,
            durationSeconds: durationSeconds
        )
    }

    private static func processSamples(
        _ samples: UnsafeBufferPointer<Float>,
        lowPassAlpha: Float,
        lowPassState: inout Float,
        windowCount: inout Int,
        windowPeak: inout Float,
        windowFullEnergySum: inout Double,
        windowLowEnergySum: inout Double,
        totalSamples: inout Int64,
        hopPeaks: inout [Float],
        hopFullEnergies: inout [Float],
        hopLowEnergies: inout [Float]
    ) {
        let hop = analysisHopSize
        for sample in samples {
            let value = sample.isFinite ? sample : 0
            let absVal = abs(value)
            if absVal > windowPeak {
                windowPeak = absVal
            }
            windowFullEnergySum += Double(value * value)

            lowPassState += lowPassAlpha * (value - lowPassState)
            windowLowEnergySum += Double(lowPassState * lowPassState)

            windowCount += 1
            totalSamples += 1

            if windowCount >= hop {
                let invCount = 1.0 / Double(windowCount)
                hopPeaks.append(windowPeak)
                hopFullEnergies.append(Float(sqrt(windowFullEnergySum * invCount)))
                hopLowEnergies.append(Float(sqrt(windowLowEnergySum * invCount)))
                windowCount = 0
                windowPeak = 0
                windowFullEnergySum = 0
                windowLowEnergySum = 0
            }
        }
    }
    #endif

    // MARK: - 純 Swift DSP 演算法（可供跨平台單元測試）

    /// 將原始峰值或振幅序列重取樣並正規化至 0.0...1.0。
    public static func computeNormalizedPeaks(from amplitudes: [Float], binCount: Int) -> [Float] {
        guard binCount > 0 else { return [] }
        guard !amplitudes.isEmpty else {
            return Array(repeating: 0, count: binCount)
        }

        var bins = [Float](repeating: 0, count: binCount)
        let sourceCount = amplitudes.count

        if sourceCount >= binCount {
            for bin in 0..<binCount {
                let start = (bin * sourceCount) / binCount
                let end = max(start + 1, ((bin + 1) * sourceCount) / binCount)
                var maxAmp: Float = 0
                for idx in start..<min(end, sourceCount) {
                    let v = abs(amplitudes[idx])
                    if v > maxAmp {
                        maxAmp = v
                    }
                }
                bins[bin] = maxAmp
            }
        } else {
            let scale = Float(max(0, sourceCount - 1)) / Float(max(1, binCount - 1))
            for bin in 0..<binCount {
                let pos = Float(bin) * scale
                let lo = Int(pos)
                let hi = min(sourceCount - 1, lo + 1)
                let frac = pos - Float(lo)
                let a = abs(amplitudes[lo])
                let b = abs(amplitudes[hi])
                bins[bin] = a + (b - a) * frac
            }
        }

        guard let maxPeak = bins.max(), maxPeak > 1e-6 else {
            return Array(repeating: 0, count: binCount)
        }

        let invMax = 1.0 / maxPeak
        return bins.map { max(0.0, min(1.0, $0 * invMax)) }
    }

    /// 基於 Onset Flux（半波整流對數能量差分）、自適應門檻與最小間隔抑制進行自動節拍偵測。
    public static func detectBeatMarkers(
        fullBandEnergies: [Float],
        lowBandEnergies: [Float]? = nil,
        hopDurationSeconds: Double,
        sensitivity: Double = 0.5,
        minBeatIntervalSeconds: Double = 0.25
    ) -> [BeatMarker] {
        let count = fullBandEnergies.count
        guard count >= 3, hopDurationSeconds > 0 else { return [] }

        let clampedSensitivity = max(0.0, min(1.0, sensitivity))
        let hasMatchingLow = (lowBandEnergies?.count == count)
        let logCompression: Float = 10.0

        // 1. 計算對數壓縮能量與半波整流 Onset Flux
        var flux = [Float](repeating: 0, count: count)
        var prevFull = log1p(max(0, fullBandEnergies[0]) * logCompression)
        var prevLow: Float = 0
        if hasMatchingLow, let lowBand = lowBandEnergies {
            prevLow = log1p(max(0, lowBand[0]) * logCompression)
        }

        for i in 1..<count {
            let currFull = log1p(max(0, fullBandEnergies[i]) * logCompression)
            let diffFull = max(0, currFull - prevFull)
            prevFull = currFull

            if hasMatchingLow, let lowBand = lowBandEnergies {
                let currLow = log1p(max(0, lowBand[i]) * logCompression)
                let diffLow = max(0, currLow - prevLow)
                prevLow = currLow
                // 低頻權重 0.45 以強化鼓點與重拍突變。
                flux[i] = 0.55 * diffFull + 0.45 * diffLow
            } else {
                flux[i] = diffFull
            }
        }

        // 2. 輕量 3-tap 三角平滑抑制單幀抖動
        var smoothed = [Float](repeating: 0, count: count)
        smoothed[0] = flux[0]
        smoothed[count - 1] = flux[count - 1]
        for i in 1..<(count - 1) {
            smoothed[i] = 0.25 * flux[i - 1] + 0.5 * flux[i] + 0.25 * flux[i + 1]
        }

        // 3. 局部滑動視窗自適應門檻（mean + k * stdDev）
        let halfWindow = max(4, Int((0.35 / hopDurationSeconds).rounded()))
        let stdMultiplier = Float(2.6 - 1.6 * clampedSensitivity)
        let noiseFloor: Float = 0.03
        let minIntervalFrames = max(1, Int((max(0.05, minBeatIntervalSeconds) / hopDurationSeconds).rounded()))

        // 使用前綴和加速視窗平均與標準差計算（O(N)）
        var prefixSum = [Double](repeating: 0, count: count + 1)
        var prefixSqSum = [Double](repeating: 0, count: count + 1)
        for i in 0..<count {
            let v = Double(smoothed[i])
            prefixSum[i + 1] = prefixSum[i] + v
            prefixSqSum[i + 1] = prefixSqSum[i] + v * v
        }

        // 4. 區域峰值選取與最小間隔抑制（間隔內保留能量突變最強者）
        var accepted: [(index: Int, strength: Float)] = []

        for i in 1..<(count - 1) {
            let value = smoothed[i]
            guard value > noiseFloor,
                  value >= smoothed[i - 1],
                  value > smoothed[i + 1] else {
                continue
            }

            let lo = max(0, i - halfWindow)
            let hi = min(count - 1, i + halfWindow)
            let winLen = Double(hi - lo + 1)
            let sum = prefixSum[hi + 1] - prefixSum[lo]
            let sqSum = prefixSqSum[hi + 1] - prefixSqSum[lo]
            let mean = sum / winLen
            let variance = max(0.0, sqSum / winLen - mean * mean)
            let stdDev = sqrt(variance)
            let threshold = max(noiseFloor, Float(mean) + stdMultiplier * Float(stdDev))

            guard value > threshold else { continue }

            if let last = accepted.last, i - last.index < minIntervalFrames {
                if value > last.strength {
                    accepted[accepted.count - 1] = (index: i, strength: value)
                }
            } else {
                accepted.append((index: i, strength: value))
            }
        }

        return accepted.enumerated().map { idx, item in
            let timestamp = RationalTime.fromSeconds(
                Double(item.index) * hopDurationSeconds,
                timescale: RationalTime.defaultTimescale
            )
            return BeatMarker(
                time: timestamp,
                label: "Beat \(idx + 1)",
                isAutoDetected: true,
                colorHex: "#FF453A"
            )
        }
    }
}
