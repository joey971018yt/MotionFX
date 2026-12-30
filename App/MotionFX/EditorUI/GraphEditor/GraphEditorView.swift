import Foundation
import CurveMath
import EditorCore
import EffectRegistry

#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

fileprivate enum GraphActiveHandle: Sendable {
    case p1
    case p2
}

fileprivate struct GraphPresetItem: Identifiable, Sendable {
    let id: String
    let title: String
    let curve: CubicBezierCurve
}

fileprivate struct GraphInterpolationOption: Identifiable, Sendable {
    let mode: KeyframeInterpolation
    let title: String
    var id: KeyframeInterpolation { mode }
}

fileprivate struct GraphKeyframeChip: Identifiable, Sendable {
    let id: UUID
    let index: Int
    let time: RationalTime
}

fileprivate struct GraphSegmentDetail: Sendable {
    let count: Int
    let index: Int
    let startCompTime: Double
    let endCompTime: Double
    let startValue: Double
    let endValue: Double

    var dt: Double { max(0.01, endCompTime - startCompTime) }
    var dv: Double { endValue - startValue }
}

fileprivate struct GraphTargetMenuItem: Identifiable, Sendable {
    let id: String
    let title: String
    let target: GraphCurveTarget
    let keyframeCount: Int
}

fileprivate struct GraphEffectMenuSection: Identifiable, Sendable {
    let id: UUID
    let title: String
    let items: [GraphTargetMenuItem]
}

fileprivate let graphEditorPresets: [GraphPresetItem] = [
    GraphPresetItem(id: "linear", title: "Linear", curve: .linear),
    GraphPresetItem(id: "easyEase", title: "EasyEase", curve: .easyEase),
    GraphPresetItem(id: "easeIn", title: "EaseIn", curve: .easeIn),
    GraphPresetItem(id: "easeOut", title: "EaseOut", curve: .easeOut),
    GraphPresetItem(id: "fastOut", title: "FastOut", curve: .fastOutSlowIn),
    GraphPresetItem(id: "expoOut", title: "ExpoOut", curve: .expoOut),
    GraphPresetItem(id: "overshoot", title: "Overshoot", curve: .overshoot),
    GraphPresetItem(id: "anticipate", title: "Anticipate", curve: .anticipate)
]

fileprivate let graphEditorInterpolationOptions: [GraphInterpolationOption] = [
    GraphInterpolationOption(mode: .bezier, title: "貝茲"),
    GraphInterpolationOption(mode: .linear, title: "線性"),
    GraphInterpolationOption(mode: .hold, title: "定格")
]

/// Value / Speed Graph 曲線編輯器。
/// 所有主要區塊拆為非泛型具體 `private struct ...: View`，避免單一 View 泛類型嵌套過深導致 Swift runtime `TypeDecoder` 堆疊溢位。
@MainActor
public struct GraphEditorView: View {
    public enum GraphMode: String, CaseIterable, Sendable {
        case value = "Value Graph"
        case speed = "Speed Graph"
    }

    @Bindable private var store: EditorStore

    @State private var graphMode: GraphMode = .value
    @State private var segmentInterpolation: KeyframeInterpolation = .bezier
    @State private var handleLock: HandleLockMode = .smooth
    @State private var segmentIndex: Int = 0
    @State private var workingCurve: CubicBezierCurve = .easyEase
    @State private var activeHandle: GraphActiveHandle?
    @State private var dragPointInCanvas: CGPoint = .zero
    @State private var isDragging: Bool = false

    @State private var isScrubbingMiniTimeline: Bool = false
    @State private var miniTimelineSnapTime: Double?
    @State private var lastMiniTimelineSnapTime: Double?
    @State private var isValueSliderDragging: Bool = false
    @State private var valueSliderEditingTransform: Bool = true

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


    private var isPositionTarget: Bool {
        switch effectiveTarget {
        case .transform(let ch):
            return ch == .positionX || ch == .positionY
        case .effectParameter:
            return false
        }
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
            let suffix = GraphEditorView.componentSuffix(for: param.type, component: component)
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

    private var activeKeyframeChips: [GraphKeyframeChip] {
        guard let layer = currentLayer else { return [] }
        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX:
                if !layer.transform.separateDimensions && !layer.transform.position.keyframes.isEmpty {
                    return layer.transform.position.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
                }
                return layer.transform.positionX.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .positionY:
                if !layer.transform.separateDimensions && !layer.transform.position.keyframes.isEmpty {
                    return layer.transform.position.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
                }
                return layer.transform.positionY.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .scale:
                return layer.transform.scale.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .scaleX:
                if !layer.transform.separateScaleDimensions && !layer.transform.scale.keyframes.isEmpty {
                    return layer.transform.scale.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
                }
                return layer.transform.scaleX.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .scaleY:
                if !layer.transform.separateScaleDimensions && !layer.transform.scale.keyframes.isEmpty {
                    return layer.transform.scale.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
                }
                return layer.transform.scaleY.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .rotation:
                return layer.transform.rotation.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .anchorX, .anchorY:
                return layer.transform.anchorPoint.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            case .opacity:
                return layer.transform.opacity.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
            }
        case .effectParameter(let fxID, let key, _):
            guard let fx = layer.effects.first(where: { $0.id == fxID }),
                  let prop = fx.parameters[key] else {
                return []
            }
            return prop.keyframes.enumerated().map { GraphKeyframeChip(id: $0.element.id, index: $0.offset, time: $0.element.time) }
        }
    }

    private var currentSegmentDetail: GraphSegmentDetail? {
        guard let layer = currentLayer else { return nil }
        let startOffset = layer.startTime.seconds
        switch effectiveTarget {
        case .transform(let channel):
            switch channel {
            case .positionX:
                if !layer.transform.separateDimensions && !layer.transform.position.keyframes.isEmpty {
                    return GraphEditorView.vec2SegmentDetail(layer.transform.position.keyframes, startOffset: startOffset, segmentIndex: segmentIndex, useY: false)
                }
                return GraphEditorView.scalarSegmentDetail(layer.transform.positionX.keyframes, startOffset: startOffset, segmentIndex: segmentIndex)
            case .positionY:
                if !layer.transform.separateDimensions && !layer.transform.position.keyframes.isEmpty {
                    return GraphEditorView.vec2SegmentDetail(layer.transform.position.keyframes, startOffset: startOffset, segmentIndex: segmentIndex, useY: true)
                }
                return GraphEditorView.scalarSegmentDetail(layer.transform.positionY.keyframes, startOffset: startOffset, segmentIndex: segmentIndex)
            case .scale:
                return GraphEditorView.vec2SegmentDetail(layer.transform.scale.keyframes, startOffset: startOffset, segmentIndex: segmentIndex, useY: false)
            case .scaleX:
                if !layer.transform.separateScaleDimensions && !layer.transform.scale.keyframes.isEmpty {
                    return GraphEditorView.vec2SegmentDetail(layer.transform.scale.keyframes, startOffset: startOffset, segmentIndex: segmentIndex, useY: false)
                }
                return GraphEditorView.scalarSegmentDetail(layer.transform.scaleX.keyframes, startOffset: startOffset, segmentIndex: segmentIndex)
            case .scaleY:
                if !layer.transform.separateScaleDimensions && !layer.transform.scale.keyframes.isEmpty {
                    return GraphEditorView.vec2SegmentDetail(layer.transform.scale.keyframes, startOffset: startOffset, segmentIndex: segmentIndex, useY: true)
                }
                return GraphEditorView.scalarSegmentDetail(layer.transform.scaleY.keyframes, startOffset: startOffset, segmentIndex: segmentIndex)
            case .rotation:
                return GraphEditorView.scalarSegmentDetail(layer.transform.rotation.keyframes, startOffset: startOffset, segmentIndex: segmentIndex)
            case .anchorX, .anchorY:
                let kfs = layer.transform.anchorPoint.keyframes
                guard kfs.count >= 2 else { return nil }
                let idx = min(max(0, segmentIndex), kfs.count - 2)
                let t0 = startOffset + kfs[idx].time.seconds
                let t1 = startOffset + kfs[idx + 1].time.seconds
                let v0 = store.evaluatedScalarValue(for: layer, target: .transform(channel), at: .fromSeconds(t0))
                let v1 = store.evaluatedScalarValue(for: layer, target: .transform(channel), at: .fromSeconds(t1))
                return GraphSegmentDetail(
                    count: kfs.count - 1,
                    index: idx,
                    startCompTime: t0,
                    endCompTime: t1,
                    startValue: v0,
                    endValue: v1
                )
            case .opacity:
                return GraphEditorView.scalarSegmentDetail(layer.transform.opacity.keyframes, startOffset: startOffset, segmentIndex: segmentIndex)
            }
        case .effectParameter(let fxID, let key, let component):
            guard let fx = layer.effects.first(where: { $0.id == fxID }),
                  let prop = fx.parameters[key],
                  prop.keyframes.count >= 2 else {
                return nil
            }
            let kfs = prop.keyframes
            let idx = min(max(0, segmentIndex), kfs.count - 2)
            let t0 = startOffset + kfs[idx].time.seconds
            let t1 = startOffset + kfs[idx + 1].time.seconds
            let (v0, v1) = GraphEditorView.propertySegmentValues(from: kfs[idx].value, to: kfs[idx + 1].value, component: component)
            return GraphSegmentDetail(
                count: kfs.count - 1,
                index: idx,
                startCompTime: t0,
                endCompTime: t1,
                startValue: v0,
                endValue: v1
            )
        }
    }

    private var shouldShowTargetSecondaryRow: Bool {
        if let info = currentSegmentDetail, info.count > 1 { return true }
        if currentLayer != nil && (isPositionTarget || isScaleTarget) { return true }
        if activeEffectBadge != nil { return true }
        return false
    }

    private var animatedMenuItems: [GraphTargetMenuItem] {
        guard let layer = currentLayer else { return [] }
        var items: [GraphTargetMenuItem] = []

        for channel in TransformCurveChannel.allCases {
            let count = GraphEditorView.keyframeCount(in: layer.transform, channel: channel)
            if count > 0 {
                items.append(GraphTargetMenuItem(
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
                for (component, suffix) in GraphEditorView.components(for: param.type) {
                    items.append(GraphTargetMenuItem(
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

    private var effectMenuSections: [GraphEffectMenuSection] {
        guard let layer = currentLayer else { return [] }
        return layer.effects.compactMap { fx in
            guard let desc = EffectRegistry.shared.descriptor(for: fx.effectID) else { return nil }
            var items: [GraphTargetMenuItem] = []
            for param in desc.parameters where param.isAnimatable {
                let count = fx.parameters[param.key]?.keyframes.count ?? 0
                for (component, suffix) in GraphEditorView.components(for: param.type) {
                    items.append(GraphTargetMenuItem(
                        id: "fx.\(fx.id.uuidString).\(param.key).\(component.rawValue)",
                        title: "\(param.displayName)\(suffix)",
                        target: .effectParameter(effectInstanceID: fx.id, parameterKey: param.key, component: component),
                        keyframeCount: count
                    ))
                }
            }
            guard !items.isEmpty else { return nil }
            return GraphEffectMenuSection(id: fx.id, title: desc.displayName, items: items)
        }
    }


    public var body: some View {
        VStack(spacing: 0) {
            GraphEditorMiniTimelineSection(
                target: effectiveTarget,
                targetTitle: activeTargetTitle,
                store: store,
                currentLayer: currentLayer,
                activeKeyframeChips: activeKeyframeChips,
                segmentIndex: $segmentIndex,
                isScrubbingMiniTimeline: $isScrubbingMiniTimeline,
                miniTimelineSnapTime: $miniTimelineSnapTime,
                lastMiniTimelineSnapTime: $lastMiniTimelineSnapTime,
                onReloadCurve: loadCurveFromSelection,
                onLightHaptic: triggerLightHaptic
            )
            .padding(.horizontal, 10)
            .padding(.top, 6)
            controls
        }
        .background(Studio.panel)
        .foregroundStyle(Color.white)
        .onChange(of: store.project.updatedAt) { _, _ in
            if !isDragging { loadCurveFromSelection() }
        }
    }

    private var controls: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 10) {
                GraphEditorHeaderBar(
                    store: store,
                    currentLayer: currentLayer,
                    workingCurve: $workingCurve,
                    segmentInterpolation: $segmentInterpolation,
                    onCommitCurve: { curve, interp, label in
                        commitCurveToSelection(curve, interpolation: interp, label: label)
                    }
                )

                GraphEditorTargetAndModeRow(
                    store: store,
                    graphMode: $graphMode,
                    segmentIndex: $segmentIndex,
                    currentLayer: currentLayer,
                    activeTargetTitle: activeTargetTitle,
                    activeKeyframeCount: activeKeyframeChips.count,
                    animatedMenuItems: animatedMenuItems,
                    effectMenuSections: effectMenuSections,
                    currentSegmentDetail: currentSegmentDetail,
                    shouldShowTargetSecondaryRow: shouldShowTargetSecondaryRow,
                    isPositionTarget: isPositionTarget,
                    isScaleTarget: isScaleTarget,
                    activeEffectBadge: activeEffectBadge,
                    onReloadCurve: loadCurveFromSelection
                )

                if let layer = currentLayer {
                    GraphEditorValueControlSection(
                        store: store,
                        layer: layer,
                        effectiveTarget: effectiveTarget,
                        activeTargetTitle: activeTargetTitle,
                        isTransformTarget: isTransformTarget,
                        activeKeyframeChips: activeKeyframeChips,
                        isValueSliderDragging: $isValueSliderDragging,
                        valueSliderEditingTransform: $valueSliderEditingTransform,
                        onClampSegment: clampSegmentIndexIfNeeded,
                        onReloadCurve: loadCurveFromSelection,
                        onFocusSegment: focusSegmentForCurrentPlayhead,
                        onClearAllKeyframes: clearAllKeyframes,
                        onLightHaptic: triggerLightHaptic
                    )
                }

                GraphEditorCanvasSection(
                    store: store,
                    graphMode: graphMode,
                    segmentInterpolation: segmentInterpolation,
                    workingCurve: workingCurve,
                    activeHandle: activeHandle,
                    dragPointInCanvas: dragPointInCanvas,
                    isDragging: isDragging,
                    currentLayer: currentLayer,
                    effectiveTarget: effectiveTarget,
                    currentSegmentDetail: currentSegmentDetail,
                    onHandleDragChanged: handleDragChanged,
                    onHandleDragEnded: handleDragEnded
                )

                GraphEditorFooterSection(
                    segmentInterpolation: $segmentInterpolation,
                    handleLock: $handleLock,
                    workingCurve: $workingCurve,
                    currentSegmentDetail: currentSegmentDetail,
                    hasCurrentLayer: currentLayer != nil,
                    activeKeyframeCount: activeKeyframeChips.count,
                    onCommitInterpolation: commitInterpolationToSelection,
                    onInsertStarterKeyframes: insertStarterKeyframes,
                    onCommitCurve: { curve, interp, label in
                        commitCurveToSelection(curve, interpolation: interp, label: label)
                    },
                    onUpdateHandleLock: updateHandleLockOnSelection
                )
            }
            .padding(14)
        }
        .scrollDisabled(isDragging || isScrubbingMiniTimeline)
        .background(Studio.panel)
        .foregroundStyle(Color.white)
        .onAppear {
            focusSegmentForCurrentPlayhead()
            clampSegmentIndexIfNeeded()
            loadCurveFromSelection()
        }
        .onChange(of: store.selectedLayerID) { _, _ in
            segmentIndex = 0
            loadCurveFromSelection()
        }
        .onChange(of: store.activeGraphTarget) { _, _ in
            segmentIndex = 0
            loadCurveFromSelection()
        }
        .onChange(of: segmentIndex) { _, _ in
            loadCurveFromSelection()
        }
        .onChange(of: activeKeyframeChips.count) { _, _ in
            guard !isDragging else { return }
            clampSegmentIndexIfNeeded()
            loadCurveFromSelection()
        }
    }

    private func focusSegmentForCurrentPlayhead() {
        guard let layer = currentLayer else { return }
        let chips = activeKeyframeChips
        guard chips.count >= 2 else { return }
        let localSec = max(0.0, (store.playheadTime - layer.startTime).seconds)
        if let matched = chips.first(where: { abs($0.time.seconds - localSec) < 0.015 }) {
            segmentIndex = min(matched.index, chips.count - 2)
            loadCurveFromSelection()
        } else if let containing = graphSegmentIndex(containing: store.playheadTime.seconds, layer: layer, chips: chips) {
            segmentIndex = containing
            loadCurveFromSelection()
        }
    }

    private func clampSegmentIndexIfNeeded() {
        let count = activeKeyframeChips.count
        if count < 2 {
            segmentIndex = 0
        } else if segmentIndex > count - 2 {
            segmentIndex = count - 2
        } else if segmentIndex < 0 {
            segmentIndex = 0
        }
    }

    private func triggerLightHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    private func clearAllKeyframes() {
        guard let layer = currentLayer else { return }
        switch effectiveTarget {
        case .transform(let channel):
            if (channel == .positionX || channel == .positionY),
               !layer.transform.separateDimensions,
               !layer.transform.position.keyframes.isEmpty {
                let localTime = max(.zero, store.playheadTime - layer.startTime)
                store.document.mutate(label: "清除關鍵幀") { proj in
                    guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layer.id }) else { return }
                    let evaluated = proj.compositions[cIdx].layers[lIdx].transform.position.evaluate(at: localTime)
                    proj.compositions[cIdx].layers[lIdx].transform.position.staticValue = evaluated
                    proj.compositions[cIdx].layers[lIdx].transform.position.keyframes = []
                }
                store.document = store.document
            } else if (channel == .scaleX || channel == .scaleY),
                      !layer.transform.separateScaleDimensions,
                      !layer.transform.scale.keyframes.isEmpty {
                let localTime = max(.zero, store.playheadTime - layer.startTime)
                store.document.mutate(label: "清除關鍵幀") { proj in
                    guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layer.id }) else { return }
                    let evaluated = proj.compositions[cIdx].layers[lIdx].transform.scale.evaluate(at: localTime)
                    proj.compositions[cIdx].layers[lIdx].transform.scale.staticValue = evaluated
                    proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes = []
                }
                store.document = store.document
            } else if !EditorStore.transformKeyframeTimes(in: layer.transform, channel: channel).isEmpty {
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
        handle: GraphActiveHandle,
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
            case .positionX, .positionY:
                if !layer.transform.separateDimensions && !layer.transform.position.keyframes.isEmpty {
                    applyLoaded(layer.transform.position.keyframes)
                } else if channel == .positionX {
                    applyLoaded(layer.transform.positionX.keyframes)
                } else {
                    applyLoaded(layer.transform.positionY.keyframes)
                }
            case .scale:
                applyLoaded(layer.transform.scale.keyframes)
            case .scaleX, .scaleY:
                if !layer.transform.separateScaleDimensions && !layer.transform.scale.keyframes.isEmpty {
                    applyLoaded(layer.transform.scale.keyframes)
                } else if channel == .scaleX {
                    applyLoaded(layer.transform.scaleX.keyframes)
                } else {
                    applyLoaded(layer.transform.scaleY.keyframes)
                }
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
            case .positionX:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateDimensions && !proj.compositions[cIdx].layers[lIdx].transform.position.keyframes.isEmpty {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.position.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                } else {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                }
            case .positionY:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateDimensions && !proj.compositions[cIdx].layers[lIdx].transform.position.keyframes.isEmpty {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.position.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                } else {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                }
            case .scale:
                Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
            case .scaleX:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateScaleDimensions && !proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes.isEmpty {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                } else {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                }
            case .scaleY:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateScaleDimensions && !proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes.isEmpty {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                } else {
                    Self.updateSegment(&proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes, index: segmentIndex, interpolation: interpolation, outInf: outInf, inInf: inInf, handleLock: handleLock)
                }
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
            case .positionX:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateDimensions && !proj.compositions[cIdx].layers[lIdx].transform.position.keyframes.isEmpty {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.position.keyframes, index: segmentIndex, mode: mode)
                } else {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.positionX.keyframes, index: segmentIndex, mode: mode)
                }
            case .positionY:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateDimensions && !proj.compositions[cIdx].layers[lIdx].transform.position.keyframes.isEmpty {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.position.keyframes, index: segmentIndex, mode: mode)
                } else {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.positionY.keyframes, index: segmentIndex, mode: mode)
                }
            case .scale:
                Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, mode: mode)
            case .scaleX:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateScaleDimensions && !proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes.isEmpty {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, mode: mode)
                } else {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scaleX.keyframes, index: segmentIndex, mode: mode)
                }
            case .scaleY:
                if !proj.compositions[cIdx].layers[lIdx].transform.separateScaleDimensions && !proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes.isEmpty {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scale.keyframes, index: segmentIndex, mode: mode)
                } else {
                    Self.updateSegmentInterpolation(&proj.compositions[cIdx].layers[lIdx].transform.scaleY.keyframes, index: segmentIndex, mode: mode)
                }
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
        segmentIndex = 0
        let compT0 = layer.startTime.seconds + t0.seconds
        let compT1 = layer.startTime.seconds + t1.seconds
        if store.playheadTime.seconds < compT0 || store.playheadTime.seconds > compT1 {
            store.playheadTime = .fromSeconds((compT0 + compT1) * 0.5)
        }
        loadCurveFromSelection()
        triggerLightHaptic()
    }

    // MARK: - 靜態輔助函式

    fileprivate static func keyframeCount(in transform: TransformState, channel: TransformCurveChannel) -> Int {
        switch channel {
        case .positionX, .positionY:
            if !transform.separateDimensions && !transform.position.keyframes.isEmpty {
                return transform.position.keyframes.count
            }
            return channel == .positionX ? transform.positionX.keyframes.count : transform.positionY.keyframes.count
        case .scale:
            return transform.scale.keyframes.count
        case .scaleX, .scaleY:
            if !transform.separateScaleDimensions && !transform.scale.keyframes.isEmpty {
                return transform.scale.keyframes.count
            }
            return channel == .scaleX ? transform.scaleX.keyframes.count : transform.scaleY.keyframes.count
        case .rotation:
            return transform.rotation.keyframes.count
        case .anchorX, .anchorY:
            return transform.anchorPoint.keyframes.count
        case .opacity:
            return transform.opacity.keyframes.count
        }
    }

    private static func scalarSegmentDetail(
        _ kfs: [Keyframe<Double>],
        startOffset: Double,
        segmentIndex: Int
    ) -> GraphSegmentDetail? {
        guard kfs.count >= 2 else { return nil }
        let idx = min(max(0, segmentIndex), kfs.count - 2)
        return GraphSegmentDetail(
            count: kfs.count - 1,
            index: idx,
            startCompTime: startOffset + kfs[idx].time.seconds,
            endCompTime: startOffset + kfs[idx + 1].time.seconds,
            startValue: kfs[idx].value,
            endValue: kfs[idx + 1].value
        )
    }

    private static func vec2SegmentDetail(
        _ kfs: [Keyframe<Vec2>],
        startOffset: Double,
        segmentIndex: Int,
        useY: Bool
    ) -> GraphSegmentDetail? {
        guard kfs.count >= 2 else { return nil }
        let idx = min(max(0, segmentIndex), kfs.count - 2)
        let v0 = useY ? kfs[idx].value.y : kfs[idx].value.x
        let v1 = useY ? kfs[idx + 1].value.y : kfs[idx + 1].value.x
        return GraphSegmentDetail(
            count: kfs.count - 1,
            index: idx,
            startCompTime: startOffset + kfs[idx].time.seconds,
            endCompTime: startOffset + kfs[idx + 1].time.seconds,
            startValue: v0,
            endValue: v1
        )
    }

    private static func propertySegmentValues(
        from a: PropertyValue,
        to b: PropertyValue,
        component: EffectParameterComponent
    ) -> (Double, Double) {
        switch (a, b) {
        case (.double(let va), .double(let vb)):
            return (va, vb)
        case (.vec2(let va), .vec2(let vb)):
            return component == .y ? (va.y, vb.y) : (va.x, vb.x)
        case (.vec3(let va), .vec3(let vb)):
            switch component {
            case .y: return (va.y, vb.y)
            case .z: return (va.z, vb.z)
            case .x, .scalar: return (va.x, vb.x)
            }
        case (.color(let ca), .color(let cb)):
            let dist = hypot(hypot(cb.r - ca.r, cb.g - ca.g), hypot(cb.b - ca.b, cb.a - ca.a)) * 100.0
            return (0.0, abs(dist) < 1e-4 ? 100.0 : dist)
        case (.bool(let ba), .bool(let bb)):
            return (ba ? 1.0 : 0.0, bb ? 1.0 : 0.0)
        case (.enumIndex(let ea), .enumIndex(let eb)):
            return (0.0, ea == eb ? 0.0 : 1.0)
        default:
            return (0.0, 1.0)
        }
    }

    fileprivate static func formattedScalarValue(_ value: Double, unit: String) -> String {
        let safeVal = value.isFinite ? value : 0.0
        if unit == "%" || unit == "px" || unit == "°" {
            return "\(String(format: "%.1f", safeVal))\(unit)"
        }
        let numberText = abs(safeVal) >= 100.0
            ? String(format: "%.1f", safeVal)
            : String(format: "%.2f", safeVal)
        if unit.isEmpty {
            return numberText
        }
        return "\(numberText) \(unit)"
    }

    fileprivate static func formattedCompactBound(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.005 {
            return String(format: "%.0f", value.rounded())
        }
        return String(format: "%.1f", value)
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


// MARK: - Concrete Non-Generic View Firewalls

@MainActor
private struct GraphEditorHeaderBar: View {
    let store: EditorStore
    let currentLayer: Layer?
    @Binding var workingCurve: CubicBezierCurve
    @Binding var segmentInterpolation: KeyframeInterpolation
    let onCommitCurve: (CubicBezierCurve, KeyframeInterpolation, String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            if store.activeSheet == .graphEditor {
                if let layer = currentLayer {
                    Label(layer.name, systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                } else {
                    Text("尚未選取圖層")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            } else {
                Label("曲線編輯器", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.headline)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button {
                    store.copiedCurve = workingCurve
                } label: {
                    Label("複製", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    if let copied = store.copiedCurve {
                        workingCurve = copied
                        segmentInterpolation = .bezier
                        onCommitCurve(copied, .bezier, "貼上貝茲曲線")
                    }
                } label: {
                    Label("貼上", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.copiedCurve == nil)
            }
        }
    }
}

@MainActor
private struct GraphEditorTargetAndModeRow: View {
    let store: EditorStore
    @Binding var graphMode: GraphEditorView.GraphMode
    @Binding var segmentIndex: Int
    let currentLayer: Layer?
    let activeTargetTitle: String
    let activeKeyframeCount: Int
    let animatedMenuItems: [GraphTargetMenuItem]
    let effectMenuSections: [GraphEffectMenuSection]
    let currentSegmentDetail: GraphSegmentDetail?
    let shouldShowTargetSecondaryRow: Bool
    let isPositionTarget: Bool
    let isScaleTarget: Bool
    let activeEffectBadge: String?
    let onReloadCurve: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Picker("模式", selection: $graphMode) {
                ForEach(GraphEditorView.GraphMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Menu {
                if !animatedMenuItems.isEmpty {
                    Section("已建立關鍵幀") {
                        ForEach(animatedMenuItems) { item in
                            Button("\(item.title) (◆ \(item.keyframeCount))") {
                                store.activeGraphTarget = item.target
                            }
                        }
                    }
                }

                Section("變換 (Transform)") {
                    ForEach(TransformCurveChannel.allCases) { channel in
                        let count = currentLayer.map { GraphEditorView.keyframeCount(in: $0.transform, channel: channel) } ?? 0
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
                HStack(spacing: 6) {
                    Text("目標：\(activeTargetTitle)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if activeKeyframeCount > 0 {
                        Text("◆ \(activeKeyframeCount)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Studio.keyframe)
                            .lineLimit(1)
                    }

                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                )
            }
            .foregroundStyle(Color.white)

            if shouldShowTargetSecondaryRow {
                HStack(spacing: 8) {
                    if let info = currentSegmentDetail, info.count > 1 {
                        Stepper(
                            "區段 \(min(segmentIndex + 1, info.count))/\(info.count)",
                            value: Binding(
                                get: { min(max(0, segmentIndex), info.count - 1) },
                                set: { segmentIndex = min(max(0, $0), info.count - 1) }
                            ),
                            in: 0...(info.count - 1)
                        )
                        .font(.caption)
                        .lineLimit(1)
                        .fixedSize()
                    }

                    Spacer(minLength: 8)

                    if isPositionTarget, let layer = currentLayer {
                        Toggle(isOn: Binding(
                            get: { layer.transform.separateDimensions },
                            set: { enabled in
                                store.setSeparateDimensions(layerID: layer.id, enabled: enabled)
                                onReloadCurve()
                            }
                        )) {
                            Text("位置 X/Y 分離")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .tint(layer.transform.separateDimensions ? Studio.accent : .gray)
                    } else if isScaleTarget, let layer = currentLayer {
                        Toggle(isOn: Binding(
                            get: { layer.transform.separateScaleDimensions },
                            set: { enabled in
                                store.setSeparateScaleDimensions(layerID: layer.id, enabled: enabled)
                                onReloadCurve()
                            }
                        )) {
                            Text("縮放 X/Y 分離")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .tint(layer.transform.separateScaleDimensions ? Studio.accent : .gray)
                    } else if let badge = activeEffectBadge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Studio.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                            .foregroundStyle(Studio.accent)
                    }
                }
            }
        }
    }
}

@MainActor
private struct GraphEditorMiniTimelineSection: View {
    let target: GraphCurveTarget
    let targetTitle: String
    let store: EditorStore
    let currentLayer: Layer?
    let activeKeyframeChips: [GraphKeyframeChip]
    @Binding var segmentIndex: Int
    @Binding var isScrubbingMiniTimeline: Bool
    @Binding var miniTimelineSnapTime: Double?
    @Binding var lastMiniTimelineSnapTime: Double?
    let onReloadCurve: () -> Void
    let onLightHaptic: () -> Void

    var body: some View {
        if let layer = currentLayer {
            miniTimelineCard(layer: layer)
        } else {
            HStack {
                Image(systemName: "timeline.selection")
                    .foregroundStyle(Color.secondary)
                Text("請先在時間軸選取圖層")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(10)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
        }
    }

private func miniTimelineCard(layer: Layer) -> some View {
    let clipStart = layer.inPoint.seconds
    let clipEnd = max(clipStart + 0.0001, layer.outPoint.seconds)
    let clipDuration = max(0.0001, clipEnd - clipStart)
    let chips = activeKeyframeChips
    let clampedSegIdx = chips.count >= 2 ? min(max(0, segmentIndex), chips.count - 2) : 0
    let snapEnabled = store.isTimelineSnapEnabled
    let snapFill: Color = snapEnabled ? Studio.accent.opacity(0.20) : Color.white.opacity(0.07)
    let snapFg: Color = snapEnabled ? Studio.accent : Color.secondary
    let footerHint: String = chips.isEmpty ? "拖曳白色指針移動播放頭" : (layer.isLocked ? "圖層已鎖定" : "點按選取 · 長按 ◆ 拖曳改時間")

    return VStack(spacing: 6) {
        HStack(spacing: 6) {
            Label(targetTitle, systemImage: "timeline.selection")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(1)

            if chips.count >= 2 {
                Text("◆\(clampedSegIdx + 1) ──► ◆\(clampedSegIdx + 2)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Studio.accent)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            }

            Spacer(minLength: 4)

            if miniTimelineSnapTime != nil {
                Text("已磁吸")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accent, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            }

            Button {
                store.isTimelineSnapEnabled.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "scope")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("磁吸")
                        .font(.system(size: 9.5, weight: .semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(snapFill, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .foregroundStyle(snapFg)
            }
            .buttonStyle(.plain)
        }

        miniTimelineTrack(
            layer: layer,
            clipStart: clipStart,
            clipEnd: clipEnd,
            clipDuration: clipDuration,
            chips: chips,
            clampedSegIdx: clampedSegIdx
        )

        HStack {
            Text(String(format: "%.2fs", clipStart))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)

            Spacer()

            Text(footerHint)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.secondary.opacity(0.85))
                .lineLimit(1)

            Spacer()

            Text(String(format: "%.2fs", clipEnd))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
    .overlay(
        RoundedRectangle(cornerRadius: Studio.radiusPanel)
            .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
    )
}

private func miniTimelineTrack(
    layer: Layer,
    clipStart: Double,
    clipEnd: Double,
    clipDuration: Double,
    chips: [GraphKeyframeChip],
    clampedSegIdx: Int
) -> some View {
    GeometryReader { geo in
        let inset: CGFloat = 10
        let trackWidth = max(1, geo.size.width - inset * 2)
        let trackMinX = inset
        let trackCenterY: CGFloat = 29
        let xForCompTime: (Double) -> CGFloat = { compSec in
            let nx = ((compSec - clipStart) / clipDuration).clamped(to: 0.0...1.0)
            return trackMinX + CGFloat(nx) * trackWidth
        }
        let playheadX = xForCompTime(store.playheadTime.seconds)
        let isSnapped = miniTimelineSnapTime != nil

        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                drawMiniTimelineCanvas(
                    context: &context,
                    layer: layer,
                    trackMinX: trackMinX,
                    trackWidth: trackWidth,
                    trackCenterY: trackCenterY,
                    chips: chips,
                    clampedSegIdx: clampedSegIdx,
                    xForCompTime: xForCompTime
                )
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if store.isPlaying { store.pause() }
                        isScrubbingMiniTimeline = true
                        let nx = Double((value.location.x - trackMinX) / trackWidth).clamped(to: 0.0...1.0)
                        let rawCompSec = clipStart + nx * clipDuration
                        scrubMiniTimeline(
                            rawCompTime: rawCompSec,
                            clipStart: clipStart,
                            clipEnd: clipEnd,
                            clipDuration: clipDuration,
                            trackWidth: trackWidth
                        )
                    }
                    .onEnded { value in
                        let wasTap = hypot(Double(value.translation.width), Double(value.translation.height)) < 6.0
                        if wasTap && chips.count >= 2 {
                            let nx = Double((value.location.x - trackMinX) / trackWidth).clamped(to: 0.0...1.0)
                            let tappedCompSec = clipStart + nx * clipDuration
                            if let tappedSeg = graphSegmentIndex(containing: tappedCompSec, layer: layer, chips: chips) {
                                segmentIndex = tappedSeg
                                onReloadCurve()
                            }
                        }
                        isScrubbingMiniTimeline = false
                        miniTimelineSnapTime = nil
                        lastMiniTimelineSnapTime = nil
                    }
            )

            // 依時間比例排列的關鍵幀菱形 ◆
            ForEach(chips) { chip in
                let compSec = layer.startTime.seconds + chip.time.seconds
                let dx = xForCompTime(compSec)
                if compSec >= clipStart - 0.00001 && compSec <= clipEnd + 0.00001 {
                    GraphTimelineDiamond(
                        store: store, layer: layer, target: target, chip: chip, chips: chips,
                        trackWidth: trackWidth,
                        isEndpoint: chips.count >= 2 && (chip.index == clampedSegIdx || chip.index == clampedSegIdx + 1),
                        segmentIndex: $segmentIndex, snapTime: $miniTimelineSnapTime,
                        onReload: onReloadCurve, haptic: onLightHaptic
                    )
                    .position(x: dx, y: trackCenterY)
                }
            }

            // 可拖曳播放頭指針（白色垂直線＋頂部把手；不攔截下方菱形點擊，頂部把手區域直接由軌道拖曳手勢承接）
            miniTimelinePlayheadNeedle(playheadX: playheadX, isSnapped: isSnapped)
        }
    }
    .frame(height: 46)
    .coordinateSpace(name: "graphTrack")
}

private func drawMiniTimelineCanvas(
    context: inout GraphicsContext,
    layer: Layer,
    trackMinX: CGFloat,
    trackWidth: CGFloat,
    trackCenterY: CGFloat,
    chips: [GraphKeyframeChip],
    clampedSegIdx: Int,
    xForCompTime: (Double) -> CGFloat
) {
    // 背景軌道條
    let trackRect = CGRect(x: trackMinX, y: trackCenterY - 11, width: trackWidth, height: 22)
    let trackPath = Path(roundedRect: trackRect, cornerRadius: Studio.radiusControl)
    context.fill(trackPath, with: .color(.black.opacity(0.48)))
    context.stroke(trackPath, with: .color(.white.opacity(0.14)), lineWidth: 1)

    // 四等分刻度線
    for tick in 1...3 {
        let tx = trackMinX + trackWidth * (CGFloat(tick) / 4.0)
        var tickPath = Path()
        tickPath.move(to: CGPoint(x: tx, y: trackRect.minY + 4))
        tickPath.addLine(to: CGPoint(x: tx, y: trackRect.maxY - 4))
        context.stroke(tickPath, with: .color(.white.opacity(0.10)), lineWidth: 1)
    }

    // 區段高亮條（青色標示目前編輯的 [segmentIndex -> segmentIndex + 1]）
    if chips.count >= 2 {
        for idx in 0..<(chips.count - 1) {
            let t0 = layer.startTime.seconds + chips[idx].time.seconds
            let t1 = layer.startTime.seconds + chips[idx + 1].time.seconds
            let x0 = xForCompTime(t0)
            let x1 = xForCompTime(t1)
            let spanRect = CGRect(
                x: min(x0, x1),
                y: trackCenterY - 10,
                width: max(2, abs(x1 - x0)),
                height: 20
            )
            let spanPath = Path(roundedRect: spanRect, cornerRadius: 4)
            if idx == clampedSegIdx {
                context.fill(spanPath, with: .color(Studio.accent.opacity(0.32)))
                context.stroke(spanPath, with: .color(Studio.accent), lineWidth: 1.5)
                var centerLine = Path()
                centerLine.move(to: CGPoint(x: x0, y: trackCenterY))
                centerLine.addLine(to: CGPoint(x: x1, y: trackCenterY))
                context.stroke(centerLine, with: .color(Studio.accent.opacity(0.85)), lineWidth: 2)
            } else {
                context.fill(spanPath, with: .color(.white.opacity(0.08)))
                var centerLine = Path()
                centerLine.move(to: CGPoint(x: x0, y: trackCenterY))
                centerLine.addLine(to: CGPoint(x: x1, y: trackCenterY))
                context.stroke(centerLine, with: .color(.white.opacity(0.24)), lineWidth: 1)
            }
        }
    }

    // 磁吸輔助光暈線
    if let snapSec = miniTimelineSnapTime {
        let sx = xForCompTime(snapSec)
        var halo = Path()
        halo.move(to: CGPoint(x: sx, y: 2))
        halo.addLine(to: CGPoint(x: sx, y: 46))
        context.stroke(halo, with: .color(Studio.accent.opacity(0.30)), lineWidth: 6)

        var snapLine = Path()
        snapLine.move(to: CGPoint(x: sx, y: 2))
        snapLine.addLine(to: CGPoint(x: sx, y: 46))
        context.stroke(snapLine, with: .color(Studio.accent), lineWidth: 1.6)
    }
}

private func miniTimelinePlayheadNeedle(playheadX: CGFloat, isSnapped: Bool) -> some View {
    let needleColor: Color = isSnapped ? Studio.accent : .white

    return ZStack(alignment: .top) {
        RoundedRectangle(cornerRadius: 3)
            .fill(needleColor)
            .frame(width: 14, height: 11)
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.black.opacity(0.45), lineWidth: 0.8)
            )

        Rectangle()
            .fill(needleColor)
            .frame(width: 2, height: 35)
            .offset(y: 10)
    }
    .frame(width: 16, height: 46, alignment: .top)
    .position(x: playheadX, y: 23)
    .allowsHitTesting(false)
}

private func scrubMiniTimeline(
    rawCompTime: Double,
    clipStart: Double,
    clipEnd: Double,
    clipDuration: Double,
    trackWidth: CGFloat
) {
    let clampedRaw = rawCompTime.clamped(to: clipStart...clipEnd)
    if store.isTimelineSnapEnabled {
        let threshold = max(0.02, (10.0 / max(1.0, Double(trackWidth))) * clipDuration)
        let targets = store.timelineSnapTargets(excludingPlayhead: true)
        let result = TimelineSnapEngine.snap(
            rawTime: clampedRaw,
            targets: targets,
            threshold: threshold,
            minTime: clipStart,
            maxTime: clipEnd
        )
        store.playheadTime = .fromSeconds(result.snappedTime)
        if result.didSnap {
            miniTimelineSnapTime = result.snappedTime
            if lastMiniTimelineSnapTime == nil || abs((lastMiniTimelineSnapTime ?? -1.0) - result.snappedTime) > 1e-4 {
                lastMiniTimelineSnapTime = result.snappedTime
                onLightHaptic()
            }
        } else {
            miniTimelineSnapTime = nil
            lastMiniTimelineSnapTime = nil
        }
    } else {
        store.playheadTime = .fromSeconds(clampedRaw)
        miniTimelineSnapTime = nil
        lastMiniTimelineSnapTime = nil
    }
}

}

@MainActor
private struct GraphTimelineDiamond: View {
    let store: EditorStore
    let layer: Layer
    let target: GraphCurveTarget
    let chip: GraphKeyframeChip
    let chips: [GraphKeyframeChip]
    let trackWidth: CGFloat
    let isEndpoint: Bool
    @Binding var segmentIndex: Int
    @Binding var snapTime: Double?
    let onReload: () -> Void
    let haptic: () -> Void

    @GestureState private var holding = false
    @State private var origin: Double?
    @State private var moving = false
    @State private var targets: [TimelineSnapTarget] = []

    private var time: Double { layer.startTime.seconds + chip.time.seconds }

    private var owner: TimelineKeyframeOwner {
        switch target {
        case .effectParameter(let effect, let key, _):
            return .effectParameter(effectInstanceID: effect, parameterKey: key, keyframeID: chip.id)
        case .transform(let channel):
            // Linked axes share one vector key and one owner on the main timeline.
            let canonical: TransformCurveChannel
            switch channel {
            case .positionY where !layer.transform.separateDimensions && !layer.transform.position.keyframes.isEmpty:
                canonical = .positionX
            case .scaleX, .scaleY:
                canonical = !layer.transform.separateScaleDimensions && !layer.transform.scale.keyframes.isEmpty ? .scale : channel
            case .anchorY: canonical = .anchorX
            default: canonical = channel
            }
            return .transform(channel: canonical, keyframeID: chip.id)
        }
    }

    private func select() {
        store.pause()
        store.seek(to: layer.startTime + chip.time)
        store.selectedTimelineKeyframeLayerID = layer.id
        store.selectedTimelineKeyframeMembers = [owner]
        segmentIndex = min(chip.index, max(0, chips.count - 2))
        onReload()
        haptic()
    }

    private func move(_ dx: CGFloat) {
        guard let origin, layer.outPoint > layer.inPoint else { return }
        let i = chip.index
        let offset = layer.startTime.seconds
        let result = TimelineSnapEngine.graphKeyframeTime(
            start: origin, translation: Double(dx), width: Double(trackWidth),
            clip: layer.inPoint.seconds...layer.outPoint.seconds,
            previous: i > 0 ? offset + chips[i - 1].time.seconds : nil,
            next: i + 1 < chips.count ? offset + chips[i + 1].time.seconds : nil,
            fps: store.activeComposition.fps, targets: targets
        )
        if result.didSnap && snapTime != result.snappedTime { haptic() }
        snapTime = result.didSnap ? result.snappedTime : nil
        guard abs(result.snappedTime - time) > 0.00001 else { return }
        if !moving {
            store.beginTimelineKeyframeDrag(layerID: layer.id, members: [owner])
            moving = true
        }
        store.moveTimelineKeyframes(layerID: layer.id, members: [owner], toCompositionTime: result.snappedTime)
    }

    private func finish() {
        guard origin != nil else { return }
        if moving { store.endTimelineKeyframeDrag() }
        origin = nil
        moving = false
        targets = []
        snapTime = nil
    }

    private var retime: some Gesture {
        LongPressGesture(minimumDuration: 0.22, maximumDistance: 12)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("graphTrack")))
            .updating($holding) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
            .onChanged { value in
                guard case .second(true, let drag) = value, !layer.isLocked else { return }
                if origin == nil {
                    origin = time
                    select()
                    if store.isTimelineSnapEnabled {
                        targets = store.timelineSnapTargets(excludingPlayhead: true,
                            excludingKeyframeMembers: [owner], keyframeOwnerLayerID: layer.id)
                    }
                }
                if let drag, moving || abs(drag.translation.width) >= 1 { move(drag.translation.width) }
            }
            .onEnded { _ in finish() }
    }

    // Keep the hit areas of densely spaced diamonds from covering each other.
    private var hitWidth: CGFloat {
        let i = chip.index
        let span = max(0.0001, layer.outPoint.seconds - layer.inPoint.seconds)
        let before = i > 0 ? chip.time.seconds - chips[i - 1].time.seconds : span
        let after = i + 1 < chips.count ? chips[i + 1].time.seconds - chip.time.seconds : span
        return min(34, max(1, trackWidth * CGFloat(min(before, after) / span)))
    }

    var body: some View {
        let active = origin != nil || (store.selectedTimelineKeyframeLayerID == layer.id &&
            store.selectedTimelineKeyframeMembers.contains(owner) && abs(time - store.playheadTime.seconds) < 0.005)
        let side: CGFloat = active ? 14 : (isEndpoint ? 11 : 9)
        Rectangle()
            .fill(active ? Color.orange : Studio.keyframe)
            .overlay(Rectangle().stroke(active ? Color.white : (isEndpoint ? Studio.accent : Color.black), lineWidth: 2))
            .frame(width: side, height: side)
            .rotationEffect(.degrees(45))
            .frame(width: hitWidth, height: 32)
            .contentShape(Rectangle())
            .gesture(retime.exclusively(before: TapGesture().onEnded { select() }))
            .onChange(of: holding) { _, held in if !held { finish() } }
            .onDisappear { finish() }
            .accessibilityLabel("關鍵幀 \(chip.index + 1)")
            .accessibilityValue(String(format: "%.3fs", time))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { select() }
    }
}

fileprivate func graphSegmentIndex(containing compTime: Double, layer: Layer, chips: [GraphKeyframeChip]) -> Int? {
    guard chips.count >= 2 else { return nil }
    for idx in 0..<(chips.count - 1) {
        let t0 = layer.startTime.seconds + chips[idx].time.seconds
        let t1 = layer.startTime.seconds + chips[idx + 1].time.seconds
        if compTime >= min(t0, t1) && compTime <= max(t0, t1) {
            return idx
        }
    }
    return nil
}

@MainActor
private struct GraphEditorValueControlSection: View {
    let store: EditorStore
    let layer: Layer
    let effectiveTarget: GraphCurveTarget
    let activeTargetTitle: String
    let isTransformTarget: Bool
    let activeKeyframeChips: [GraphKeyframeChip]
    @Binding var isValueSliderDragging: Bool
    @Binding var valueSliderEditingTransform: Bool
    let onClampSegment: () -> Void
    let onReloadCurve: () -> Void
    let onFocusSegment: () -> Void
    let onClearAllKeyframes: () -> Void
    let onLightHaptic: () -> Void

    var body: some View {
        let target = effectiveTarget
        let meta = store.scalarValueMetadata(for: layer, target: target)
        let currentVal = store.evaluatedScalarValue(for: layer, target: target, at: store.playheadTime)
        let sliderMin = meta.min.isFinite ? meta.min : 0.0
        let sliderMax = (meta.max.isFinite && meta.max > sliderMin) ? meta.max : (sliderMin + 1.0)
        let hasKFAtPlayhead = store.hasKeyframeAtPlayhead(layerID: layer.id, target: target)
        let chips = activeKeyframeChips
        let localSec = max(0.0, (store.playheadTime - layer.startTime).seconds)
        let hasPrev = chips.contains { $0.time.seconds < localSec - 0.005 }
        let hasNext = chips.contains { $0.time.seconds > localSec + 0.005 }
        let hasAnyKeyframes = !chips.isEmpty

        VStack(spacing: 8) {
            valueControlHeader(
                currentVal: currentVal,
                unit: meta.unit,
                hasKFAtPlayhead: hasKFAtPlayhead
            )

            valueControlSlider(
                layer: layer,
                target: target,
                currentVal: currentVal,
                sliderMin: sliderMin,
                sliderMax: sliderMax,
                hasKFAtPlayhead: hasKFAtPlayhead,
                hasAnyKeyframes: hasAnyKeyframes
            )

            keyframeActionRow(
                layer: layer,
                target: target,
                hasKFAtPlayhead: hasKFAtPlayhead,
                hasPrev: hasPrev,
                hasNext: hasNext,
                hasAnyKeyframes: hasAnyKeyframes
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
        .overlay(
            RoundedRectangle(cornerRadius: Studio.radiusPanel)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
        )
    }

private func valueControlHeader(
    currentVal: Double,
    unit: String,
    hasKFAtPlayhead: Bool
) -> some View {
    let accentColor: Color = hasKFAtPlayhead ? .yellow : Studio.accent
    let badgeFill: Color = accentColor.opacity(0.16)
    let formattedValue = GraphEditorView.formattedScalarValue(currentVal, unit: unit)

    return HStack(spacing: 8) {
        Label("當前時間 \(store.currentTimecodeFormatted)", systemImage: "clock")
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.white.opacity(0.92))
            .lineLimit(1)

        Spacer(minLength: 6)

        Text(formattedValue)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(accentColor)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(badgeFill, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
    }
}

private func valueControlSlider(
    layer: Layer,
    target: GraphCurveTarget,
    currentVal: Double,
    sliderMin: Double,
    sliderMax: Double,
    hasKFAtPlayhead: Bool,
    hasAnyKeyframes: Bool
) -> some View {
    let tintColor: Color = hasKFAtPlayhead ? .yellow : Studio.accent
    let hintText: String = hasAnyKeyframes
        ? "移動播放頭後拉動此滑桿，將自動新增／更新關鍵幀"
        : "先建立起點關鍵幀，再移至別的時間拉動滑桿即可自動插幀"
    let rangeLabel = "\(GraphEditorView.formattedCompactBound(sliderMin))–\(GraphEditorView.formattedCompactBound(sliderMax))"
    let sliderBinding = Binding<Double>(
        get: { currentVal.clamped(to: sliderMin...sliderMax) },
        set: { newVal in
            store.setScalarValue(
                layerID: layer.id,
                target: target,
                value: newVal,
                isContinuous: isValueSliderDragging
            )
        }
    )

    return VStack(alignment: .leading, spacing: 3) {
        StudioMicroSlider(
            value: sliderBinding,
            in: sliderMin...sliderMax,
            onEditingChanged: { editing in
                if editing {
                    store.pause()
                    isValueSliderDragging = true
                    valueSliderEditingTransform = isTransformTarget
                    if valueSliderEditingTransform {
                        store.beginTransformSliderEdit(label: "調整\(activeTargetTitle)")
                    } else {
                        store.beginEffectParameterEdit(label: "調整\(activeTargetTitle)")
                    }
                } else {
                    isValueSliderDragging = false
                    if valueSliderEditingTransform {
                        store.endTransformSliderEdit()
                    } else {
                        store.endEffectParameterEdit()
                    }
                    onClampSegment()
                    onReloadCurve()
                }
            }
        )
        .tint(tintColor)

        HStack(spacing: 6) {
            Text(hintText)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text(rangeLabel)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Color.secondary.opacity(0.8))
                .lineLimit(1)
        }
    }
}

private func keyframeActionRow(
    layer: Layer,
    target: GraphCurveTarget,
    hasKFAtPlayhead: Bool,
    hasPrev: Bool,
    hasNext: Bool,
    hasAnyKeyframes: Bool
) -> some View {
    let prevFg: Color = hasPrev ? .white : Color.white.opacity(0.3)
    let nextFg: Color = hasNext ? .white : Color.white.opacity(0.3)
    let primaryTint: Color = hasKFAtPlayhead ? .orange : Studio.accent
    let primaryFill: Color = primaryTint.opacity(0.22)
    let primaryStroke: Color = primaryTint.opacity(0.85)
    let primaryIcon: String = hasKFAtPlayhead ? "trash" : "diamond.fill"
    let primaryTitle: String = hasKFAtPlayhead ? "刪除此關鍵幀" : "＋ 在此時間新增關鍵幀"
    let clearFill: Color = hasAnyKeyframes ? Color.red.opacity(0.16) : Color.white.opacity(0.04)
    let clearStroke: Color = hasAnyKeyframes ? Color.red.opacity(0.6) : Color.white.opacity(0.08)
    let clearFg: Color = hasAnyKeyframes ? .red : Color.white.opacity(0.3)

    return HStack(spacing: 6) {
        Button {
            store.stepToKeyframe(layerID: layer.id, target: target, next: false)
            onFocusSegment()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 12, weight: .bold))
                .frame(minWidth: 32, minHeight: 32)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(prevFg)
        .disabled(!hasPrev)
        .accessibilityLabel("上一個關鍵幀")

        Button {
            store.toggleKeyframeAtPlayhead(layerID: layer.id, target: target)
            onClampSegment()
            onReloadCurve()
            onLightHaptic()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: primaryIcon)
                    .font(.system(size: 11, weight: .bold))
                Text(primaryTitle)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .padding(.horizontal, 8)
            .background(primaryFill, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(primaryStroke, lineWidth: 1))
            .foregroundStyle(primaryTint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Button {
            store.stepToKeyframe(layerID: layer.id, target: target, next: true)
            onFocusSegment()
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .frame(minWidth: 32, minHeight: 32)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(nextFg)
        .disabled(!hasNext)
        .accessibilityLabel("下一個關鍵幀")

        Button {
            onClearAllKeyframes()
        } label: {
            Text("清除")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .frame(minWidth: 42, minHeight: 32)
                .padding(.horizontal, 6)
                .background(clearFill, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(clearStroke, lineWidth: 0.9))
                .foregroundStyle(clearFg)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasAnyKeyframes)
    }
}
}

@MainActor
private struct GraphEditorCanvasSection: View {
    let store: EditorStore
    let graphMode: GraphEditorView.GraphMode
    let segmentInterpolation: KeyframeInterpolation
    let workingCurve: CubicBezierCurve
    let activeHandle: GraphActiveHandle?
    let dragPointInCanvas: CGPoint
    let isDragging: Bool
    let currentLayer: Layer?
    let effectiveTarget: GraphCurveTarget
    let currentSegmentDetail: GraphSegmentDetail?
    let onHandleDragChanged: (GraphActiveHandle, CGPoint, CGRect, Double, Double, Double, Double, Double) -> Void
    let onHandleDragEnded: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        graphCanvasContainer
    }

private var graphCanvasContainer: some View {
    let seg = currentSegmentDetail
    let dt = seg?.dt ?? 1.0
    let dv = seg?.dv ?? 100.0
    let unit = currentLayer.map { store.scalarValueMetadata(for: $0, target: effectiveTarget).unit } ?? ""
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
            RoundedRectangle(cornerRadius: Studio.radiusPanel)
                .fill(Color.black.opacity(0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: Studio.radiusPanel)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

            Canvas { context, _ in
                drawCurveCanvas(
                    context: &context,
                    plotRect: plotRect,
                    seg: seg,
                    dt: dt,
                    dv: dv,
                    linearSpeed: linearSpeed,
                    speedHandles: speedHandles,
                    speedSamples: speedSamples,
                    p1Pos: p1Pos,
                    p2Pos: p2Pos,
                    toCanvas: toCanvas,
                    speedToCanvas: speedToCanvas
                )
            }

            if segmentInterpolation == .bezier {
                // 拖曳手把 1 (Out Influence)
                handleKnob(color: Studio.accent, isActive: activeHandle == .p1)
                    .position(p1Pos)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                onHandleDragChanged(
                                    .p1,
                                    gesture.location,
                                    plotRect,
                                    minY,
                                    ySpan,
                                    dt,
                                    dv,
                                    speedMax
                                )
                            }
                            .onEnded { _ in onHandleDragEnded() }
                    )

                // 拖曳手把 2 (In Influence)
                handleKnob(color: .orange, isActive: activeHandle == .p2)
                    .position(p2Pos)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { gesture in
                                onHandleDragChanged(
                                    .p2,
                                    gesture.location,
                                    plotRect,
                                    minY,
                                    ySpan,
                                    dt,
                                    dv,
                                    speedMax
                                )
                            }
                            .onEnded { _ in onHandleDragEnded() }
                    )

                // iPhone 手指上方 48pt 局部放大鏡防遮擋
                if isDragging && horizontalSizeClass == .compact {
                    magnifierLoupe(
                        outPct: Int((workingCurve.p1.x * 100).rounded()),
                        inPct: Int(((1.0 - workingCurve.p2.x) * 100).rounded()),
                        handleColor: activeHandle == .p1 ? Studio.accent : .orange
                    )
                    .position(
                        x: min(max(64, dragPointInCanvas.x), geo.size.width - 64),
                        y: max(36, dragPointInCanvas.y - 48)
                    )
                    .allowsHitTesting(false)
                }
            }

            // 左上角數值讀數
            canvasTopLeftReadout(linearSpeed: linearSpeed)

            // 起點 P0（左下）與終點 P3（右上）真實時間與數值角標
            if let seg {
                cornerValueTag(
                    dotColor: Studio.accent,
                    text: "\(String(format: "%.2fs", seg.startCompTime)) · \(GraphEditorView.formattedScalarValue(seg.startValue, unit: unit))"
                )
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .allowsHitTesting(false)

                cornerValueTag(
                    dotColor: .orange,
                    text: "\(String(format: "%.2fs", seg.endCompTime)) · \(GraphEditorView.formattedScalarValue(seg.endValue, unit: unit))"
                )
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .allowsHitTesting(false)
            }
        }
    }
    .frame(minHeight: 210, idealHeight: 235, maxHeight: 300)
}

private func drawCurveCanvas(
    context: inout GraphicsContext,
    plotRect: CGRect,
    seg: GraphSegmentDetail?,
    dt: Double,
    dv: Double,
    linearSpeed: Double,
    speedHandles: SpeedGraphHandles,
    speedSamples: [Vec2],
    p1Pos: CGPoint,
    p2Pos: CGPoint,
    toCanvas: (Double, Double) -> CGPoint,
    speedToCanvas: (Double, Double) -> CGPoint
) {
    StudioGrid.draw(in: plotRect, seconds: dt, context: &context)
    if graphMode == .value {
        for tick in 1...3 {
            let f = Double(tick) / 4
            let value = (seg?.startValue ?? 0) + dv * f
            let label = Text(String(format: "%.3g", value)).font(Studio.number).foregroundColor(Studio.secondary)
            context.draw(label, at: CGPoint(x: 4, y: toCanvas(0, f).y), anchor: .leading)
        }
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
            context.stroke(linePath, with: .color(Studio.accent), lineWidth: 2.8)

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
            context.stroke(curvePath, with: .color(Studio.accent), lineWidth: 2.8)

            var t1 = Path()
            t1.move(to: p0)
            t1.addLine(to: p1Pos)
            context.stroke(t1, with: .color(Studio.accent.opacity(0.65)), lineWidth: 1.4)

            var t2 = Path()
            t2.move(to: p3)
            t2.addLine(to: p2Pos)
            context.stroke(t2, with: .color(.orange.opacity(0.65)), lineWidth: 1.4)
        }

        // 起終點 P0 / P3 端點圓點
        let p0Rect = CGRect(x: p0.x - 4, y: p0.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: p0Rect), with: .color(Studio.accent))
        context.stroke(Path(ellipseIn: p0Rect), with: .color(.white), lineWidth: 1.4)

        let p3Rect = CGRect(x: p3.x - 4, y: p3.y - 4, width: 8, height: 8)
        context.fill(Path(ellipseIn: p3Rect), with: .color(.orange))
        context.stroke(Path(ellipseIn: p3Rect), with: .color(.white), lineWidth: 1.4)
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
            context.stroke(linePath, with: .color(Studio.accent), lineWidth: 2)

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
                context.stroke(linePath, with: .color(Studio.accent), lineWidth: 2)
            }

            let s0 = speedToCanvas(0, speedHandles.outSpeed)
            let s1 = speedToCanvas(dt, speedHandles.inSpeed)
            var h1 = Path()
            h1.move(to: s0)
            h1.addLine(to: p1Pos)
            context.stroke(h1, with: .color(Studio.accent.opacity(0.75)), lineWidth: 1.4)

            var h2 = Path()
            h2.move(to: s1)
            h2.addLine(to: p2Pos)
            context.stroke(h2, with: .color(.orange.opacity(0.75)), lineWidth: 1.4)
        }
    }

    // 播放頭落於目前區段 [t0, t1] 時繪製即時進度點
    if let seg {
        let playheadSec = store.playheadTime.seconds
        if playheadSec >= seg.startCompTime - 1e-4 && playheadSec <= seg.endCompTime + 1e-4 {
            let nx = ((playheadSec - seg.startCompTime) / seg.dt).clamped(to: 0.0...1.0)
            let guideX = plotRect.minX + CGFloat(nx) * plotRect.width
            var playheadLine = Path()
            playheadLine.move(to: CGPoint(x: guideX, y: plotRect.minY))
            playheadLine.addLine(to: CGPoint(x: guideX, y: plotRect.maxY))
            context.stroke(
                playheadLine,
                with: .color(.white.opacity(0.32)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            let dotPos: CGPoint
            if graphMode == .value {
                let ny: Double
                switch segmentInterpolation {
                case .linear:
                    ny = nx
                case .hold:
                    ny = nx >= 1.0 - 1e-6 ? 1.0 : 0.0
                case .bezier:
                    ny = workingCurve.evaluate(atX: nx)
                }
                dotPos = toCanvas(nx, ny)
            } else {
                let instSpeed: Double
                switch segmentInterpolation {
                case .linear:
                    instSpeed = linearSpeed
                case .hold:
                    instSpeed = 0.0
                case .bezier:
                    instSpeed = GraphConverter.instantSpeed(
                        deltaValue: dv,
                        deltaTime: dt,
                        curve: workingCurve,
                        atNormalizedX: nx
                    )
                }
                dotPos = speedToCanvas(nx * dt, instSpeed)
            }

            let haloRect = CGRect(x: dotPos.x - 9, y: dotPos.y - 9, width: 18, height: 18)
            context.fill(Path(ellipseIn: haloRect), with: .color(.yellow.opacity(0.28)))

            let dotRect = CGRect(x: dotPos.x - 4.5, y: dotPos.y - 4.5, width: 9, height: 9)
            context.fill(Path(ellipseIn: dotRect), with: .color(.yellow))
            context.stroke(Path(ellipseIn: dotRect), with: .color(.white), lineWidth: 1.6)
        }
    }
}

private func canvasTopLeftReadout(linearSpeed: Double) -> some View {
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
                .foregroundStyle(Studio.keyframe)
            Text("於下一關鍵幀瞬間切換")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Color.secondary)
        }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    .padding(8)
    .allowsHitTesting(false)
}

private func cornerValueTag(dotColor: Color, text: String) -> some View {
    HStack(spacing: 4) {
        Circle()
            .fill(dotColor)
            .frame(width: 6, height: 6)
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .lineLimit(1)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 3.5)
    .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
    .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(dotColor.opacity(0.55), lineWidth: 0.8))
    .foregroundStyle(Color.white)
}

private func handleKnob(color: Color, isActive: Bool) -> some View {
    Circle()
        .fill(color)
        .frame(width: isActive ? 20 : 16, height: isActive ? 20 : 16)
        .overlay(Circle().stroke(Color.white, lineWidth: 2))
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
                .foregroundStyle(Studio.accent)
            Text("In \(inPct)%")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.orange)
        }
        .padding(.trailing, 6)
    }
    .padding(4)
    .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
    .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(Color.white.opacity(0.22), lineWidth: 1))
}

}

@MainActor
private struct GraphEditorFooterSection: View {
    @Binding var segmentInterpolation: KeyframeInterpolation
    @Binding var handleLock: HandleLockMode
    @Binding var workingCurve: CubicBezierCurve
    let currentSegmentDetail: GraphSegmentDetail?
    let hasCurrentLayer: Bool
    let activeKeyframeCount: Int
    let onCommitInterpolation: (KeyframeInterpolation) -> Void
    let onInsertStarterKeyframes: () -> Void
    let onCommitCurve: (CubicBezierCurve, KeyframeInterpolation, String) -> Void
    let onUpdateHandleLock: (HandleLockMode) -> Void

    var body: some View {
        VStack(spacing: 10) {
            interpolationModeBar
            if hasCurrentLayer && activeKeyframeCount < 2 {
                guidedEmptyStateBanner
            }
            presetStrip
            bottomToolBar
        }
    }

private var interpolationModeBar: some View {
    let hasSegment = currentSegmentDetail != nil
    return HStack(spacing: 6) {
        Text("插值")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .lineLimit(1)

        ForEach(graphEditorInterpolationOptions) { option in
            interpolationModePill(option: option, hasSegment: hasSegment)
        }

        Spacer(minLength: 6)

        if let info = currentSegmentDetail {
            Text(String(format: "Δt %.2fs · Δv %.2f", info.dt, info.dv))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
    }
}

private func interpolationModePill(option: GraphInterpolationOption, hasSegment: Bool) -> some View {
    let isSelected = segmentInterpolation == option.mode
    let pillFill: Color = isSelected ? Studio.accent.opacity(0.26) : Color.white.opacity(0.07)
    let pillStroke: Color = isSelected ? Studio.accent : Color.white.opacity(0.14)

    return Button {
        segmentInterpolation = option.mode
        onCommitInterpolation(option.mode)
    } label: {
        Text(option.title)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(pillFill, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(pillStroke, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .disabled(!hasSegment)
}

private var guidedEmptyStateBanner: some View {
    let count = activeKeyframeCount
    return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.caption.weight(.bold))
                .foregroundStyle(Studio.accent)
            Text(count == 0 ? "需至少 2 顆關鍵幀才能編輯曲線（3 步上手）" : "已建立 1 顆關鍵幀，再新增第 2 顆即可調整曲線")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.white)
                .lineLimit(2)
        }

        VStack(alignment: .leading, spacing: 5) {
            guideStepRow(
                text: "① 在上方時間條移至起點，點擊「＋ 在此時間新增關鍵幀」",
                isHighlighted: count == 0
            )
            guideStepRow(
                text: "② 拖曳播放頭到終點，直接拉動「當前數值滑桿」自動產生第 2 顆關鍵幀",
                isHighlighted: count == 1
            )
            guideStepRow(
                text: "③ 拖曳畫布上的青色 (Out) 與橘色 (In) 手把，調整加減速曲線",
                isHighlighted: false
            )
        }

        Button {
            onInsertStarterKeyframes()
        } label: {
            Label("一鍵建立起終示範關鍵幀", systemImage: "diamond.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
        }
        .buttonStyle(.borderedProminent)
        .tint(Studio.accent)
        .controlSize(.small)
    }
    .padding(10)
    .background(Studio.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
    .overlay(
        RoundedRectangle(cornerRadius: Studio.radiusPanel)
            .stroke(Studio.accent.opacity(0.32), lineWidth: 1)
    )
}

private func guideStepRow(text: String, isHighlighted: Bool) -> some View {
    Text(text)
        .font(.system(size: 11, weight: isHighlighted ? .semibold : .regular))
        .foregroundStyle(isHighlighted ? Studio.accent : Color.white.opacity(0.80))
        .fixedSize(horizontal: false, vertical: true)
}

private var presetStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
            ForEach(graphEditorPresets) { preset in
                presetPill(preset: preset)
            }
        }
    }
}

private func presetPill(preset: GraphPresetItem) -> some View {
    let isSelected = segmentInterpolation == .bezier && workingCurve == preset.curve
    let pillFill: Color = isSelected ? Studio.accent.opacity(0.28) : Color.white.opacity(0.08)
    let pillStroke: Color = isSelected ? Studio.accent : Color.white.opacity(0.14)

    return Button {
        workingCurve = preset.curve
        segmentInterpolation = .bezier
        onCommitCurve(preset.curve, .bezier, "套用曲線預設 \(preset.title)")
    } label: {
        Text(preset.title)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(pillFill, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(pillStroke, lineWidth: 1))
    }
    .buttonStyle(.plain)
}

private var bottomToolBar: some View {
    let isSmooth = handleLock == .smooth
    let lockTitle: String = isSmooth ? "Smooth 鎖定" : "Broken 獨立"
    let lockIcon: String = isSmooth ? "link" : "scissors"
    let lockTint: Color = isSmooth ? Studio.accent : .orange

    return HStack(spacing: 10) {
        Button {
            handleLock = isSmooth ? .broken : .smooth
            onUpdateHandleLock(handleLock)
        } label: {
            Label(lockTitle, systemImage: lockIcon)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .tint(lockTint)
        .controlSize(.small)
        .disabled(segmentInterpolation != .bezier)

        Spacer()

        if let seg = currentSegmentDetail {
            Text(String(format: "區段 %d：%.2fs → %.2fs", seg.index + 1, seg.startCompTime, seg.endCompTime))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
    }
}
}
#endif
