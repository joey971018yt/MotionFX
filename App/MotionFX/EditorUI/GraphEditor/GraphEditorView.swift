import Foundation
import CurveMath
import EditorCore

#if canImport(SwiftUI)
import SwiftUI

/// Value / Speed Graph 曲線編輯器：串接 `CubicBezierCurve` 與 `GraphConverter`，支援雙手把拖曳、Smooth/Broken 切換、iPhone 48pt 防遮擋放大鏡與曲線複製貼上。
@MainActor
public struct GraphEditorView: View {
    public enum GraphMode: String, CaseIterable, Sendable {
        case value = "Value Graph"
        case speed = "Speed Graph"
    }

    public enum CurveTarget: String, CaseIterable, Identifiable, Sendable {
        case positionX = "位置 X"
        case positionY = "位置 Y"
        case scale = "縮放"
        case scaleX = "縮放 X"
        case scaleY = "縮放 Y"
        case rotation = "旋轉"
        case opacity = "不透明度"
        public var id: String { rawValue }
    }

    private enum ActiveHandle: Sendable {
        case p1
        case p2
    }

    private struct PresetItem: Identifiable, Sendable {
        let id: String
        let title: String
        let curve: CubicBezierCurve
    }

    private static let presets: [PresetItem] = [
        PresetItem(id: "linear", title: "Linear", curve: .linear),
        PresetItem(id: "easyEase", title: "EasyEase", curve: .easyEase),
        PresetItem(id: "fastOut", title: "FastOut", curve: .fastOutSlowIn),
        PresetItem(id: "expo", title: "Expo", curve: .expoOut),
        PresetItem(id: "overshoot", title: "Overshoot", curve: .overshoot)
    ]

    @Bindable private var store: EditorStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var graphMode: GraphMode = .value
    @State private var selectedTarget: CurveTarget = .positionY
    @State private var handleLock: HandleLockMode = .smooth
    @State private var segmentIndex: Int = 0
    @State private var workingCurve: CubicBezierCurve = .easyEase
    @State private var activeHandle: ActiveHandle?
    @State private var dragPointInCanvas: CGPoint = .zero
    @State private var isDragging: Bool = false

    public init(store: EditorStore) {
        self.store = store
    }

    private var currentLayer: Layer? { store.selectedLayer }

    private var isScaleTarget: Bool {
        selectedTarget == .scale || selectedTarget == .scaleX || selectedTarget == .scaleY
    }

    private var currentSegmentInfo: (count: Int, dt: Double, dv: Double)? {
        guard let layer = currentLayer else { return nil }
        switch selectedTarget {
        case .positionX:
            let kfs = layer.transform.positionX.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
        case .positionY:
            let kfs = layer.transform.positionY.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
        case .scale:
            let kfs = layer.transform.scale.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value.x - kfs[idx].value.x)
        case .scaleX:
            let kfs = layer.transform.scaleX.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
        case .scaleY:
            let kfs = layer.transform.scaleY.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
        case .rotation:
            let kfs = layer.transform.rotation.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
        case .opacity:
            let kfs = layer.transform.opacity.keyframes
            guard kfs.count >= 2 else { return nil }
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
        }
    }

    public var body: some View {
        VStack(spacing: 12) {
            headerBar
            targetAndModeRow
            graphCanvasContainer
            presetStrip
            bottomToolBar
        }
        .padding(14)
        .background(Color(red: 0.08, green: 0.08, blue: 0.10))
        .foregroundStyle(.white)
        .onAppear { loadCurveFromSelection() }
        .onChange(of: store.selectedLayerID) { _, _ in loadCurveFromSelection() }
        .onChange(of: selectedTarget) { _, _ in
            segmentIndex = 0
            loadCurveFromSelection()
        }
        .onChange(of: segmentIndex) { _, _ in loadCurveFromSelection() }
    }

    // MARK: - 頂部標題列

    private var headerBar: some View {
        HStack {
            Label("曲線編輯器", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.headline)

            Spacer()

            // 複製 / 貼上曲線
            HStack(spacing: 6) {
                Button {
                    store.copiedCurve = workingCurve
                } label: {
                    Label("複製", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    if let copied = store.copiedCurve {
                        workingCurve = copied
                        commitCurveToSelection(copied, label: "貼上貝茲曲線")
                    }
                } label: {
                    Label("貼上", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.copiedCurve == nil)
            }

            if store.activeSheet == .graphEditor {
                Button {
                    store.activeSheet = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var targetAndModeRow: some View {
        VStack(spacing: 8) {
            Picker("模式", selection: $graphMode) {
                ForEach(GraphMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Menu {
                    ForEach(CurveTarget.allCases) { target in
                        Button(target.rawValue) { selectedTarget = target }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("目標：\(selectedTarget.rawValue)")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .foregroundStyle(.white)

                if let info = currentSegmentInfo, info.count > 1 {
                    Stepper("區段 \(min(segmentIndex + 1, info.count))/\(info.count)", value: $segmentIndex, in: 0...(info.count - 1))
                        .font(.caption)
                        .fixedSize()
                }

                Spacer()

                // X / Y 分離按鈕（依目前曲線目標切換縮放或位置 X/Y 分離）
                if let layer = currentLayer {
                    if isScaleTarget {
                        Toggle(isOn: Binding(
                            get: { layer.transform.separateScaleDimensions },
                            set: { enabled in
                                store.setSeparateScaleDimensions(layerID: layer.id, enabled: enabled)
                                loadCurveFromSelection()
                            }
                        )) {
                            Text("縮放 X/Y 分離")
                                .font(.caption.weight(.semibold))
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .tint(layer.transform.separateScaleDimensions ? .cyan : .gray)
                    } else {
                        Toggle(isOn: Binding(
                            get: { layer.transform.separateDimensions },
                            set: { enabled in
                                store.setSeparateDimensions(layerID: layer.id, enabled: enabled)
                                loadCurveFromSelection()
                            }
                        )) {
                            Text("位置 X/Y 分離")
                                .font(.caption.weight(.semibold))
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .tint(layer.transform.separateDimensions ? .cyan : .gray)
                    }
                }
            }
        }
    }

    // MARK: - 曲線畫布與防遮擋放大鏡

    private var graphCanvasContainer: some View {
        let dt = currentSegmentInfo?.dt ?? 1.0
        let dv = currentSegmentInfo?.dv ?? 100.0
        let speedHandles = GraphConverter.speedHandles(from: workingCurve, deltaValue: dv, deltaTime: dt)
        let speedSamples = GraphConverter.sampleSpeedProfile(deltaValue: dv, deltaTime: dt, curve: workingCurve, sampleCount: 64)

        let minY: Double = min(0.0, workingCurve.p1.y, workingCurve.p2.y, -0.1)
        let maxY: Double = max(1.0, workingCurve.p1.y, workingCurve.p2.y, 1.1)
        let ySpan = max(1.0, maxY - minY)

        return GeometryReader { geo in
            let inset: CGFloat = 28
            let plotRect = CGRect(
                x: inset,
                y: inset,
                width: max(40, geo.size.width - inset * 2),
                height: max(40, geo.size.height - inset * 2)
            )

            let toCanvas: (Double, Double) -> CGPoint = { nx, ny in
                let px = plotRect.minX + CGFloat(nx) * plotRect.width
                let normalizedY = (ny - minY) / ySpan
                let py = plotRect.maxY - CGFloat(normalizedY) * plotRect.height
                return CGPoint(x: px, y: py)
            }

            let speedMax = max(abs(dv / dt) * 2.5, speedSamples.map { abs($0.y) }.max() ?? 100.0, 1.0)
            let speedToCanvas: (Double, Double) -> CGPoint = { t, spd in
                let nx = t / max(dt, 1e-6)
                let ny = 0.5 + (spd / (2.0 * speedMax))
                return CGPoint(
                    x: plotRect.minX + CGFloat(nx) * plotRect.width,
                    y: plotRect.maxY - CGFloat(ny.clamped(to: 0.0...1.0)) * plotRect.height
                )
            }

            let p1Pos: CGPoint = graphMode == .value
                ? toCanvas(workingCurve.p1.x, workingCurve.p1.y)
                : speedToCanvas(speedHandles.outInfluence * dt, speedHandles.outSpeed)

            let p2Pos: CGPoint = graphMode == .value
                ? toCanvas(workingCurve.p2.x, workingCurve.p2.y)
                : speedToCanvas((1.0 - speedHandles.inInfluence) * dt, speedHandles.inSpeed)

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black.opacity(0.45))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )

                Canvas { context, _ in
                    // 網格線
                    for i in 0...4 {
                        let f = CGFloat(i) / 4.0
                        let gx = plotRect.minX + f * plotRect.width
                        var vLine = Path()
                        vLine.move(to: CGPoint(x: gx, y: plotRect.minY))
                        vLine.addLine(to: CGPoint(x: gx, y: plotRect.maxY))
                        context.stroke(vLine, with: .color(.white.opacity(0.08)), lineWidth: 1)
                    }

                    if graphMode == .value {
                        // 0% 與 100% 基準虛線（Overshoot 提示）
                        let y0 = toCanvas(0, 0).y
                        let y1 = toCanvas(0, 1).y
                        let dashStyle = StrokeStyle(lineWidth: 1, dash: [5, 4])

                        var base0 = Path()
                        base0.move(to: CGPoint(x: plotRect.minX, y: y0))
                        base0.addLine(to: CGPoint(x: plotRect.maxX, y: y0))
                        context.stroke(base0, with: .color(.white.opacity(0.28)), style: dashStyle)

                        var base1 = Path()
                        base1.move(to: CGPoint(x: plotRect.minX, y: y1))
                        base1.addLine(to: CGPoint(x: plotRect.maxX, y: y1))
                        context.stroke(base1, with: .color(.white.opacity(0.28)), style: dashStyle)

                        // 貝茲主曲線
                        let p0 = toCanvas(0, 0)
                        let p3 = toCanvas(1, 1)
                        var curvePath = Path()
                        curvePath.move(to: p0)
                        curvePath.addCurve(to: p3, control1: p1Pos, control2: p2Pos)
                        context.stroke(curvePath, with: .color(.cyan), lineWidth: 2.8)

                        // 切線
                        var t1 = Path()
                        t1.move(to: p0)
                        t1.addLine(to: p1Pos)
                        context.stroke(t1, with: .color(.cyan.opacity(0.65)), lineWidth: 1.4)

                        var t2 = Path()
                        t2.move(to: p3)
                        t2.addLine(to: p2Pos)
                        context.stroke(t2, with: .color(.orange.opacity(0.65)), lineWidth: 1.4)
                    } else {
                        // 零速度基準線
                        let zeroY = speedToCanvas(0, 0).y
                        var zeroLine = Path()
                        zeroLine.move(to: CGPoint(x: plotRect.minX, y: zeroY))
                        zeroLine.addLine(to: CGPoint(x: plotRect.maxX, y: zeroY))
                        context.stroke(zeroLine, with: .color(.white.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))

                        // 速度曲線與面積填充
                        if let first = speedSamples.first {
                            var linePath = Path()
                            var fillPath = Path()
                            let firstPt = speedToCanvas(first.x, first.y)
                            linePath.move(to: firstPt)
                            fillPath.move(to: CGPoint(x: firstPt.x, y: zeroY))
                            fillPath.addLine(to: firstPt)
                            for sample in speedSamples.dropFirst() {
                                let pt = speedToCanvas(sample.x, sample.y)
                                linePath.addLine(to: pt)
                                fillPath.addLine(to: pt)
                            }
                            if let last = speedSamples.last {
                                fillPath.addLine(to: CGPoint(x: speedToCanvas(last.x, 0).x, y: zeroY))
                            }
                            fillPath.closeSubpath()
                            context.fill(fillPath, with: .color(Color.mint.opacity(0.18)))
                            context.stroke(linePath, with: .color(.mint), lineWidth: 2.6)
                        }

                        // Speed Graph 手把切線
                        let s0 = speedToCanvas(0, speedHandles.outSpeed)
                        let s1 = speedToCanvas(dt, speedHandles.inSpeed)
                        var h1 = Path()
                        h1.move(to: s0)
                        h1.addLine(to: p1Pos)
                        context.stroke(h1, with: .color(.cyan.opacity(0.75)), lineWidth: 1.4)

                        var h2 = Path()
                        h2.move(to: s1)
                        h2.addLine(to: p2Pos)
                        context.stroke(h2, with: .color(.orange.opacity(0.75)), lineWidth: 1.4)
                    }
                }

                // 拖曳手把 1 (Out Influence)
                handleKnob(color: .cyan, isActive: activeHandle == .p1)
                    .position(p1Pos)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                handleDragChanged(
                                    handle: .p1,
                                    location: gesture.location,
                                    plotRect: plotRect,
                                    minY: minY,
                                    ySpan: ySpan,
                                    dt: dt,
                                    dv: dv,
                                    speedMax: speedMax
                                )
                            }
                            .onEnded { _ in handleDragEnded() }
                    )

                // 拖曳手把 2 (In Influence)
                handleKnob(color: .orange, isActive: activeHandle == .p2)
                    .position(p2Pos)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                handleDragChanged(
                                    handle: .p2,
                                    location: gesture.location,
                                    plotRect: plotRect,
                                    minY: minY,
                                    ySpan: ySpan,
                                    dt: dt,
                                    dv: dv,
                                    speedMax: speedMax
                                )
                            }
                            .onEnded { _ in handleDragEnded() }
                    )

                // iPhone 手指上方 48pt 局部放大鏡防遮擋
                if isDragging && horizontalSizeClass == .compact {
                    magnifierLoupe(
                        outPct: Int((workingCurve.p1.x * 100).rounded()),
                        inPct: Int(((1.0 - workingCurve.p2.x) * 100).rounded()),
                        handleColor: activeHandle == .p1 ? .cyan : .orange
                    )
                    .position(
                        x: min(max(64, dragPointInCanvas.x), geo.size.width - 64),
                        y: max(36, dragPointInCanvas.y - 48)
                    )
                    .allowsHitTesting(false)
                }

                // 左上角數值讀數
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "Out: %.0f%%  In: %.0f%%", workingCurve.p1.x * 100, (1.0 - workingCurve.p2.x) * 100))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    Text(String(format: "P1(%.2f, %.2f)  P2(%.2f, %.2f)", workingCurve.p1.x, workingCurve.p1.y, workingCurve.p2.x, workingCurve.p2.y))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                .padding(8)
            }
        }
        .frame(minHeight: 220, maxHeight: 320)
    }

    private func handleKnob(color: Color, isActive: Bool) -> some View {
        Circle()
            .fill(color)
            .frame(width: isActive ? 20 : 16, height: isActive ? 20 : 16)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .shadow(color: color.opacity(0.55), radius: isActive ? 8 : 3)
            .padding(10)
            .contentShape(Circle())
    }

    private func magnifierLoupe(outPct: Int, inPct: Int, handleColor: Color) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.88))
                    .frame(width: 48, height: 48)
                    .overlay(Circle().stroke(handleColor, lineWidth: 2))
                Path { path in
                    path.move(to: CGPoint(x: 24, y: 8))
                    path.addLine(to: CGPoint(x: 24, y: 40))
                    path.move(to: CGPoint(x: 8, y: 24))
                    path.addLine(to: CGPoint(x: 40, y: 24))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 0.8)
                .frame(width: 48, height: 48)
                Circle()
                    .fill(handleColor)
                    .frame(width: 8, height: 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Out \(outPct)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
                Text("In \(inPct)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.orange)
            }
            .padding(.trailing, 6)
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
        .shadow(radius: 10)
    }

    // MARK: - 預設膠囊與底部列

    private var presetStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.presets) { preset in
                    Button {
                        workingCurve = preset.curve
                        commitCurveToSelection(preset.curve, label: "套用曲線預設 \(preset.title)")
                    } label: {
                        Text(preset.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                workingCurve == preset.curve ? Color.cyan.opacity(0.28) : Color.white.opacity(0.08),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(workingCurve == preset.curve ? Color.cyan : Color.white.opacity(0.14), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var bottomToolBar: some View {
        HStack(spacing: 10) {
            // Smooth / Broken 切換
            Button {
                handleLock = handleLock == .smooth ? .broken : .smooth
                updateHandleLockOnSelection(handleLock)
            } label: {
                Label(handleLock == .smooth ? "Smooth 鎖定" : "Broken 獨立",
                      systemImage: handleLock == .smooth ? "link" : "scissors")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(handleLock == .smooth ? .cyan : .orange)
            .controlSize(.small)

            Spacer()

            if currentSegmentInfo == nil && currentLayer != nil {
                Button {
                    insertStarterKeyframes()
                } label: {
                    Label("建立起終關鍵幀", systemImage: "diamond.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    // MARK: - 手勢計算與模型同步

    private func handleDragChanged(
        handle: ActiveHandle,
        location: CGPoint,
        plotRect: CGRect,
        minY: Double,
        ySpan: Double,
        dt: Double,
        dv: Double,
        speedMax: Double
    ) {
        if !isDragging {
            isDragging = true
            activeHandle = handle
            store.document.beginContinuousEdit(label: "調整貝茲曲線")
        }
        dragPointInCanvas = location

        let nx = Double((location.x - plotRect.minX) / max(1, plotRect.width)).clamped(to: 0.01...0.99)
        let nyNorm = Double((plotRect.maxY - location.y) / max(1, plotRect.height))

        let nextCurve: CubicBezierCurve
        if graphMode == .value {
            let ny = (minY + nyNorm * ySpan).clamped(to: -1.0...2.0)
            var p1 = workingCurve.p1
            var p2 = workingCurve.p2
            switch handle {
            case .p1:
                p1 = Vec2(x: nx, y: ny)
                if handleLock == .smooth {
                    p2 = Vec2(x: (1.0 - nx).clamped(to: 0.01...0.99), y: (1.0 - ny).clamped(to: -1.0...2.0))
                }
            case .p2:
                p2 = Vec2(x: nx, y: ny)
                if handleLock == .smooth {
                    p1 = Vec2(x: (1.0 - nx).clamped(to: 0.01...0.99), y: (1.0 - ny).clamped(to: -1.0...2.0))
                }
            }
            nextCurve = CubicBezierCurve(p1: p1, p2: p2)
        } else {
            var handles = GraphConverter.speedHandles(from: workingCurve, deltaValue: dv, deltaTime: dt)
            let speedVal = (nyNorm - 0.5) * 2.0 * speedMax
            switch handle {
            case .p1:
                handles.outInfluence = nx.clamped(to: 0.01...0.99)
                handles.outSpeed = speedVal
                if handleLock == .smooth {
                    handles.inInfluence = handles.outInfluence
                }
            case .p2:
                handles.inInfluence = (1.0 - nx).clamped(to: 0.01...0.99)
                handles.inSpeed = speedVal
                if handleLock == .smooth {
                    handles.outInfluence = handles.inInfluence
                }
            }
            nextCurve = GraphConverter.bezierCurve(fromSpeedHandles: handles, deltaValue: dv, deltaTime: dt)
        }

        workingCurve = nextCurve
        applyCurveContinuous(nextCurve)
    }

    private func handleDragEnded() {
        isDragging = false
        activeHandle = nil
        store.document.commitContinuousEdit()
        store.document = store.document
    }

    private func loadCurveFromSelection() {
        guard let layer = currentLayer else { return }
        switch selectedTarget {
        case .positionX:
            if layer.transform.positionX.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.positionX.keyframes.count - 2)
                let k0 = layer.transform.positionX.keyframes[idx]
                let k1 = layer.transform.positionX.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        case .positionY:
            if layer.transform.positionY.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.positionY.keyframes.count - 2)
                let k0 = layer.transform.positionY.keyframes[idx]
                let k1 = layer.transform.positionY.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        case .scale:
            if layer.transform.scale.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.scale.keyframes.count - 2)
                let k0 = layer.transform.scale.keyframes[idx]
                let k1 = layer.transform.scale.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        case .scaleX:
            if layer.transform.scaleX.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.scaleX.keyframes.count - 2)
                let k0 = layer.transform.scaleX.keyframes[idx]
                let k1 = layer.transform.scaleX.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        case .scaleY:
            if layer.transform.scaleY.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.scaleY.keyframes.count - 2)
                let k0 = layer.transform.scaleY.keyframes[idx]
                let k1 = layer.transform.scaleY.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        case .rotation:
            if layer.transform.rotation.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.rotation.keyframes.count - 2)
                let k0 = layer.transform.rotation.keyframes[idx]
                let k1 = layer.transform.rotation.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        case .opacity:
            if layer.transform.opacity.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), layer.transform.opacity.keyframes.count - 2)
                let k0 = layer.transform.opacity.keyframes[idx]
                let k1 = layer.transform.opacity.keyframes[idx + 1]
                workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
                handleLock = k0.handleLock
            }
        }
    }

    private func commitCurveToSelection(_ curve: CubicBezierCurve, label: String) {
        guard let layerID = store.selectedLayerID else { return }
        store.document.mutate(label: label) { proj in
            writeCurve(curve, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func applyCurveContinuous(_ curve: CubicBezierCurve) {
        guard let layerID = store.selectedLayerID else { return }
        store.document.applyContinuousEdit { proj in
            writeCurve(curve, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func writeCurve(_ curve: CubicBezierCurve, into proj: inout Project, layerID: UUID) {
        guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
              let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else { return }
        let outInf = curve.p1
        let inInf = Vec2(x: (1.0 - curve.p2.x).clamped(to: 0.0...1.0), y: curve.p2.y)

        switch selectedTarget {
        case .positionX:
            if proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes[idx].handleLock = handleLock
            }
        case .positionY:
            if proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes[idx].handleLock = handleLock
            }
        case .scale:
            if proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes[idx].handleLock = handleLock
            }
        case .scaleX:
            if proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes[idx].handleLock = handleLock
            }
        case .scaleY:
            if proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes[idx].handleLock = handleLock
            }
        case .rotation:
            if proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes[idx].handleLock = handleLock
            }
        case .opacity:
            if proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes.count >= 2 {
                let idx = min(max(0, segmentIndex), proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes.count - 2)
                proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes[idx].interpolation = .bezier
                proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes[idx].outInfluence = outInf
                proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes[idx + 1].inInfluence = inInf
                proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes[idx].handleLock = handleLock
            }
        }
    }

    private func updateHandleLockOnSelection(_ mode: HandleLockMode) {
        guard let layerID = store.selectedLayerID else { return }
        handleLock = mode
        store.document.mutate(label: "切換手把鎖定") { proj in
            writeCurve(workingCurve, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func insertStarterKeyframes() {
        guard let layer = currentLayer else { return }
        if selectedTarget == .positionX || selectedTarget == .positionY {
            store.setSeparateDimensions(layerID: layer.id, enabled: true)
        } else if selectedTarget == .scaleX || selectedTarget == .scaleY {
            store.setSeparateScaleDimensions(layerID: layer.id, enabled: true)
        }
        let t0 = layer.inPoint
        let t1 = RationalTime.fromSeconds(min(layer.outPoint.seconds, layer.inPoint.seconds + 1.0))
        store.document.mutate(label: "建立起終關鍵幀") { proj in
            guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layer.id }) else { return }
            let outInf = workingCurve.p1
            let inInf = Vec2(x: (1.0 - workingCurve.p2.x).clamped(to: 0.0...1.0), y: workingCurve.p2.y)
            switch selectedTarget {
            case .positionX:
                proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes = [
                    Keyframe(time: t0, value: 0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: 180, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            case .positionY:
                proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes = [
                    Keyframe(time: t0, value: 0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: -160, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            case .scale:
                proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes = [
                    Keyframe(time: t0, value: Vec2(x: 100, y: 100), interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: Vec2(x: 140, y: 140), interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            case .scaleX:
                proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes = [
                    Keyframe(time: t0, value: 100.0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: 140.0, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            case .scaleY:
                proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes = [
                    Keyframe(time: t0, value: 100.0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: 140.0, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            case .rotation:
                proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes = [
                    Keyframe(time: t0, value: 0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: 25, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            case .opacity:
                proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes = [
                    Keyframe(time: t0, value: 0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: 100, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                ]
            }
        }
        store.document = store.document
    }
}
#endif
