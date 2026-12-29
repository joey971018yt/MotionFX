import Foundation
import CurveMath
import EditorCore
import EffectRegistry

#if canImport(SwiftUI)
import SwiftUI

/// Value / Speed Graph 曲線編輯器：支援 Transform（含旋轉錨點）與所有特效參數的關鍵幀管理、插值模式切換（貝茲／線性／定格）、雙手把拖曳、Smooth/Broken 切換、iPhone 48pt 防遮擋放大鏡與曲線複製貼上。
@MainActor
public struct GraphEditorView: View {
    public enum GraphMode: String, CaseIterable, Sendable {
        case value = "Value Graph"
        case speed = "Speed Graph"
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

    private struct KeyframeChip: Identifiable, Sendable {
        let id: UUID
        let index: Int
        let time: RationalTime
    }

    private struct TargetMenuItem: Identifiable, Sendable {
        let id: String
        let title: String
        let target: GraphCurveTarget
        let keyframeCount: Int
    }

    private struct EffectMenuSection: Identifiable, Sendable {
        let id: UUID
        let title: String
        let items: [TargetMenuItem]
    }

    private static let presets: [PresetItem] = [
        PresetItem(id: "linear", title: "Linear", curve: .linear),
        PresetItem(id: "easyEase", title: "EasyEase", curve: .easyEase),
        PresetItem(id: "easeIn", title: "EaseIn", curve: .easeIn),
        PresetItem(id: "easeOut", title: "EaseOut", curve: .easeOut),
        PresetItem(id: "fastOut", title: "FastOut", curve: .fastOutSlowIn),
        PresetItem(id: "expoOut", title: "ExpoOut", curve: .expoOut),
        PresetItem(id: "overshoot", title: "Overshoot", curve: .overshoot),
        PresetItem(id: "anticipate", title: "Anticipate", curve: .anticipate)
    ]

    private static let interpolationOptions: [(mode: KeyframeInterpolation, title: String)] = [
        (.bezier, "貝茲"),
        (.linear, "線性"),
        (.hold, "定格")
    ]

    @Bindable private var store: EditorStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var graphMode: GraphMode = .value
    @State private var segmentInterpolation: KeyframeInterpolation = .bezier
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

    private var effectiveTarget: GraphCurveTarget {
        let target = store.activeGraphTarget
        guard case .effectParameter(let fxID, _, _) = target else {
            return target
        }
        guard let layer = currentLayer,
              layer.effects.contains(where: { $0.id == fxID }) else {
            return .transform(.positionY)
        }
        return target
    }

    private var isScaleTarget: Bool {
        switch effectiveTarget {
        case .transform(let ch):
            return ch == .scale || ch == .scaleX || ch == .scaleY
        case .effectParameter:
            return false
        }
    }

    private var isTransformTarget: Bool {
        if case .transform = effectiveTarget { return true }
        return false
    }

    private var activeTargetTitle: String {
        switch effectiveTarget {
        case .transform(let channel):
            return channel.rawValue
        case .effectParameter(let fxID, let key, let component):
            guard let layer = currentLayer,
                  let fx = layer.effects.first(where: { $0.id == fxID }),
                  let desc = EffectRegistry.shared.descriptor(for: fx.effectID),
                  let param = desc.parameters.first(where: { $0.key == key }) else {
                return key
            }
            let suffix = Self.componentSuffix(for: param.type, component: component)
            return "\(desc.displayName) · \(param.displayName)\(suffix)"
        }
    }

    private var activeEffectBadge: String? {
        guard case .effectParameter(let fxID, let key, _) = effectiveTarget,
              let layer = currentLayer,
              let fx = layer.effects.first(where: { $0.id == fxID }),
              let desc = EffectRegistry.shared.descriptor(for: fx.effectID) else {
            return nil
        }
        let unit = desc.parameters.first(where: { $0.key == key })?.unitLabel
        if let unit, !unit.isEmpty {
            return "\(desc.displayName) (\(unit))"
        }
        return desc.displayName
    }

    private var activeKeyframeChips: [KeyframeChip] {
        guard let layer = currentLayer else { return [] }
        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX:
                return layer.transform.positionX.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .positionY:
                return layer.transform.positionY.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .scale:
                return layer.transform.scale.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .scaleX:
                return layer.transform.scaleX.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .scaleY:
                return layer.transform.scaleY.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .rotation:
                return layer.transform.rotation.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .anchorX, .anchorY:
                return layer.transform.anchorPoint.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .opacity:
                return layer.transform.opacity.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            }
        case .effectParameter(let fxID, let key, _):
            guard let fx = layer.effects.first(where: { $0.id == fxID }),
                  let prop = fx.parameters[key] else {
                return []
            }
            return prop.keyframes.enumerated().map { KeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
        }
    }

    private var currentSegmentInfo: (count: Int, dt: Double, dv: Double)? {
        guard let layer = currentLayer else { return nil }
        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX:
                return Self.scalarSegmentInfo(layer.transform.positionX.keyframes, segmentIndex: segmentIndex)
            case .positionY:
                return Self.scalarSegmentInfo(layer.transform.positionY.keyframes, segmentIndex: segmentIndex)
            case .scale:
                let kfs = layer.transform.scale.keyframes
                guard kfs.count >= 2 else { return nil }
                let idx = min(max(0, segmentIndex), kfs.count - 2)
                return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value.x - kfs[idx].value.x)
            case .scaleX:
                return Self.scalarSegmentInfo(layer.transform.scaleX.keyframes, segmentIndex: segmentIndex)
            case .scaleY:
                return Self.scalarSegmentInfo(layer.transform.scaleY.keyframes, segmentIndex: segmentIndex)
            case .rotation:
                return Self.scalarSegmentInfo(layer.transform.rotation.keyframes, segmentIndex: segmentIndex)
            case .anchorX:
                let kfs = layer.transform.anchorPoint.keyframes
                guard kfs.count >= 2 else { return nil }
                let idx = min(max(0, segmentIndex), kfs.count - 2)
                return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value.x - kfs[idx].value.x)
            case .anchorY:
                let kfs = layer.transform.anchorPoint.keyframes
                guard kfs.count >= 2 else { return nil }
                let idx = min(max(0, segmentIndex), kfs.count - 2)
                return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value.y - kfs[idx].value.y)
            case .opacity:
                return Self.scalarSegmentInfo(layer.transform.opacity.keyframes, segmentIndex: segmentIndex)
            }
        case .effectParameter(let fxID, let key, let component):
            guard let fx = layer.effects.first(where: { $0.id == fxID }),
                  let prop = fx.parameters[key],
                  prop.keyframes.count >= 2 else {
                return nil
            }
            let kfs = prop.keyframes
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            let dt = max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds)
            let dv = Self.propertyDelta(from: kfs[idx].value, to: kfs[idx + 1].value, component: component)
            return (kfs.count - 1, dt, dv)
        }
    }

    private var animatedMenuItems: [TargetMenuItem] {
        guard let layer = currentLayer else { return [] }
        var items: [TargetMenuItem] = []

        for channel in TransformCurveChannel.allCases {
            let count = EditorStore.transformKeyframeTimes(in: layer.transform, channel: channel).count
            if count > 0 {
                items.append(TargetMenuItem(
                    id: "anim.transform.\(channel.rawValue)",
                    title: channel.rawValue,
                    target: .transform(channel),
                    keyframeCount: count
                ))
            }
        }

        for fx in layer.effects {
            guard let desc = EffectRegistry.shared.descriptor(for: fx.effectID) else { continue }
            for param in desc.parameters where param.isAnimatable {
                let count = fx.parameters[param.key]?.keyframes.count ?? 0
                guard count > 0 else { continue }
                for (component, suffix) in Self.components(for: param.type) {
                    items.append(TargetMenuItem(
                        id: "anim.fx.\(fx.id.uuidString).\(param.key).\(component.rawValue)",
                        title: "\(desc.displayName) · \(param.displayName)\(suffix)",
                        target: .effectParameter(effectInstanceID: fx.id, parameterKey: param.key, component: component),
                        keyframeCount: count
                    ))
                }
            }
        }

        return items
    }

    private var effectMenuSections: [EffectMenuSection] {
        guard let layer = currentLayer else { return [] }
        return layer.effects.compactMap { fx in
            guard let desc = EffectRegistry.shared.descriptor(for: fx.effectID) else { return nil }
            var items: [TargetMenuItem] = []
            for param in desc.parameters where param.isAnimatable {
                let count = fx.parameters[param.key]?.keyframes.count ?? 0
                for (component, suffix) in Self.components(for: param.type) {
                    items.append(TargetMenuItem(
                        id: "fx.\(fx.id.uuidString).\(param.key).\(component.rawValue)",
                        title: "\(param.displayName)\(suffix)",
                        target: .effectParameter(effectInstanceID: fx.id, parameterKey: param.key, component: component),
                        keyframeCount: count
                    ))
                }
            }
            guard !items.isEmpty else { return nil }
            return EffectMenuSection(id: fx.id, title: desc.displayName, items: items)
        }
    }

    public var body: some View {
        VStack(spacing: 10) {
            headerBar
            targetAndModeRow
            keyframeTimelineBar
            interpolationModeBar
            graphCanvasContainer
            presetStrip
            bottomToolBar
        }
        .padding(14)
        .background(Color(red: 0.08, green: 0.08, blue: 0.10))
        .foregroundStyle(Color.white)
        .onAppear { loadCurveFromSelection() }
        .onChange(of: store.selectedLayerID) { _, _ in
            segmentIndex = 0
            loadCurveFromSelection()
        }
        .onChange(of: store.activeGraphTarget) { _, _ in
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
                        segmentInterpolation = .bezier
                        commitCurveToSelection(copied, interpolation: .bezier, label: "貼上貝茲曲線")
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
                        .foregroundStyle(Color.secondary)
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
                    let animated = animatedMenuItems
                    if !animated.isEmpty {
                        Section("已建立關鍵幀") {
                            ForEach(animated) { item in
                                Button("\(item.title) (◆ \(item.keyframeCount))") {
                                    store.activeGraphTarget = item.target
                                }
                            }
                        }
                    }

                    Section("變換 (Transform)") {
                        ForEach(TransformCurveChannel.allCases) { channel in
                            let count = currentLayer.map { EditorStore.transformKeyframeTimes(in: $0.transform, channel: channel).count } ?? 0
                            let label = count > 0 ? "\(channel.rawValue) (◆ \(count))" : channel.rawValue
                            Button(label) {
                                store.activeGraphTarget = .transform(channel)
                            }
                        }
                    }

                    ForEach(effectMenuSections) { section in
                        Section(section.title) {
                            ForEach(section.items) { item in
                                let label = item.keyframeCount > 0 ? "\(item.title) (◆ \(item.keyframeCount))" : item.title
                                Button(label) {
                                    store.activeGraphTarget = item.target
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("目標：\(activeTargetTitle)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.10), in: Capsule())
                }
                .foregroundStyle(Color.white)

                if let info = currentSegmentInfo, info.count > 1 {
                    Stepper("區段 \(min(segmentIndex + 1, info.count))/\(info.count)", value: $segmentIndex, in: 0...(info.count - 1))
                        .font(.caption)
                        .fixedSize()
                }

                Spacer()

                if isTransformTarget, let layer = currentLayer {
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
                } else if let badge = activeEffectBadge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.cyan.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.cyan)
                }
            }
        }
    }

    // MARK: - 關鍵幀迷你時間列

    private var keyframeTimelineBar: some View {
        let chips = activeKeyframeChips
        let hasKeyframes = !chips.isEmpty
        let localSec: Double = {
            guard let layer = currentLayer else { return 0.0 }
            return max(0.0, (store.playheadTime - layer.startTime).seconds)
        }()
        let isOnKeyframe = chips.contains { abs($0.time.seconds - localSec) < 0.005 }
        let hasPrev = chips.contains { $0.time.seconds < localSec - 0.005 }
        let hasNext = chips.contains { $0.time.seconds > localSec + 0.005 }

        return HStack(spacing: 6) {
            Button {
                stepKeyframe(next: false)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(!hasPrev)

            Button {
                toggleKeyframeAtPlayhead()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: isOnKeyframe ? "diamond.fill" : "diamond")
                        .font(.system(size: 9, weight: .bold))
                    Text(isOnKeyframe ? "- ◆" : "+ ◆")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(isOnKeyframe ? .yellow : .cyan)
            .disabled(currentLayer == nil)

            Button {
                stepKeyframe(next: true)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(!hasNext)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    if chips.isEmpty {
                        Text("尚無關鍵幀")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 4)
                    } else {
                        ForEach(chips) { chip in
                            let isAtPlayhead = abs(chip.time.seconds - localSec) < 0.005
                            let isSegmentStart = chips.count >= 2 && chip.index == min(max(0, segmentIndex), chips.count - 2)
                            Button {
                                guard let layer = currentLayer else { return }
                                store.playheadTime = max(.zero, layer.startTime + chip.time)
                                if chips.count >= 2 {
                                    segmentIndex = min(chip.index, chips.count - 2)
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "diamond.fill")
                                        .font(.system(size: 7))
                                        .foregroundStyle(isAtPlayhead ? Color.yellow : (isSegmentStart ? Color.cyan : Color.white.opacity(0.65)))
                                    Text(String(format: "%.2fs", chip.time.seconds))
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    isSegmentStart ? Color.cyan.opacity(0.20) : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(isAtPlayhead ? Color.yellow.opacity(0.85) : (isSegmentStart ? Color.cyan.opacity(0.7) : Color.white.opacity(0.12)), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if hasKeyframes {
                Button {
                    clearAllKeyframes()
                } label: {
                    Text("清除")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(.red)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 插值模式切換

    private var interpolationModeBar: some View {
        let hasSegment = currentSegmentInfo != nil
        return HStack(spacing: 6) {
            Text("插值")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.secondary)

            ForEach(Self.interpolationOptions, id: \.mode) { option in
                let isSelected = segmentInterpolation == option.mode
                Button {
                    segmentInterpolation = option.mode
                    commitInterpolationToSelection(option.mode)
                } label: {
                    Text(option.title)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? Color.cyan.opacity(0.26) : Color.white.opacity(0.07),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? Color.cyan : Color.white.opacity(0.14), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!hasSegment)
            }

            Spacer()

            if hasSegment, let info = currentSegmentInfo {
                Text(String(format: "Δt %.2fs · Δv %.2f", info.dt, info.dv))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Color.secondary)
            }
        }
    }

    // MARK: - 曲線畫布與防遮擋放大鏡

    private var graphCanvasContainer: some View {
        let dt = currentSegmentInfo?.dt ?? 1.0
        let dv = currentSegmentInfo?.dv ?? 100.0
        let speedHandles = GraphConverter.speedHandles(from: workingCurve, deltaValue: dv, deltaTime: dt)
        let speedSamples = GraphConverter.sampleSpeedProfile(deltaValue: dv, deltaTime: dt, curve: workingCurve, sampleCount: 64)
        let linearSpeed = dv / max(dt, 1e-6)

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

            let speedMax = max(abs(linearSpeed) * 2.5, speedSamples.map { abs($0.y) }.max() ?? 100.0, 1.0)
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

                        let p0 = toCanvas(0, 0)
                        let p3 = toCanvas(1, 1)

                        switch segmentInterpolation {
                        case .linear:
                            var linePath = Path()
                            linePath.move(to: p0)
                            linePath.addLine(to: p3)
                            context.stroke(linePath, with: .color(.cyan), lineWidth: 2.8)

                        case .hold:
                            let corner = CGPoint(x: p3.x, y: p0.y)
                            var stepPath = Path()
                            stepPath.move(to: p0)
                            stepPath.addLine(to: corner)
                            stepPath.addLine(to: p3)
                            context.stroke(stepPath, with: .color(.yellow), lineWidth: 2.8)

                        case .bezier:
                            var curvePath = Path()
                            curvePath.move(to: p0)
                            curvePath.addCurve(to: p3, control1: p1Pos, control2: p2Pos)
                            context.stroke(curvePath, with: .color(.cyan), lineWidth: 2.8)

                            var t1 = Path()
                            t1.move(to: p0)
                            t1.addLine(to: p1Pos)
                            context.stroke(t1, with: .color(.cyan.opacity(0.65)), lineWidth: 1.4)

                            var t2 = Path()
                            t2.move(to: p3)
                            t2.addLine(to: p2Pos)
                            context.stroke(t2, with: .color(.orange.opacity(0.65)), lineWidth: 1.4)
                        }
                    } else {
                        // 零速度基準線
                        let zeroY = speedToCanvas(0, 0).y
                        var zeroLine = Path()
                        zeroLine.move(to: CGPoint(x: plotRect.minX, y: zeroY))
                        zeroLine.addLine(to: CGPoint(x: plotRect.maxX, y: zeroY))
                        context.stroke(zeroLine, with: .color(.white.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))

                        switch segmentInterpolation {
                        case .linear:
                            let start = speedToCanvas(0, linearSpeed)
                            let end = speedToCanvas(dt, linearSpeed)
                            var fillPath = Path()
                            fillPath.move(to: CGPoint(x: start.x, y: zeroY))
                            fillPath.addLine(to: start)
                            fillPath.addLine(to: end)
                            fillPath.addLine(to: CGPoint(x: end.x, y: zeroY))
                            fillPath.closeSubpath()
                            context.fill(fillPath, with: .color(Color.mint.opacity(0.18)))

                            var linePath = Path()
                            linePath.move(to: start)
                            linePath.addLine(to: end)
                            context.stroke(linePath, with: .color(.mint), lineWidth: 2.6)

                        case .hold:
                            let start = speedToCanvas(0, 0)
                            let end = speedToCanvas(dt, 0)
                            var linePath = Path()
                            linePath.move(to: start)
                            linePath.addLine(to: end)
                            context.stroke(linePath, with: .color(.yellow), lineWidth: 2.6)

                        case .bezier:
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
                }

                if segmentInterpolation == .bezier {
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
                }

                // 左上角數值讀數
                VStack(alignment: .leading, spacing: 2) {
                    switch segmentInterpolation {
                    case .bezier:
                        Text(String(format: "Out: %.0f%%  In: %.0f%%", workingCurve.p1.x * 100, (1.0 - workingCurve.p2.x) * 100))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        Text(String(format: "P1(%.2f, %.2f)  P2(%.2f, %.2f)", workingCurve.p1.x, workingCurve.p1.y, workingCurve.p2.x, workingCurve.p2.y))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Color.secondary)
                    case .linear:
                        Text("Linear (等速線性)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        Text(String(format: "平均速度: %.2f /s", linearSpeed))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Color.secondary)
                    case .hold:
                        Text("Hold (定格跳變)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.yellow)
                        Text("於下一關鍵幀瞬間切換")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Color.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                .padding(8)
            }
        }
        .frame(minHeight: 200, maxHeight: 300)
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
                    .foregroundStyle(Color.cyan)
                Text("In \(inPct)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.orange)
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
                    let isSelected = segmentInterpolation == .bezier && workingCurve == preset.curve
                    Button {
                        workingCurve = preset.curve
                        segmentInterpolation = .bezier
                        commitCurveToSelection(preset.curve, interpolation: .bezier, label: "套用曲線預設 \(preset.title)")
                    } label: {
                        Text(preset.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Color.cyan.opacity(0.28) : Color.white.opacity(0.08),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.cyan : Color.white.opacity(0.14), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var bottomToolBar: some View {
        HStack(spacing: 10) {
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
            .disabled(segmentInterpolation != .bezier)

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

    // MARK: - 關鍵幀操作

    private func toggleKeyframeAtPlayhead() {
        guard let layer = currentLayer else { return }
        switch effectiveTarget {
        case .transform(let channel):
            store.toggleTransformKeyframe(layerID: layer.id, channel: channel)
        case .effectParameter(let fxID, let key, _):
            let defaultVal = defaultParameterValue(layer: layer, effectID: fxID, key: key)
            store.toggleEffectParameterKeyframe(layerID: layer.id, effectID: fxID, key: key, defaultValue: defaultVal)
        }
        loadCurveFromSelection()
    }

    private func stepKeyframe(next: Bool) {
        guard let layer = currentLayer else { return }
        switch effectiveTarget {
        case .transform(let channel):
            store.stepToTransformKeyframe(layerID: layer.id, channel: channel, next: next)
        case .effectParameter(let fxID, let key, _):
            store.stepToEffectParameterKeyframe(layerID: layer.id, effectID: fxID, key: key, next: next)
        }
    }

    private func clearAllKeyframes() {
        guard let layer = currentLayer else { return }
        switch effectiveTarget {
        case .transform(let channel):
            if !EditorStore.transformKeyframeTimes(in: layer.transform, channel: channel).isEmpty {
                store.toggleTransformAnimation(layerID: layer.id, channel: channel)
            }
        case .effectParameter(let fxID, let key, _):
            guard let fx = layer.effects.first(where: { $0.id == fxID }),
                  let prop = fx.parameters[key],
                  !prop.keyframes.isEmpty else {
                return
            }
            let defaultVal = defaultParameterValue(layer: layer, effectID: fxID, key: key)
            store.toggleEffectParameterAnimation(layerID: layer.id, effectID: fxID, key: key, defaultValue: defaultVal)
        }
        segmentIndex = 0
        loadCurveFromSelection()
    }

    private func defaultParameterValue(layer: Layer, effectID: UUID, key: String) -> PropertyValue {
        if let fx = layer.effects.first(where: { $0.id == effectID }),
           let desc = EffectRegistry.shared.descriptor(for: fx.effectID),
           let param = desc.parameters.first(where: { $0.key == key }) {
            return param.defaultValue
        }
        return .double(0.0)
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
        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX: applyLoaded(layer.transform.positionX.keyframes)
            case .positionY: applyLoaded(layer.transform.positionY.keyframes)
            case .scale: applyLoaded(layer.transform.scale.keyframes)
            case .scaleX: applyLoaded(layer.transform.scaleX.keyframes)
            case .scaleY: applyLoaded(layer.transform.scaleY.keyframes)
            case .rotation: applyLoaded(layer.transform.rotation.keyframes)
            case .anchorX, .anchorY: applyLoaded(layer.transform.anchorPoint.keyframes)
            case .opacity: applyLoaded(layer.transform.opacity.keyframes)
            }
        case .effectParameter(let fxID, let key, _):
            if let fx = layer.effects.first(where: { $0.id == fxID }),
               let prop = fx.parameters[key] {
                applyLoaded(prop.keyframes)
            }
        }
    }

    private func applyLoaded<T>(_ keyframes: [Keyframe<T>]) {
        guard keyframes.count >= 2 else { return }
        let idx = min(max(0, segmentIndex), keyframes.count - 2)
        let k0 = keyframes[idx]
        let k1 = keyframes[idx + 1]
        workingCurve = .fromInfluences(outInfluence: k0.outInfluence, inInfluence: k1.inInfluence)
        handleLock = k0.handleLock == .broken ? .broken : .smooth
        segmentInterpolation = k0.interpolation
    }

    private func commitCurveToSelection(_ curve: CubicBezierCurve, interpolation: KeyframeInterpolation, label: String) {
        guard let layerID = store.selectedLayerID else { return }
        store.document.mutate(label: label) { proj in
            writeCurve(curve, interpolation: interpolation, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func commitInterpolationToSelection(_ mode: KeyframeInterpolation) {
        guard let layerID = store.selectedLayerID else { return }
        store.document.mutate(label: "切換插值模式") { proj in
            writeInterpolation(mode, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func applyCurveContinuous(_ curve: CubicBezierCurve) {
        guard let layerID = store.selectedLayerID else { return }
        store.document.applyContinuousEdit { proj in
            writeCurve(curve, interpolation: .bezier, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func writeCurve(_ curve: CubicBezierCurve, interpolation: KeyframeInterpolation, into proj: inout Project, layerID: UUID) {
        guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
              let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else { return }
        let outInf = curve.p1
        let inInf = Vec2(x: (1.0 - curve.p2.x).clamped(to: 0.0...1.0), y: curve.p2.y)

        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .positionY: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .scale: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .scaleX: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .scaleY: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .rotation: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .anchorX, .anchorY: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .opacity: Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            }
        case .effectParameter(let fxID, let key, _):
            guard let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == fxID }),
                  var prop = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] else {
                return
            }
            Self.updateSegment(&prop.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = prop
        }
    }

    private func writeInterpolation(_ mode: KeyframeInterpolation, into proj: inout Project, layerID: UUID) {
        guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
              let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else { return }

        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes, index: segmentIndex, mode: mode)
            case .positionY: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes, index: segmentIndex, mode: mode)
            case .scale: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, mode: mode)
            case .scaleX: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes, index: segmentIndex, mode: mode)
            case .scaleY: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes, index: segmentIndex, mode: mode)
            case .rotation: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes, index: segmentIndex, mode: mode)
            case .anchorX, .anchorY: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.keyframes, index: segmentIndex, mode: mode)
            case .opacity: Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes, index: segmentIndex, mode: mode)
            }
        case .effectParameter(let fxID, let key, _):
            guard let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == fxID }),
                  var prop = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] else {
                return
            }
            Self.updateSegmentInterpolation(&prop.keyframes, index: segmentIndex, mode: mode)
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = prop
        }
    }

    private func updateHandleLockOnSelection(_ mode: HandleLockMode) {
        guard let layerID = store.selectedLayerID else { return }
        handleLock = mode
        store.document.mutate(label: "切換手把鎖定") { proj in
            writeCurve(workingCurve, interpolation: segmentInterpolation, into: &proj, layerID: layerID)
        }
        store.document = store.document
    }

    private func insertStarterKeyframes() {
        guard let layer = currentLayer else { return }
        let target = effectiveTarget
        if case .transform(let channel) = target {
            if channel == .positionX || channel == .positionY {
                store.setSeparateDimensions(layerID: layer.id, enabled: true)
            } else if channel == .scaleX || channel == .scaleY {
                store.setSeparateScaleDimensions(layerID: layer.id, enabled: true)
            }
        }

        // 統一使用圖層本地時間，避免入點不為 0 時關鍵幀錯位
        let t0 = max(.zero, layer.inPoint - layer.startTime)
        let localOut = max(t0.seconds + 0.1, (layer.outPoint - layer.startTime).seconds)
        let t1 = RationalTime.fromSeconds(min(localOut, t0.seconds + 1.0))
        let outInf = workingCurve.p1
        let inInf = Vec2(x: (1.0 - workingCurve.p2.x).clamped(to: 0.0...1.0), y: workingCurve.p2.y)

        store.document.mutate(label: "建立起終關鍵幀") { proj in
            guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layer.id }) else { return }

            switch target {
            case .transform(let channel):
                switch channel {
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
                case .anchorX:
                    let current = proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.staticValue
                    proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.keyframes = [
                        Keyframe(time: t0, value: current, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                        Keyframe(time: t1, value: Vec2(x: current.x + 120.0, y: current.y), interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                    ]
                case .anchorY:
                    let current = proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.staticValue
                    proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.keyframes = [
                        Keyframe(time: t0, value: current, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                        Keyframe(time: t1, value: Vec2(x: current.x, y: current.y + 120.0), interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                    ]
                case .opacity:
                    proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes = [
                        Keyframe(time: t0, value: 0, interpolation: .bezier, handleLock: handleLock, outInfluence: outInf),
                        Keyframe(time: t1, value: 100, interpolation: .bezier, handleLock: handleLock, inInfluence: inInf)
                    ]
                }

            case .effectParameter(let fxID, let key, let component):
                guard let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == fxID }),
                      let desc = EffectRegistry.shared.descriptor(for: proj.compositions[cIdx].layers[lIdx].effects[eIdx].effectID),
                      let param = desc.parameters.first(where: { $0.key == key }) else {
                    return
                }
                let existing = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key]
                let baseVal = existing?.staticValue ?? param.defaultValue
                let (v0, v1, interp) = Self.starterValues(for: param, baseValue: baseVal, component: component)
                var prop = existing ?? AnimatableProperty(staticValue: param.defaultValue)
                prop.keyframes = [
                    Keyframe(time: t0, value: v0, interpolation: interp, handleLock: handleLock, outInfluence: outInf),
                    Keyframe(time: t1, value: v1, interpolation: interp, handleLock: handleLock, inInfluence: inInf)
                ]
                proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = prop
                segmentInterpolation = interp
            }
        }
        store.document = store.document
        loadCurveFromSelection()
    }

    // MARK: - 靜態輔助函式

    private static func scalarSegmentInfo(_ kfs: [Keyframe<Double>], segmentIndex: Int) -> (count: Int, dt: Double, dv: Double)? {
        guard kfs.count >= 2 else { return nil }
        let idx = min(max(0, segmentIndex), kfs.count - 2)
        return (kfs.count - 1, max(0.01, kfs[idx + 1].time.seconds - kfs[idx].time.seconds), kfs[idx + 1].value - kfs[idx].value)
    }

    private static func propertyDelta(from a: PropertyValue, to b: PropertyValue, component: EffectParameterComponent) -> Double {
        switch (a, b) {
        case (.double(let va), .double(let vb)):
            return vb - va
        case (.vec2(let va), .vec2(let vb)):
            return component == .y ? (vb.y - va.y) : (vb.x - va.x)
        case (.vec3(let va), .vec3(let vb)):
            switch component {
            case .y: return vb.y - va.y
            case .z: return vb.z - va.z
            case .x, .scalar: return vb.x - va.x
            }
        case (.color(let ca), .color(let cb)):
            let dist = hypot(hypot(cb.r - ca.r, cb.g - ca.g), hypot(cb.b - ca.b, cb.a - ca.a)) * 100.0
            return abs(dist) < 1e-4 ? 100.0 : dist
        default:
            return 1.0
        }
    }

    private static func updateSegment<T>(
        _ kfs: inout [Keyframe<T>],
        index segmentIndex: Int,
        interpolation: KeyframeInterpolation,
        outInf: Vec2,
        inInf: Vec2,
        handleLock: HandleLockMode
    ) {
        guard kfs.count >= 2 else { return }
        let idx = min(max(0, segmentIndex), kfs.count - 2)
        kfs[idx].interpolation = interpolation
        kfs[idx].outInfluence = outInf
        kfs[idx + 1].inInfluence = inInf
        kfs[idx].handleLock = handleLock
    }

    private static func updateSegmentInterpolation<T>(
        _ kfs: inout [Keyframe<T>],
        index segmentIndex: Int,
        mode: KeyframeInterpolation
    ) {
        guard kfs.count >= 2 else { return }
        let idx = min(max(0, segmentIndex), kfs.count - 2)
        kfs[idx].interpolation = mode
    }

    private static func components(for type: ParameterType) -> [(EffectParameterComponent, String)] {
        switch type {
        case .vec2:
            return [(.x, " X"), (.y, " Y")]
        case .vec3:
            return [(.x, " R"), (.y, " G"), (.z, " B")]
        default:
            return [(.scalar, "")]
        }
    }

    private static func componentSuffix(for type: ParameterType, component: EffectParameterComponent) -> String {
        switch type {
        case .vec2:
            return component == .y ? " Y" : " X"
        case .vec3:
            switch component {
            case .y: return " G"
            case .z: return " B"
            case .x, .scalar: return " R"
            }
        default:
            return ""
        }
    }

    private static func starterValues(
        for param: ParameterDescriptor,
        baseValue: PropertyValue,
        component: EffectParameterComponent
    ) -> (PropertyValue, PropertyValue, KeyframeInterpolation) {
        let minV = param.minValue ?? 0.0
        let maxV = param.maxValue ?? (minV + 1.0)
        let span = max(0.01, maxV - minV)

        switch baseValue {
        case .double(let current):
            let delta = span * 0.4
            let target = (current + delta <= maxV) ? (current + delta) : max(minV, current - delta)
            let resolved = abs(target - current) < 1e-6 ? maxV : target
            return (.double(current), .double(resolved), .bezier)

        case .vec2(let current):
            let step = (abs(current.x) <= 2.0 && abs(current.y) <= 2.0) ? 0.25 : span * 0.25
            var end = current
            if component == .y {
                end.y = current.y + step
            } else {
                end.x = current.x + step
            }
            return (.vec2(current), .vec2(end), .bezier)

        case .vec3(let current):
            let step = span * 0.35
            var end = current
            switch component {
            case .y: end.y = (current.y + step <= maxV) ? (current.y + step) : max(minV, current.y - step)
            case .z: end.z = (current.z + step <= maxV) ? (current.z + step) : max(minV, current.z - step)
            case .x, .scalar: end.x = (current.x + step <= maxV) ? (current.x + step) : max(minV, current.x - step)
            }
            return (.vec3(current), .vec3(end), .bezier)

        case .color(let current):
            let alt = RGBA(
                r: current.r > 0.5 ? 0.15 : 1.0,
                g: current.g > 0.5 ? 0.35 : 0.85,
                b: current.b > 0.5 ? 0.85 : 1.0,
                a: current.a
            )
            return (.color(current), .color(alt), .bezier)

        case .bool(let current):
            return (.bool(current), .bool(!current), .hold)

        case .enumIndex(let current):
            let opts = param.enumOptions ?? []
            let next = opts.first(where: { $0 != current }) ?? current
            return (.enumIndex(current), .enumIndex(next), .hold)

        case .path, .resourceRef:
            return (baseValue, baseValue, .hold)
        }
    }
}
#endif
