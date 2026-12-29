import Foundation
import CurveMath
import EditorCore

#if canImport(SwiftUI)
import SwiftUI

/// 曲線變速編輯器：串接 `VelocityIntegrator`，顯示真實 `beatMarkers`、`waveformPeaks` 與積分取樣結果，並接通真實預烘焙狀態與錯誤。
@MainActor
public struct VelocityEditorView: View {
    private struct SpeedPreset: Identifiable, Sendable {
        let id: String
        let label: String
        let value: Double
    }

    private static let speedPresets: [SpeedPreset] = [
        SpeedPreset(id: "freeze", label: "定格 0x", value: 0.0),
        SpeedPreset(id: "slow", label: "0.25x", value: 0.25),
        SpeedPreset(id: "normal", label: "1x", value: 1.0),
        SpeedPreset(id: "fast", label: "4x", value: 4.0),
        SpeedPreset(id: "reverse", label: "倒放 -1x", value: -1.0)
    ]

    @Bindable private var store: EditorStore
    @State private var selectedPointID: UUID?
    @State private var isDraggingSpeedPoint: Bool = false

    public init(store: EditorStore) {
        self.store = store
    }

    private var currentLayer: Layer? { store.selectedLayer }

    private var activeTrack: TimeRemapTrack {
        guard let layer = currentLayer else {
            return TimeRemapTrack(mode: .speedRamp)
        }
        if let existing = layer.timeRemap, !existing.speedPoints.isEmpty {
            return existing
        }
        let t0 = layer.inPoint
        let tMid = RationalTime.fromSeconds((layer.inPoint.seconds + layer.outPoint.seconds) * 0.5)
        let t1 = layer.outPoint
        return TimeRemapTrack(
            mode: layer.timeRemap?.mode ?? .speedRamp,
            speedPoints: [
                SpeedPoint(outputTime: t0, speed: 1.0),
                SpeedPoint(outputTime: tMid, speed: 3.0),
                SpeedPoint(outputTime: t1, speed: 0.5)
            ],
            sourceTimeKeyframes: layer.timeRemap?.sourceTimeKeyframes ?? AnimatableProperty(
                staticValue: 0.0,
                keyframes: [
                    Keyframe(time: t0, value: 0.0),
                    Keyframe(time: t1, value: max(0.5, t1.seconds - t0.seconds))
                ]
            )
        )
    }

    private func sourceDurationSeconds(for layer: Layer) -> Double {
        if case let .video(_, srcDur) = layer.payload, srcDur.seconds > 0.05 {
            return srcDur.seconds
        }
        return max(0.1, layer.outPoint.seconds - layer.inPoint.seconds)
    }

    private var integrator: VelocityIntegrator {
        let cps = activeTrack.speedPoints.map {
            SpeedControlPoint(
                outputTime: $0.outputTime.seconds,
                speed: $0.speed,
                outInfluence: $0.outInfluence,
                inInfluence: $0.inInfluence
            )
        }
        return VelocityIntegrator(controlPoints: cps, initialSourceTime: 0.0, samplesPerSegment: 64)
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 12) {
                headerBar

                if let layer = currentLayer {
                    modePicker(layer: layer)
                    curveCanvas(layer: layer)
                    sampleReadoutBar(layer: layer)
                    quickSpeedCapsules(layer: layer)
                    Divider().overlay(Color.white.opacity(0.08))
                    interpolationControls(layer: layer)
                } else {
                    emptyState
                }
            }
            .padding(14)
        }
        .scrollDisabled(isDraggingSpeedPoint)
        .background(Color(red: 0.08, green: 0.08, blue: 0.10))
        .foregroundStyle(Color.white)
    }

    // MARK: - 頂部列

    private var headerBar: some View {
        HStack(spacing: 8) {
            if store.activeSheet == .velocityEditor {
                if let layer = currentLayer {
                    Label(layer.name, systemImage: "gauge.with.dots.needle.67percent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                }
            } else {
                Label("曲線變速編輯器", systemImage: "gauge.with.dots.needle.67percent")
                    .font(.headline)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let layer = currentLayer {
                let sample = integrator.sampleRequest(
                    atOutputTime: store.playheadTime.seconds,
                    sourceFPS: store.activeComposition.fps,
                    sourceDuration: sourceDurationSeconds(for: layer)
                )
                Text(String(format: "%.2fx  src %.2fs", sample.instantSpeed, sample.sourceTime))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.mint)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.mint.opacity(0.14), in: Capsule())
            }
        }
    }

    private func modePicker(layer: Layer) -> some View {
        HStack {
            Picker("變速模式", selection: Binding(
                get: { activeTrack.mode == .keyframeMap ? TimeRemapMode.keyframeMap : TimeRemapMode.speedRamp },
                set: { newMode in
                    var track = activeTrack
                    track.mode = newMode
                    store.updateTimeRemap(layerID: layer.id, track: track)
                }
            )) {
                Text("Speed Ramp").tag(TimeRemapMode.speedRamp)
                Text("Time Remap").tag(TimeRemapMode.keyframeMap)
            }
            .pickerStyle(.segmented)

            Button {
                addPointAtPlayhead(layer: layer)
            } label: {
                Image(systemName: "plus.diamond.fill")
                    .font(.system(size: 14))
                    .padding(6)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .help("在播放頭新增控制點")
        }
    }

    // MARK: - 波形 + 真實節拍標記 + 變速曲線畫布

    private func curveCanvas(layer: Layer) -> some View {
        let startSec = layer.inPoint.seconds
        let endSec = max(startSec + 0.1, layer.outPoint.seconds)
        let span = max(0.1, endSec - startSec)
        let srcDuration = sourceDurationSeconds(for: layer)
        let minSpeed = -1.5
        let maxSpeed = 4.5
        let speedSpan = maxSpeed - minSpeed
        let currentTrack = activeTrack
        let activeIntegrator = integrator
        let beatsInClip = store.project.beatMarkers.filter {
            $0.time.seconds >= startSec && $0.time.seconds <= endSec
        }

        return GeometryReader { geo in
            let inset: CGFloat = 20
            let rect = CGRect(
                x: inset,
                y: inset,
                width: max(40, geo.size.width - inset * 2),
                height: max(40, geo.size.height - inset * 2)
            )

            let pointFor: (Double, Double) -> CGPoint = { time, value in
                let nx = (time - startSec) / span
                let ny: Double
                if currentTrack.mode == .speedRamp {
                    ny = (value - minSpeed) / speedSpan
                } else {
                    ny = value / max(0.1, srcDuration)
                }
                return CGPoint(
                    x: rect.minX + CGFloat(nx.clamped(to: 0.0...1.0)) * rect.width,
                    y: rect.maxY - CGFloat(ny.clamped(to: 0.0...1.0)) * rect.height
                )
            }

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black.opacity(0.46))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12), lineWidth: 1))

                Canvas { context, _ in
                    // 底層真實音訊波形（由 AudioWaveformAnalyzer 分析寫入）
                    if !store.waveformPeaks.isEmpty {
                        let count = store.waveformPeaks.count
                        let step = rect.width / CGFloat(max(1, count))
                        let baseY = rect.maxY
                        for i in 0..<count {
                            let amp = CGFloat(max(0.02, min(1.0, Double(store.waveformPeaks[i]))))
                            let h = amp * rect.height * 0.42
                            let barRect = CGRect(
                                x: rect.minX + CGFloat(i) * step,
                                y: baseY - h,
                                width: max(1.2, step * 0.7),
                                height: h
                            )
                            context.fill(Path(barRect), with: .color(Color.teal.opacity(0.24)))
                        }
                    }

                    // 1x、0x、4x 速度參考線
                    if currentTrack.mode == .speedRamp {
                        for (spd, label, opacity) in [(0.0, "0x", 0.3), (1.0, "1x", 0.42), (4.0, "4x", 0.18)] {
                            let y = pointFor(startSec, spd).y
                            var line = Path()
                            line.move(to: CGPoint(x: rect.minX, y: y))
                            line.addLine(to: CGPoint(x: rect.maxX, y: y))
                            context.stroke(line, with: .color(Color.white.opacity(opacity)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            context.draw(
                                Text(label).font(.system(size: 9, design: .monospaced)).foregroundColor(Color.white.opacity(0.55)),
                                at: CGPoint(x: rect.minX + 12, y: y - 7)
                            )
                        }
                    }

                    // 真實節拍標記線（自動偵測為紅色、手動標記為黃色）
                    for beat in beatsInClip {
                        let bx = pointFor(beat.time.seconds, 0).x
                        let color = beat.isAutoDetected ? Color.red : Color.yellow
                        var line = Path()
                        line.move(to: CGPoint(x: bx, y: rect.minY))
                        line.addLine(to: CGPoint(x: bx, y: rect.maxY))
                        context.stroke(line, with: .color(color.opacity(0.62)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                        let markerRect = CGRect(x: bx - 2.5, y: rect.minY - 2, width: 5, height: 5)
                        context.fill(Path(ellipseIn: markerRect), with: .color(color))
                    }

                    // 播放頭位置線
                    let px = pointFor(store.playheadTime.seconds, 0).x
                    var playLine = Path()
                    playLine.move(to: CGPoint(x: px, y: rect.minY))
                    playLine.addLine(to: CGPoint(x: px, y: rect.maxY))
                    context.stroke(playLine, with: .color(Color.white.opacity(0.75)), lineWidth: 1.2)

                    // 主曲線繪製（VelocityIntegrator Simpson 積分 / 即時速度取樣）
                    let sampleCount = 96
                    var path = Path()
                    var fill = Path()
                    let baselineY = currentTrack.mode == .speedRamp ? pointFor(startSec, 0.0).y : rect.maxY
                    let hasCustomTimeKeyframes = !currentTrack.sourceTimeKeyframes.keyframes.isEmpty

                    for i in 0...sampleCount {
                        let frac = Double(i) / Double(sampleCount)
                        let t = startSec + frac * span
                        let yVal: Double
                        if currentTrack.mode == .speedRamp {
                            yVal = activeIntegrator.instantSpeed(atOutputTime: t)
                        } else if hasCustomTimeKeyframes {
                            yVal = currentTrack.sourceTimeKeyframes.evaluate(at: .fromSeconds(t)).clamped(to: 0.0...srcDuration)
                        } else {
                            yVal = activeIntegrator.sourceTime(atOutputTime: t, clampedTo: srcDuration)
                        }
                        let pt = pointFor(t, yVal)
                        if i == 0 {
                            path.move(to: pt)
                            fill.move(to: CGPoint(x: pt.x, y: baselineY))
                            fill.addLine(to: pt)
                        } else {
                            path.addLine(to: pt)
                            fill.addLine(to: pt)
                        }
                    }
                    fill.addLine(to: CGPoint(x: rect.maxX, y: baselineY))
                    fill.closeSubpath()

                    let curveColor: Color = currentTrack.mode == .speedRamp ? .mint : .purple
                    context.fill(fill, with: .color(curveColor.opacity(0.18)))
                    context.stroke(path, with: .color(curveColor), lineWidth: 2.5)
                }

                if store.waveformPeaks.isEmpty {
                    Text("尚未分析音軌波形（匯入音訊後顯示真實波形）")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.35))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 6)
                        .allowsHitTesting(false)
                }

                // 可拖曳的速度控制點
                if currentTrack.mode == .speedRamp {
                    ForEach(currentTrack.speedPoints) { point in
                        let isSelected = selectedPointID == point.id
                        let ptPos = pointFor(point.outputTime.seconds, point.speed)
                        Circle()
                            .fill(isSelected ? Color.yellow : Color.mint)
                            .frame(width: isSelected ? 18 : 14, height: isSelected ? 18 : 14)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .shadow(color: Color.mint.opacity(0.5), radius: isSelected ? 6 : 2)
                            .padding(8)
                            .contentShape(Circle())
                            .position(ptPos)
                            .onTapGesture { selectedPointID = point.id }
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { gesture in
                                        isDraggingSpeedPoint = true
                                        selectedPointID = point.id
                                        let nx = Double((gesture.location.x - rect.minX) / max(1, rect.width)).clamped(to: 0.0...1.0)
                                        let ny = Double((rect.maxY - gesture.location.y) / max(1, rect.height)).clamped(to: 0.0...1.0)
                                        var nextTime = startSec + nx * span
                                        // 真實節拍標記磁吸
                                        if let beat = beatsInClip.min(by: { abs($0.time.seconds - nextTime) < abs($1.time.seconds - nextTime) }),
                                           abs(beat.time.seconds - nextTime) <= span * 0.025 {
                                            nextTime = beat.time.seconds
                                        }
                                        let nextSpeed = (minSpeed + ny * speedSpan).clamped(to: -2.0...10.0)
                                        var updated = activeTrack
                                        if let idx = updated.speedPoints.firstIndex(where: { $0.id == point.id }) {
                                            updated.speedPoints[idx].outputTime = .fromSeconds(nextTime)
                                            updated.speedPoints[idx].speed = nextSpeed
                                            updated.speedPoints.sort { $0.outputTime < $1.outputTime }
                                            store.updateTimeRemap(layerID: layer.id, track: updated)
                                        }
                                    }
                                    .onEnded { _ in
                                        isDraggingSpeedPoint = false
                                    }
                            )
                    }
                }
            }
        }
        .frame(minHeight: 200, idealHeight: 230, maxHeight: 280)
    }

    // MARK: - 真實 VelocityIntegrator 取樣與節拍統計列

    private func sampleReadoutBar(layer: Layer) -> some View {
        let srcDuration = sourceDurationSeconds(for: layer)
        let sample = integrator.sampleRequest(
            atOutputTime: store.playheadTime.seconds,
            sourceFPS: store.activeComposition.fps,
            sourceDuration: srcDuration
        )
        let beatsInClip = store.project.beatMarkers.filter {
            $0.time.seconds >= layer.inPoint.seconds && $0.time.seconds <= layer.outPoint.seconds
        }

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                metricChip(label: "瞬時", value: String(format: "%.2fx", sample.instantSpeed), color: Color.mint)
                metricChip(label: "影格", value: "F\(sample.sourceFrameIndex0)→F\(sample.sourceFrameIndex1)", color: Color.cyan)
                metricChip(label: "小數 t", value: String(format: "%.3f", sample.fractionT), color: Color.white)
                Label("\(beatsInClip.count) 節拍", systemImage: "bookmark.fill")
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                    .foregroundStyle(beatsInClip.isEmpty ? Color.secondary : Color.red)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func metricChip(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    // MARK: - 快捷倍率膠囊

    private func quickSpeedCapsules(layer: Layer) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.speedPresets) { preset in
                    Button {
                        applySpeedPreset(preset.value, to: layer)
                    } label: {
                        Text(preset.label)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.09), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 插值引擎、切鏡靈敏度與真實預烘焙進度

    private func interpolationControls(layer: Layer) -> some View {
        let cfg = layer.frameInterpolation
        let progress = store.bakeProgressByLayer[layer.id]
        let bakeError = store.bakeErrorByLayer[layer.id]
        let cacheKey = cfg.prebakeCacheKey
        let isBaked = (cacheKey != nil)

        return VStack(spacing: 10) {
            HStack {
                Text("插值引擎")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("插值引擎", selection: Binding(
                    get: { cfg.mode },
                    set: { newMode in
                        var next = cfg
                        next.mode = newMode
                        store.updateInterpolation(layerID: layer.id, config: next)
                    }
                )) {
                    Text("無插補").tag(FrameInterpolationMode.nearest)
                    Text("影格混合").tag(FrameInterpolationMode.frameBlend)
                    Text("RIFE AI 補幀").tag(FrameInterpolationMode.rife)
                    Text("MetalFX 2x").tag(FrameInterpolationMode.metalFX2x)
                }
                .pickerStyle(.menu)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("切鏡偵測靈敏度")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                    Text(String(format: "%.2f", cfg.sceneCutThreshold))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.orange)
                }
                Slider(
                    value: Binding(
                        get: { cfg.sceneCutThreshold },
                        set: { newValue in
                            var next = cfg
                            next.sceneCutThreshold = newValue
                            store.updateInterpolation(layerID: layer.id, config: next)
                        }
                    ),
                    in: 0.05...0.95
                )
                .tint(Color.orange)
            }

            HStack(spacing: 10) {
                Button {
                    store.triggerPrebake(layerID: layer.id)
                } label: {
                    Label(isBaked ? "重新預烘焙此片段" : "預烘焙此片段", systemImage: "flame.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isBaked ? Color.green : Color.accentColor)
                .controlSize(.regular)

                if let cacheKey {
                    Label("#\(cacheKey.prefix(6))", systemImage: "checkmark.circle.fill")
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(Color.green)
                }
            }

            if let prog = progress, prog > 0 && prog < 1.0 {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: prog)
                        .tint(Color.green)
                    Text(String(format: "正在預烘焙光流補幀… %.0f%%", prog * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.green)
                }
            }

            if let bakeError {
                Label(bakeError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "film.stack")
                .font(.largeTitle)
                .foregroundStyle(Color.secondary)
            Text("請先在時間軸選取影片圖層")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    // MARK: - 輔助操作

    private func applySpeedPreset(_ speed: Double, to layer: Layer) {
        var track = activeTrack
        track.mode = .speedRamp
        if let selectedID = selectedPointID,
           let idx = track.speedPoints.firstIndex(where: { $0.id == selectedID }) {
            track.speedPoints[idx].speed = speed
        } else {
            let playhead = store.playheadTime
            if let idx = track.speedPoints.firstIndex(where: { abs($0.outputTime.seconds - playhead.seconds) < 0.08 }) {
                track.speedPoints[idx].speed = speed
                selectedPointID = track.speedPoints[idx].id
            } else {
                let newPoint = SpeedPoint(outputTime: playhead, speed: speed)
                track.speedPoints.append(newPoint)
                track.speedPoints.sort { $0.outputTime < $1.outputTime }
                selectedPointID = newPoint.id
            }
        }
        store.updateTimeRemap(layerID: layer.id, track: track)
    }

    private func addPointAtPlayhead(layer: Layer) {
        var track = activeTrack
        let t = store.playheadTime
        let spd = integrator.instantSpeed(atOutputTime: t.seconds).clamped(to: -2.0...10.0)
        let newPoint = SpeedPoint(outputTime: t, speed: spd)
        track.speedPoints.append(newPoint)
        track.speedPoints.sort { $0.outputTime < $1.outputTime }
        selectedPointID = newPoint.id
        store.updateTimeRemap(layerID: layer.id, track: track)
    }
}
#endif
