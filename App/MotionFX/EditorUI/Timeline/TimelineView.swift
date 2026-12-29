import Foundation
import CurveMath
import EditorCore

#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 多軌時間軸視圖：支援時間尺規、節拍標記點與磁吸、播放頭拖曳、關鍵幀菱形、RIFE 烘焙快取綠條與音訊波形。
@MainActor
public struct TimelineView: View {
    @Bindable private var store: EditorStore

    @State private var pixelsPerSecond: CGFloat = 96
    @State private var snapToBeats: Bool = true
    @State private var lastSnappedBeatID: UUID?
    @State private var draggingLayerID: UUID?
    @State private var dragOriginInPoint: Double = 0
    @State private var dragOriginOutPoint: Double = 0
    @State private var dragOriginStartTime: Double = 0
    @State private var dragRowOffset: CGFloat = 0
    @State private var lastDragSnapTarget: Double?

    private let headerWidth: CGFloat = 112
    private let rulerHeight: CGFloat = 28
    private let trackHeight: CGFloat = 44
    private let waveformHeight: CGFloat = 44

    public init(store: EditorStore) {
        self.store = store
    }

    private var compositionDuration: Double {
        max(1.0, store.activeComposition.duration.seconds)
    }

    private var contentWidth: CGFloat {
        max(420, CGFloat(compositionDuration) * pixelsPerSecond + 64)
    }

    private var sortedBeats: [BeatMarker] {
        store.project.beatMarkers.sorted { $0.time < $1.time }
    }

    public var body: some View {
        VStack(spacing: 0) {
            timelineToolbar
            Divider().overlay(Color.white.opacity(0.08))
            timelineBody
        }
        .background(Color(red: 0.08, green: 0.08, blue: 0.10))
        .foregroundStyle(.white)
    }

    // MARK: - 頂部工具列

    private var timelineToolbar: some View {
        HStack(spacing: 10) {
            // 播放控制
            HStack(spacing: 6) {
                Button {
                    let frameStep = 1.0 / max(1.0, store.activeComposition.fps)
                    store.seek(to: .fromSeconds(max(0, store.playheadTime.seconds - frameStep)))
                } label: {
                    Image(systemName: "backward.frame.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .accessibilityLabel("上一幀")

                Button {
                    store.togglePlay()
                } label: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 28, height: 26)
                        .background(Color.accentColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
                }
                .accessibilityLabel(store.isPlaying ? "暫停" : "播放")

                Button {
                    let frameStep = 1.0 / max(1.0, store.activeComposition.fps)
                    store.seek(to: .fromSeconds(min(compositionDuration, store.playheadTime.seconds + frameStep)))
                } label: {
                    Image(systemName: "forward.frame.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .accessibilityLabel("下一幀")
            }
            .buttonStyle(.plain)

            // 時間碼
            Text("\(formatTimecode(store.playheadTime.seconds)) / \(formatTimecode(compositionDuration))")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            // 中間欄位：點擊選取素材後顯示快速動作選單（避免與長按拖曳衝突）
            if let selected = store.selectedLayer {
                selectedLayerQuickActionsBar(for: selected)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 8)
            }

            // 編輯操作
            HStack(spacing: 8) {
                Button {
                    store.splitSelectedLayer()
                } label: {
                    Label("分割", systemImage: "scissors")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 13))
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(store.selectedLayer == nil)
                .help("分割選取圖層 (Cmd+Shift+D)")

                Button(role: .destructive) {
                    store.deleteSelectedLayer()
                } label: {
                    Label("刪除片段", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 12))
                        .foregroundStyle(store.selectedLayer == nil ? Color.secondary : Color.red)
                        .frame(width: 26, height: 26)
                        .background(Color.red.opacity(store.selectedLayer == nil ? 0.05 : 0.14), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(store.selectedLayer == nil)
                .help("刪除所選素材片段 (Cmd+Delete)")

                Button {
                    store.addBeatMarkerAtPlayhead()
                } label: {
                    Label("節拍標記", systemImage: "bookmark.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .frame(width: 26, height: 26)
                        .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("在播放頭新增節拍標記 (M)")

                Toggle(isOn: $snapToBeats) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .toggleStyle(.button)
                .tint(snapToBeats ? .cyan : .gray)
                .controlSize(.small)
                .help("節拍磁吸")
            }

            Divider()
                .frame(height: 16)
                .overlay(Color.white.opacity(0.14))

            // 縮放控制
            HStack(spacing: 4) {
                Button {
                    pixelsPerSecond = max(28, pixelsPerSecond * 0.8)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)

                Slider(value: $pixelsPerSecond, in: 28...260)
                    .frame(width: 72)
                    .controlSize(.mini)

                Button {
                    pixelsPerSecond = min(260, pixelsPerSecond * 1.25)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.03))
    }

    // MARK: - 主軌道區

    private var timelineBody: some View {
        HStack(spacing: 0) {
            // 左側固定圖層標頭欄
            VStack(spacing: 0) {
                HStack {
                    Text("圖層")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(store.activeComposition.layers.count)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .frame(height: rulerHeight)
                .background(Color.black.opacity(0.28))

                Divider().overlay(Color.white.opacity(0.08))

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(store.activeComposition.layers) { layer in
                            layerHeaderCell(layer)
                            Divider().overlay(Color.white.opacity(0.06))
                        }
                        waveformHeaderCell
                    }
                }
            }
            .frame(width: headerWidth)
            .background(Color(red: 0.10, green: 0.10, blue: 0.12))

            Divider().overlay(Color.white.opacity(0.12))

            // 右側可水平捲動時間軸區域
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        TimelineRulerView(
                            duration: compositionDuration,
                            pixelsPerSecond: pixelsPerSecond,
                            beats: sortedBeats,
                            height: rulerHeight
                        )
                        .frame(width: contentWidth, height: rulerHeight)
                        .contentShape(Rectangle())
                        .gesture(scrubGesture)

                        Divider().overlay(Color.white.opacity(0.10))

                        ForEach(store.activeComposition.layers) { layer in
                            let isDragging = (draggingLayerID == layer.id)
                            TimelineTrackRowView(
                                layer: layer,
                                isSelected: store.selectedLayerID == layer.id,
                                isDragging: isDragging,
                                dragVerticalOffset: isDragging ? dragRowOffset : 0,
                                draggingTimeLabel: isDragging
                                    ? "\(formatTimecode(layer.inPoint.seconds)) – \(formatTimecode(layer.outPoint.seconds))"
                                    : nil,
                                pixelsPerSecond: pixelsPerSecond,
                                contentWidth: contentWidth,
                                rowHeight: trackHeight,
                                bakeProgress: store.bakeProgressByLayer[layer.id],
                                onTap: {
                                    store.selectedLayerID = layer.id
                                },
                                onLongPressDragChanged: { translation in
                                    handleClipDragChanged(layer: layer, translation: translation)
                                },
                                onLongPressDragEnded: { translation in
                                    handleClipDragEnded(layer: layer, translation: translation)
                                }
                            )
                            .zIndex(isDragging ? 10 : 0)
                            Divider().overlay(Color.white.opacity(0.06))
                        }

                        TimelineWaveformStrip(
                            peaks: store.waveformPeaks,
                            beats: sortedBeats,
                            duration: compositionDuration,
                            pixelsPerSecond: pixelsPerSecond,
                            contentWidth: contentWidth,
                            height: waveformHeight
                        )
                    }

                    // 節拍垂直吸附線
                    ForEach(sortedBeats) { marker in
                        Rectangle()
                            .fill(parseHexColor(marker.colorHex).opacity(0.28))
                            .frame(width: 1)
                            .offset(x: CGFloat(marker.time.seconds) * pixelsPerSecond, y: rulerHeight)
                            .allowsHitTesting(false)
                    }

                    // 播放頭指針
                    playheadIndicator
                }
                .frame(width: contentWidth, alignment: .topLeading)
                .coordinateSpace(name: "timelineTracks")
            }
        }
    }

    private func layerHeaderCell(_ layer: Layer) -> some View {
        let isSelected = store.selectedLayerID == layer.id
        return HStack(spacing: 6) {
            Image(systemName: iconName(for: layer.type))
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 14)

            Text(layer.name)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(layer.isEnabled ? Color.white : Color.secondary)

            Spacer(minLength: 2)

            if layer.isMotionBlurEnabled {
                Text("MB")
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(Color.orange.opacity(0.24), in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: trackHeight)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectedLayerID = layer.id
        }
    }

    // MARK: - 時間軸上方已選素材快速動作欄

    private func selectedLayerQuickActionsBar(for layer: Layer) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(FrameInterpolationMode.allCases, id: \.self) { mode in
                        Button {
                            var next = layer.frameInterpolation
                            next.mode = mode
                            store.updateInterpolation(layerID: layer.id, config: next)
                        } label: {
                            if layer.frameInterpolation.mode == mode {
                                Label(interpolationLabel(mode), systemImage: "checkmark")
                            } else {
                                Text(interpolationLabel(mode))
                            }
                        }
                    }
                    if layer.type == .video {
                        Divider()
                        Button {
                            store.triggerPrebake(layerID: layer.id)
                        } label: {
                            Label("立即預烘焙此片段", systemImage: "flame.fill")
                        }
                    }
                } label: {
                    quickBarPill(
                        title: "補幀",
                        icon: "waveform.path.ecg",
                        tint: layer.frameInterpolation.mode == .rife || layer.frameInterpolation.mode == .metalFX2x ? .green : .white.opacity(0.88),
                        isActive: layer.frameInterpolation.mode == .rife || layer.frameInterpolation.mode == .metalFX2x
                    )
                }

                Menu {
                    ForEach(UpscalerEngineType.allCases, id: \.self) { engine in
                        Button {
                            store.upscalerConfig.engine = engine
                        } label: {
                            if store.upscalerConfig.engine == engine {
                                Label(upscalerMenuLabel(engine), systemImage: "checkmark")
                            } else {
                                Text(upscalerMenuLabel(engine))
                            }
                        }
                    }
                    Divider()
                    Button {
                        store.openInspector(tab: .upscaler)
                    } label: {
                        Label("開啟超分面板…", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    quickBarPill(
                        title: "超分",
                        icon: "sparkles.tv",
                        tint: store.upscalerConfig.engine != .none ? .cyan : .white.opacity(0.88),
                        isActive: store.upscalerConfig.engine != .none
                    )
                }

                Button {
                    store.activeSheet = .velocityEditor
                } label: {
                    quickBarPill(title: "變速", icon: "gauge.with.dots.needle.67percent", tint: .mint, isActive: layer.timeRemap != nil && layer.timeRemap?.mode != .disabled)
                }
                .buttonStyle(.plain)

                Button {
                    store.activeSheet = .graphEditor
                } label: {
                    quickBarPill(title: "曲線", icon: "point.topleft.down.to.point.bottomright.curvepath", tint: .cyan, isActive: false)
                }
                .buttonStyle(.plain)

                if layer.type == .video || layer.type == .audio || layer.type == .precomp {
                    Button {
                        store.toggleReverseLayer(layerID: layer.id)
                    } label: {
                        quickBarPill(title: "倒放", icon: "backward.fill", tint: .purple, isActive: layer.isReversed)
                    }
                    .buttonStyle(.plain)
                }

                if layer.type != .audio && layer.type != .null && layer.type != .adjustment {
                    Menu {
                        Button {
                            store.toggleFlipHorizontal(layerID: layer.id)
                        } label: {
                            Label(
                                layer.transform.flipHorizontal ? "取消水平反轉" : "水平反轉",
                                systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right"
                            )
                        }
                        Button {
                            store.toggleFlipVertical(layerID: layer.id)
                        } label: {
                            Label(
                                layer.transform.flipVertical ? "取消垂直反轉" : "垂直反轉",
                                systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down"
                            )
                        }
                    } label: {
                        quickBarPill(
                            title: "反轉",
                            icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                            tint: .teal,
                            isActive: layer.transform.flipHorizontal || layer.transform.flipVertical
                        )
                    }

                    Button {
                        store.openInspector(tab: .properties)
                    } label: {
                        quickBarPill(title: "裁切", icon: "crop", tint: .yellow, isActive: !layer.transform.crop.isZero)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    store.updateMotionBlur(layerID: layer.id, enabled: !layer.isMotionBlurEnabled)
                } label: {
                    quickBarPill(title: "MB", icon: "wind", tint: .orange, isActive: layer.isMotionBlurEnabled)
                }
                .buttonStyle(.plain)

                Button {
                    store.toggleLayerEnabled(layerID: layer.id)
                } label: {
                    quickBarPill(
                        title: layer.isEnabled ? "顯示" : "隱藏",
                        icon: layer.isEnabled ? "eye" : "eye.slash",
                        tint: layer.isEnabled ? .white.opacity(0.88) : .orange,
                        isActive: !layer.isEnabled
                    )
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    store.deleteLayer(id: layer.id)
                } label: {
                    quickBarPill(title: "刪除", icon: "trash", tint: .red, isActive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 26)
    }

    private func quickBarPill(title: String, icon: String, tint: Color, isActive: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? tint : Color.white.opacity(0.88))
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(isActive ? tint.opacity(0.20) : Color.white.opacity(0.08), in: Capsule())
        .overlay(
            Capsule().stroke(isActive ? tint.opacity(0.55) : Color.white.opacity(0.10), lineWidth: 0.75)
        )
    }

    // MARK: - 長按拖曳片段時間與軌道

    private func handleClipDragChanged(layer: Layer, translation: CGSize) {
        guard !layer.isLocked else { return }
        if draggingLayerID != layer.id {
            store.selectedLayerID = layer.id
            draggingLayerID = layer.id
            dragOriginInPoint = layer.inPoint.seconds
            dragOriginOutPoint = layer.outPoint.seconds
            dragOriginStartTime = layer.startTime.seconds
            dragRowOffset = 0
            lastDragSnapTarget = nil
            store.beginLayerTimelineDrag(layerID: layer.id)
            triggerMediumHaptic()
        }

        let duration = max(0.05, dragOriginOutPoint - dragOriginInPoint)
        let rawDeltaSec = Double(translation.width) / Double(max(1, pixelsPerSecond))
        let rawIn = max(0.0, dragOriginInPoint + rawDeltaSec)
        let snappedIn = snappedClipInPoint(rawIn: rawIn, duration: duration)
        let actualDelta = snappedIn - dragOriginInPoint

        let newIn = RationalTime.fromSeconds(snappedIn)
        let newOut = RationalTime.fromSeconds(snappedIn + duration)
        let newStart = RationalTime.fromSeconds(dragOriginStartTime + actualDelta)
        store.updateLayerTimelineTiming(
            layerID: layer.id,
            inPoint: newIn,
            outPoint: newOut,
            startTime: newStart
        )
        dragRowOffset = translation.height
    }

    private func handleClipDragEnded(layer: Layer, translation: CGSize) {
        guard draggingLayerID == layer.id else { return }
        let rowDelta = Int((translation.height / max(1, trackHeight)).rounded())
        store.endLayerTimelineDrag(layerID: layer.id, rowDelta: rowDelta)
        draggingLayerID = nil
        dragRowOffset = 0
        lastDragSnapTarget = nil
    }

    private func snappedClipInPoint(rawIn: Double, duration: Double) -> Double {
        guard snapToBeats else {
            lastDragSnapTarget = nil
            return rawIn
        }
        let threshold = Double(10.0 / max(1, pixelsPerSecond))
        var targets: [Double] = sortedBeats.map { $0.time.seconds }
        targets.append(store.playheadTime.seconds)

        let rawOut = rawIn + duration
        var bestIn = rawIn
        var bestDist = threshold + 1e-9
        var hitTarget: Double?

        for target in targets {
            let startDist = abs(rawIn - target)
            if startDist <= threshold && startDist < bestDist {
                bestDist = startDist
                bestIn = max(0.0, target)
                hitTarget = target
            }
            let endDist = abs(rawOut - target)
            if endDist <= threshold && endDist < bestDist {
                bestDist = endDist
                bestIn = max(0.0, target - duration)
                hitTarget = target
            }
        }

        if let hitTarget {
            if lastDragSnapTarget == nil || abs((lastDragSnapTarget ?? -1) - hitTarget) > 1e-4 {
                lastDragSnapTarget = hitTarget
                triggerLightHaptic()
            }
        } else {
            lastDragSnapTarget = nil
        }
        return bestIn
    }

    private func triggerMediumHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    private func interpolationLabel(_ mode: FrameInterpolationMode) -> String {
        switch mode {
        case .nearest: return "無插補 (Nearest)"
        case .frameBlend: return "影格混合 (Frame Blend)"
        case .rife: return "RIFE AI 補幀"
        case .metalFX2x: return "MetalFX 2x"
        }
    }

    private func upscalerMenuLabel(_ engine: UpscalerEngineType) -> String {
        switch engine {
        case .none: return "關閉"
        case .amdFSR1: return "AMD FSR 1.0"
        case .metalFXSpatial: return "MetalFX Spatial"
        case .metalFXTemporal: return "MetalFX Temporal"
        }
    }

    private var waveformHeaderCell: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform")
                .font(.system(size: 11))
                .foregroundStyle(.teal)
            Text("音訊波形")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: waveformHeight)
        .background(Color.teal.opacity(0.06))
    }

    private var playheadIndicator: some View {
        let x = CGFloat(max(0, store.playheadTime.seconds)) * pixelsPerSecond
        let totalHeight = rulerHeight
            + CGFloat(store.activeComposition.layers.count) * (trackHeight + 1)
            + waveformHeight
        return ZStack(alignment: .top) {
            Rectangle()
                .fill(Color.white)
                .frame(width: 1.5, height: max(80, totalHeight))
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.accentColor)
                .frame(width: 12, height: 14)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1)
                )
        }
        .offset(x: x - 6, y: 0)
        .gesture(scrubGesture)
    }

    // MARK: - 拖曳與節拍磁吸

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let rawSeconds = max(0, min(compositionDuration, Double(value.location.x / max(1, pixelsPerSecond))))
                let targetSeconds = snappedTime(for: rawSeconds)
                store.seek(to: .fromSeconds(targetSeconds))
            }
            .onEnded { _ in
                lastSnappedBeatID = nil
            }
    }

    private func snappedTime(for rawSeconds: Double) -> Double {
        guard snapToBeats, !sortedBeats.isEmpty else { return rawSeconds }
        let snapThresholdSeconds = Double(10.0 / max(1, pixelsPerSecond))
        if let nearest = sortedBeats.min(by: { abs($0.time.seconds - rawSeconds) < abs($1.time.seconds - rawSeconds) }),
           abs(nearest.time.seconds - rawSeconds) <= snapThresholdSeconds {
            if lastSnappedBeatID != nearest.id {
                lastSnappedBeatID = nearest.id
                triggerLightHaptic()
            }
            return nearest.time.seconds
        }
        lastSnappedBeatID = nil
        return rawSeconds
    }

    private func triggerLightHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    private func iconName(for type: LayerType) -> String {
        switch type {
        case .video: return "film"
        case .image: return "photo"
        case .solid: return "square.fill"
        case .shape: return "circle.square"
        case .text: return "textformat"
        case .audio: return "waveform"
        case .null: return "scope"
        case .adjustment: return "slider.horizontal.below.square.and.square.filled"
        case .precomp: return "rectangle.stack"
        }
    }

    private func formatTimecode(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%02d:%05.2f", mins, secs)
    }
}

// MARK: - 子元件：時間尺規

private struct TimelineRulerView: View {
    let duration: Double
    let pixelsPerSecond: CGFloat
    let beats: [BeatMarker]
    let height: CGFloat

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.32)))

            let majorStep: Double
            if pixelsPerSecond >= 140 {
                majorStep = 0.5
            } else if pixelsPerSecond >= 70 {
                majorStep = 1.0
            } else {
                majorStep = 2.0
            }
            let minorCount = 4

            var t = 0.0
            while t <= duration + 0.001 {
                let x = CGFloat(t) * pixelsPerSecond
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height - 10))
                tick.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(tick, with: .color(.white.opacity(0.45)), lineWidth: 1)

                let label = Text(String(format: "%.1fs", t))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                context.draw(label, at: CGPoint(x: x + 16, y: 8))

                for sub in 1..<minorCount {
                    let st = t + majorStep * Double(sub) / Double(minorCount)
                    if st > duration { break }
                    let sx = CGFloat(st) * pixelsPerSecond
                    var subTick = Path()
                    subTick.move(to: CGPoint(x: sx, y: size.height - 5))
                    subTick.addLine(to: CGPoint(x: sx, y: size.height))
                    context.stroke(subTick, with: .color(.white.opacity(0.18)), lineWidth: 1)
                }
                t += majorStep
            }

            // 節拍三角形標記點
            for beat in beats {
                let bx = CGFloat(beat.time.seconds) * pixelsPerSecond
                var triangle = Path()
                triangle.move(to: CGPoint(x: bx - 4.5, y: size.height - 11))
                triangle.addLine(to: CGPoint(x: bx + 4.5, y: size.height - 11))
                triangle.addLine(to: CGPoint(x: bx, y: size.height - 2))
                triangle.closeSubpath()
                context.fill(triangle, with: .color(parseHexColor(beat.colorHex)))
            }
        }
    }
}

// MARK: - 子元件：單一圖層軌道

private struct TimelineTrackRowView: View {
    let layer: Layer
    let isSelected: Bool
    let isDragging: Bool
    let dragVerticalOffset: CGFloat
    let draggingTimeLabel: String?
    let pixelsPerSecond: CGFloat
    let contentWidth: CGFloat
    let rowHeight: CGFloat
    let bakeProgress: Double?
    let onTap: () -> Void
    let onLongPressDragChanged: (CGSize) -> Void
    let onLongPressDragEnded: (CGSize) -> Void

    private var keyframeTimes: [Double] {
        var times: [Double] = []
        times.append(contentsOf: layer.transform.position.keyframes.map { $0.time.seconds })
        times.append(contentsOf: layer.transform.positionX.keyframes.map { $0.time.seconds })
        times.append(contentsOf: layer.transform.positionY.keyframes.map { $0.time.seconds })
        times.append(contentsOf: layer.transform.scale.keyframes.map { $0.time.seconds })
        times.append(contentsOf: layer.transform.rotation.keyframes.map { $0.time.seconds })
        times.append(contentsOf: layer.transform.opacity.keyframes.map { $0.time.seconds })
        if let remap = layer.timeRemap {
            times.append(contentsOf: remap.sourceTimeKeyframes.keyframes.map { $0.time.seconds })
            times.append(contentsOf: remap.speedPoints.map { $0.outputTime.seconds })
        }
        for fx in layer.effects {
            for prop in fx.parameters.values {
                times.append(contentsOf: prop.keyframes.map { $0.time.seconds })
            }
        }
        // 合併鄰近時間點避免菱形過度重疊
        let sorted = times.sorted()
        var deduped: [Double] = []
        for t in sorted {
            if let last = deduped.last, abs(t - last) < 0.02 { continue }
            deduped.append(t)
        }
        return deduped
    }

    private var isBaked: Bool {
        layer.frameInterpolation.prebakeCacheKey != nil || (bakeProgress ?? 0) >= 1.0
    }

    var body: some View {
        let startX = CGFloat(max(0, layer.inPoint.seconds)) * pixelsPerSecond
        let durationWidth = max(18, CGFloat(max(0, layer.outPoint.seconds - layer.inPoint.seconds)) * pixelsPerSecond)
        let barColor = trackColor(for: layer.type)
        let clampedOffsetY = max(-rowHeight * 2, min(rowHeight * 2, dragVerticalOffset))
        let longPressDrag = LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("timelineTracks")))
            .onChanged { value in
                switch value {
                case .second(true, let drag):
                    onLongPressDragChanged(drag?.translation ?? .zero)
                default:
                    break
                }
            }
            .onEnded { value in
                switch value {
                case .second(true, let drag):
                    onLongPressDragEnded(drag?.translation ?? .zero)
                default:
                    break
                }
            }

        ZStack(alignment: .leading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)

            // 片段條
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(barColor.opacity(isDragging ? 0.56 : (layer.isEnabled ? 0.34 : 0.14)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isDragging ? Color.cyan : (isSelected ? Color.white : barColor.opacity(0.75)),
                                lineWidth: isDragging ? 2.2 : (isSelected ? 1.5 : 1)
                            )
                    )

                // 片段名稱與插值徽章
                HStack(spacing: 5) {
                    Text(layer.name)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(layer.isEnabled ? 0.92 : 0.45))

                    if layer.isReversed {
                        Text("倒放")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.38), in: Capsule())
                            .foregroundStyle(.purple)
                    }

                    if layer.transform.flipHorizontal || layer.transform.flipVertical {
                        Text("反轉")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.teal.opacity(0.32), in: Capsule())
                            .foregroundStyle(.teal)
                    }

                    if !layer.transform.crop.isZero {
                        Text("裁切")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.yellow.opacity(0.28), in: Capsule())
                            .foregroundStyle(.yellow)
                    }

                    if layer.frameInterpolation.mode == .rife {
                        Text(isBaked ? "RIFE 已烘焙" : "RIFE")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background((isBaked ? Color.green : Color.orange).opacity(0.32), in: Capsule())
                            .foregroundStyle(isBaked ? .green : .orange)
                    } else if layer.frameInterpolation.mode == .metalFX2x {
                        Text("MFX 2x")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.cyan.opacity(0.28), in: Capsule())
                            .foregroundStyle(.cyan)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity, alignment: .center)

                // 綠色 RIFE 預烘焙快取進度條
                if isBaked {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.green)
                        .frame(width: durationWidth - 4, height: 3.5)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                } else if let progress = bakeProgress, progress > 0 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.green.opacity(0.85))
                        .frame(width: max(4, (durationWidth - 4) * CGFloat(min(1, progress))), height: 3.5)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                }
            }
            .frame(width: durationWidth, height: rowHeight - 8)
            .scaleEffect(isDragging ? 1.02 : 1.0)
            .shadow(color: isDragging ? Color.cyan.opacity(0.45) : .clear, radius: isDragging ? 8 : 0)
            .overlay(alignment: .topLeading) {
                if isDragging, let label = draggingTimeLabel {
                    Text(label)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.cyan, in: Capsule())
                        .offset(y: -18)
                        .fixedSize()
                        .allowsHitTesting(false)
                }
            }
            .offset(x: startX, y: isDragging ? clampedOffsetY : 0)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .gesture(longPressDrag)

            // 關鍵幀菱形
            ForEach(Array(keyframeTimes.enumerated()), id: \.offset) { _, timeSec in
                Rectangle()
                    .fill(Color.yellow)
                    .overlay(Rectangle().stroke(Color.black.opacity(0.75), lineWidth: 0.7))
                    .frame(width: 7, height: 7)
                    .rotationEffect(.degrees(45))
                    .offset(x: CGFloat(timeSec) * pixelsPerSecond - 3.5, y: isDragging ? clampedOffsetY : 0)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: contentWidth, height: rowHeight)
        .background(isSelected ? Color.white.opacity(0.04) : Color.clear)
    }

    private func trackColor(for type: LayerType) -> Color {
        switch type {
        case .video: return .indigo
        case .image: return .blue
        case .solid: return .gray
        case .shape: return .pink
        case .text: return .purple
        case .audio: return .teal
        case .null: return .orange
        case .adjustment: return .mint
        case .precomp: return .brown
        }
    }
}

// MARK: - 子元件：音訊波形帶

private struct TimelineWaveformStrip: View {
    let peaks: [Float]
    let beats: [BeatMarker]
    let duration: Double
    let pixelsPerSecond: CGFloat
    let contentWidth: CGFloat
    let height: CGFloat

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.teal.opacity(0.08)))
            let midY = size.height * 0.5
            let spanWidth = CGFloat(duration) * pixelsPerSecond

            if peaks.isEmpty {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: midY))
                line.addLine(to: CGPoint(x: spanWidth, y: midY))
                context.stroke(line, with: .color(.teal.opacity(0.35)), lineWidth: 1)
            } else {
                let count = peaks.count
                let step = spanWidth / CGFloat(max(1, count))
                let barWidth = max(1.5, min(4.0, step * 0.72))
                for i in 0..<count {
                    let amp = CGFloat(max(0.04, min(1.0, Double(peaks[i]))))
                    let barHeight = amp * (size.height - 8)
                    let x = CGFloat(i) * step
                    let rect = CGRect(x: x, y: midY - barHeight * 0.5, width: barWidth, height: barHeight)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth * 0.5),
                        with: .color(Color.teal.opacity(0.75))
                    )
                }
            }

            for beat in beats {
                let bx = CGFloat(beat.time.seconds) * pixelsPerSecond
                var line = Path()
                line.move(to: CGPoint(x: bx, y: 0))
                line.addLine(to: CGPoint(x: bx, y: size.height))
                context.stroke(line, with: .color(parseHexColor(beat.colorHex).opacity(0.6)), lineWidth: 1)
            }
        }
        .frame(width: contentWidth, height: height)
    }
}

private func parseHexColor(_ hex: String) -> Color {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
        return .red
    }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}
#endif
