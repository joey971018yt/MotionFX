import Foundation
import CurveMath
import EditorCore

#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 多軌時間軸視圖：支援時間尺規、全域時間軸磁吸、播放頭拖曳、可互動關鍵幀菱形（點擊選取／長按拖曳）、RIFE 烘焙快取綠條與對齊片段的音訊波形。
@MainActor
public struct TimelineView: View {
    @Bindable private var store: EditorStore

    private enum TrimEdge: Equatable, Sendable {
        case leading
        case trailing
    }

    @State private var names = TimelineMediaNames(assets: [])
    @State private var scrollPosition = ScrollPosition()
    @State private var visibleOrigin: CGFloat = 0
    @State private var pixelsPerSecond: CGFloat = 96
    @State private var draggingLayerID: UUID?
    @State private var dragOriginInPoint: Double = 0
    @State private var dragOriginOutPoint: Double = 0
    @State private var dragOriginStartTime: Double = 0
    @State private var dragOriginCompositionDuration: Double = 0
    @State private var dragRowOffset: CGFloat = 0
    @State private var trimmingLayerID: UUID?
    @State private var trimmingEdge: TrimEdge?
    @State private var trimOriginInPoint: Double = 0
    @State private var trimOriginOutPoint: Double = 0
    @State private var trimOriginCompositionDuration: Double = 0
    @State private var draggingKeyframeLayerID: UUID?
    @State private var draggingKeyframeClusterID: String?
    @State private var draggingKeyframeMembers: [TimelineKeyframeOwner] = []
    @State private var draggingKeyframeOriginTime: Double = 0
    @State private var draggingKeyframeCurrentTime: Double = 0
    @State private var draggingKeyframeOriginPlayheadTime: Double = 0
    @State private var draggingKeyframePrimaryTarget: GraphCurveTarget?
    @State private var activeTimelineSnapLineTime: Double?
    @State private var lastSnapTargetTime: Double?

    private let headerWidth: CGFloat = 112
    private let rulerHeight: CGFloat = 28
    private let trackHeight: CGFloat = 44
    private let waveformHeight: CGFloat = 44

    public init(store: EditorStore) {
        self.store = store
    }

    private var compositionDuration: Double {
        max(0, store.activeComposition.duration.seconds)
    }

    private var timelineWidth: CGFloat {
        // Keep out-of-range clips reachable when the composition is shortened.
        let lastOut = store.activeComposition.layers.map { $0.outPoint.seconds }.max() ?? 0
        return max(420, CGFloat(max(compositionDuration, lastOut)) * pixelsPerSecond + min(520, max(120, pixelsPerSecond * 2.0)))
    }

    private var sortedBeats: [BeatMarker] {
        store.project.beatMarkers.sorted { $0.time < $1.time }
    }

    private var keyframeThreshold: Double {
        TimelineScale.keyframeRadius(at: pixelsPerSecond)
    }

    private var snapThresholdSeconds: Double {
        Double(14.0 / max(1, pixelsPerSecond))
    }

    private var timelineTotalHeight: CGFloat {
        rulerHeight + 1
            + CGFloat(store.activeComposition.layers.count) * (trackHeight + 1)
            + (store.hasAudioLayers ? waveformHeight : 0)
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let parent = store.parentName, !store.isTimelineMultiSelectMode {
                TimelineBreadcrumb(store: store, parent: parent)
            }
            if store.isTimelineMultiSelectMode {
                TimelineSelectionBar(store: store)
            } else {
                timelineToolbar
            }
            Divider().overlay(Color.white.opacity(0.08))
            timelineBody
                .onChange(of: store.project.assets, initial: true) { _, assets in
                    names = TimelineMediaNames(assets: assets)
                }
        }
        .background(Studio.base)
        .foregroundStyle(.white)
        .onDisappear {
            if let activeID = trimmingLayerID {
                store.endLayerTrim(layerID: activeID)
                trimmingLayerID = nil
                trimmingEdge = nil
            }
            if let activeDragID = draggingLayerID {
                store.endLayerTimelineDrag(layerID: activeDragID, rowDelta: 0)
                draggingLayerID = nil
                dragRowOffset = 0
            }
            if draggingKeyframeLayerID != nil {
                store.endTimelineKeyframeDrag()
                resetKeyframeDragState()
            }
            clearSnapFeedback()
        }
    }

    // MARK: - 頂部工具列

    private var timelineToolbar: some View {
        TimelineNormalBar(store: store, pixelsPerSecond: $pixelsPerSecond, haptic: triggerLightHaptic)
    }

    // MARK: - 主軌道區

    private var timelineBody: some View {
        HStack(alignment: .top, spacing: 0) {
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
                            if store.isTimelineMultiSelectMode {
                                TimelineChoice(store: store, name: names.displayName(for: layer), layer: layer)
                                    .frame(width: headerWidth, height: trackHeight)
                            } else {
                                layerHeaderCell(layer, name: names.displayName(for: layer))
                            }
                            Divider().overlay(Color.white.opacity(0.06))
                        }
                        if store.hasAudioLayers {
                            waveformHeaderCell
                        }
                    }
                }
            }
            .frame(width: headerWidth)
            .background(Studio.panel)

            Divider().overlay(Color.white.opacity(0.12))

            // 右側可水平捲動時間軸區域（GeometryReader + topLeading 固定對齊頂部尺規）
            GeometryReader { scrollGeo in
                let contentWidth = timelineWidth
                let trackCanvasWidth = max(contentWidth, scrollGeo.size.width)
                let trackCanvasHeight = max(timelineTotalHeight, scrollGeo.size.height)

                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            TimelineRulerView(
                                contentWidth: contentWidth,
                                fps: store.activeComposition.fps,
                                pixelsPerSecond: pixelsPerSecond,
                                beats: sortedBeats,
                                height: rulerHeight
                            )
                            .frame(width: contentWidth, height: rulerHeight)
                            .contentShape(Rectangle())
                            .highPriorityGesture(scrubGesture)

                            Divider().overlay(Color.white.opacity(0.10))

                            if store.activeComposition.layers.isEmpty {
                                Text("尚無圖層 · 點右上角「＋」匯入素材或新增圖層")
                                    .font(.caption)
                                    .foregroundStyle(Studio.secondary)
                                    .padding(.top, 20)
                                    .padding(.leading, 16)
                                    .frame(width: contentWidth, alignment: .leading)
                                    .allowsHitTesting(false)
                            }

                            ForEach(store.activeComposition.layers) { layer in
                                if store.isTimelineMultiSelectMode {
                                    TimelineChoice(store: store, name: names.displayName(for: layer), layer: layer)
                                        .frame(width: max(26, CGFloat(layer.outputSpan) * pixelsPerSecond), height: trackHeight)
                                        .offset(x: CGFloat(layer.inPoint.seconds) * pixelsPerSecond)
                                        .frame(width: contentWidth, alignment: .leading)
                                } else {
                                    let isDragging = (draggingLayerID == layer.id)
                                    let isTrimming = (trimmingLayerID == layer.id)
                                    let isDraggingKeyframeInRow = (draggingKeyframeLayerID == layer.id)
                                    let activeEdge = isTrimming ? trimmingEdge : nil
                                    let rowClusters = displayedKeyframeClusters(for: layer)
                                    let selectedMembers: Set<TimelineKeyframeOwner> = store.selectedTimelineKeyframeLayerID == layer.id
                                        ? store.selectedTimelineKeyframeMembers
                                        : []
                                    TimelineTrackRowView(
                                        name: names.displayName(for: layer),
                                        layer: layer,
                                        isSelected: store.selectedLayerID == layer.id,
                                        isDragging: isDragging,
                                        isTrimming: isTrimming,
                                        isTrimmingTrailing: activeEdge == .trailing,
                                        isAnyKeyframeDragging: draggingKeyframeLayerID != nil,
                                        dragVerticalOffset: isDragging ? dragRowOffset : 0,
                                        draggingTimeLabel: isDragging
                                            ? "\(formatTimelineTimecode(layer.inPoint.seconds)) – \(formatTimelineTimecode(layer.outPoint.seconds))"
                                            : nil,
                                        trimmingTimeLabel: activeEdge.map { trimHUDLabel(for: layer, edge: $0) },
                                        pixelsPerSecond: pixelsPerSecond,
                                        contentWidth: contentWidth,
                                        rowHeight: trackHeight,
                                        bakeProgress: store.bakeProgressByLayer[layer.id],
                                        playheadSeconds: store.playheadTime.seconds,
                                        snappedTime: activeTimelineSnapLineTime,
                                        keyframeClusters: rowClusters,
                                        selectedKeyframeMembers: selectedMembers,
                                        draggingKeyframeClusterID: isDraggingKeyframeInRow ? draggingKeyframeClusterID : nil,
                                        onTap: {
                                            store.selectedLayerID = layer.id
                                            store.clearSelectedTimelineKeyframes()
                                        },
                                        onLongPressDragChanged: { translation in
                                            handleClipDragChanged(layer: layer, translation: translation)
                                        },
                                        onLongPressDragEnded: { translation in
                                            handleClipDragEnded(layer: layer, translation: translation)
                                        },
                                        onLeadingTrimChanged: { translationX in
                                            handleTrimChanged(layer: layer, edge: .leading, translationX: translationX)
                                        },
                                        onLeadingTrimEnded: {
                                            handleTrimEnded(layer: layer)
                                        },
                                        onTrailingTrimChanged: { translationX in
                                            handleTrimChanged(layer: layer, edge: .trailing, translationX: translationX)
                                        },
                                        onTrailingTrimEnded: {
                                            handleTrimEnded(layer: layer)
                                        },
                                        onKeyframeTap: { cluster in
                                            store.selectTimelineKeyframeCluster(cluster)
                                            triggerLightHaptic()
                                        },
                                        onKeyframeDragChanged: { cluster, translationX in
                                            handleKeyframeDragChanged(layer: layer, cluster: cluster, translationX: translationX)
                                        },
                                        onKeyframeDragEnded: {
                                            handleKeyframeDragEnded()
                                        }
                                    )
                                    .zIndex((isDragging || isTrimming || isDraggingKeyframeInRow) ? 15 : 0)
                                }
                                Divider().overlay(Color.white.opacity(0.06))
                            }

                            if store.hasAudioLayers, let audioLayer = store.primaryAudioLayer {
                                TimelineWaveformStrip(
                                    peaks: store.waveform(for: audioLayer),
                                    beats: sortedBeats,
                                    audioInPoint: audioLayer.inPoint.seconds,
                                    audioOutPoint: audioLayer.outPoint.seconds,
                                    pixelsPerSecond: pixelsPerSecond,
                                    contentWidth: contentWidth,
                                    height: waveformHeight
                                )
                            }
                        }
                        .frame(width: contentWidth, alignment: .topLeading)

                        // 節拍垂直吸附線（明確指定高度避免拉開或位移 ZStack）
                        ForEach(sortedBeats) { marker in
                            Rectangle()
                                .fill(parseHexColor(marker.colorHex).opacity(0.28))
                                .frame(width: 1, height: max(0, trackCanvasHeight - rulerHeight))
                                .offset(x: CGFloat(marker.time.seconds) * pixelsPerSecond, y: rulerHeight)
                                .allowsHitTesting(false)
                        }

                        // 全域時間軸磁吸垂直輔助線（播放頭／片段移動／修剪／關鍵幀共用）
                        if let snapTime = activeTimelineSnapLineTime {
                            Rectangle()
                                .fill(Studio.accent)
                                .frame(width: 1.5, height: max(80, trackCanvasHeight))
                                .offset(x: CGFloat(max(0, snapTime)) * pixelsPerSecond - 0.75, y: 0)
                                .zIndex(30)
                                .allowsHitTesting(false)
                        }

                        TimelineEndHandle(store: store, pixelsPerSecond: pixelsPerSecond,
                                          width: trackCanvasWidth, height: trackCanvasHeight,
                                          rulerHeight: rulerHeight, threshold: snapThresholdSeconds)
                            .id(store.activeComposition.id)
                            .zIndex(24)

                        // 播放頭指針
                        playheadIndicator(lineHeight: max(80, trackCanvasHeight))
                            .zIndex(25)
                    }
                    .frame(width: trackCanvasWidth, height: trackCanvasHeight, alignment: .topLeading)
                    .coordinateSpace(name: "timelineTracks")
                }
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    max(0, geometry.visibleRect.minX)
                } action: { _, x in
                    visibleOrigin = x
                }
                .onChange(of: pixelsPerSecond) { old, new in
                    let width = scrollGeo.size.width
                    let x = TimelineScale.offset(after: new, from: old, origin: visibleOrigin,
                                                 width: width, playhead: store.playheadTime.seconds)
                    scrollPosition.scrollTo(x: min(x, max(0, trackCanvasWidth - width)))
                }
            }
        }
    }

    private func layerHeaderCell(_ layer: Layer, name: String) -> some View {
        let isSelected = store.selectedLayerID == layer.id
        return HStack(spacing: 6) {
            Image(systemName: iconName(for: layer.type))
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? Studio.accent : Color.secondary)
                .frame(width: 14)

            Text(name)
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
        .background(isSelected ? Studio.accent.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            store.selectedLayerID = layer.id
            store.clearSelectedTimelineKeyframes()
        }
    }


    // MARK: - 統一磁吸輔助回饋

    private func updateSnapFeedback(matchedTarget: TimelineSnapTarget?) {
        if let target = matchedTarget {
            activeTimelineSnapLineTime = target.time
            if lastSnapTargetTime == nil || abs((lastSnapTargetTime ?? -1) - target.time) > 1e-4 {
                lastSnapTargetTime = target.time
                triggerLightHaptic()
            }
        } else {
            activeTimelineSnapLineTime = nil
            lastSnapTargetTime = nil
        }
    }

    private func clearSnapFeedback() {
        activeTimelineSnapLineTime = nil
        lastSnapTargetTime = nil
    }

    // MARK: - 時間軸關鍵幀群集長按拖曳改時間

    private func displayedKeyframeClusters(for layer: Layer) -> [TimelineKeyframeCluster] {
        let clusters = store.timelineKeyframeClusters(for: layer)
        guard draggingKeyframeLayerID == layer.id,
              let activeClusterID = draggingKeyframeClusterID,
              !draggingKeyframeMembers.isEmpty else {
            return clusters
        }

        if clusters.contains(where: { $0.id == activeClusterID }) {
            return clusters
        }

        // 若拖曳中短暫跨越或吸附至另一顆 ID 較小的關鍵幀而被合併，
        // 拆出原 activeClusterID 維持 ForEach 視圖識別穩定，避免 SwiftUI 中斷 DragGesture。
        let draggingMemberSet = Set(draggingKeyframeMembers)
        var adjusted: [TimelineKeyframeCluster] = []
        adjusted.reserveCapacity(clusters.count + 1)
        for cluster in clusters {
            let remaining = cluster.members.filter { !draggingMemberSet.contains($0) }
            if remaining.isEmpty {
                continue
            }
            if remaining.count == cluster.members.count {
                adjusted.append(cluster)
            } else {
                adjusted.append(
                    TimelineKeyframeCluster(
                        id: cluster.id,
                        layerID: cluster.layerID,
                        compositionTime: cluster.compositionTime,
                        members: remaining,
                        primaryGraphTarget: cluster.primaryGraphTarget
                    )
                )
            }
        }
        adjusted.append(
            TimelineKeyframeCluster(
                id: activeClusterID,
                layerID: layer.id,
                compositionTime: draggingKeyframeCurrentTime,
                members: draggingKeyframeMembers,
                primaryGraphTarget: draggingKeyframePrimaryTarget
            )
        )
        return adjusted
    }

    private func handleKeyframeDragChanged(
        layer: Layer,
        cluster: TimelineKeyframeCluster,
        translationX: CGFloat
    ) {
        let liveLayer = store.activeComposition.layers.first(where: { $0.id == layer.id }) ?? layer
        guard !liveLayer.isLocked, draggingLayerID == nil, trimmingLayerID == nil else { return }

        if draggingKeyframeLayerID != liveLayer.id || draggingKeyframeClusterID != cluster.id {
            if draggingKeyframeLayerID != nil {
                store.endTimelineKeyframeDrag()
            }
            let preDragPlayhead = store.playheadTime.seconds
            draggingKeyframeLayerID = liveLayer.id
            draggingKeyframeClusterID = cluster.id
            draggingKeyframeMembers = cluster.members
            draggingKeyframeOriginTime = cluster.compositionTime
            draggingKeyframeCurrentTime = cluster.compositionTime
            draggingKeyframeOriginPlayheadTime = preDragPlayhead
            draggingKeyframePrimaryTarget = cluster.primaryGraphTarget
            clearSnapFeedback()
            if let target = cluster.primaryGraphTarget {
                store.activeGraphTarget = target
            }
            store.beginTimelineKeyframeDrag(layerID: liveLayer.id, members: cluster.members)
            triggerMediumHaptic()
        }

        let deltaSec = Double(translationX) / Double(max(1, pixelsPerSecond))
        let rawCompTime = max(0.0, draggingKeyframeOriginTime + deltaSec)

        let snappedTime: Double
        if store.isTimelineSnapEnabled {
            let targets = store.timelineSnapTargets(
                excludingPlayhead: false,
                excludingKeyframeMembers: Set(draggingKeyframeMembers),
                keyframeOwnerLayerID: liveLayer.id
            )
            let result = TimelineSnapEngine.snap(
                rawTime: rawCompTime,
                targets: targets,
                threshold: keyframeThreshold,
                minTime: 0.0,
                maxTime: nil
            )
            snappedTime = result.snappedTime
            updateSnapFeedback(matchedTarget: result.matchedTarget)
        } else {
            snappedTime = rawCompTime
            clearSnapFeedback()
        }

        draggingKeyframeCurrentTime = snappedTime
        store.moveTimelineKeyframes(
            layerID: liveLayer.id,
            members: draggingKeyframeMembers,
            toCompositionTime: snappedTime,
            syncPlayhead: false
        )
    }

    private func handleKeyframeDragEnded() {
        guard draggingKeyframeLayerID != nil else { return }
        store.endTimelineKeyframeDrag()
        resetKeyframeDragState()
        clearSnapFeedback()
    }

    private func resetKeyframeDragState() {
        draggingKeyframeLayerID = nil
        draggingKeyframeClusterID = nil
        draggingKeyframeMembers = []
        draggingKeyframeOriginTime = 0
        draggingKeyframeCurrentTime = 0
        draggingKeyframeOriginPlayheadTime = 0
        draggingKeyframePrimaryTarget = nil
    }

    // MARK: - 長按拖曳片段時間與軌道

    private func handleClipDragChanged(layer: Layer, translation: CGSize) {
        let liveLayer = store.activeComposition.layers.first(where: { $0.id == layer.id }) ?? layer
        guard !liveLayer.isLocked, trimmingLayerID == nil, draggingKeyframeLayerID == nil else { return }
        if draggingLayerID != liveLayer.id {
            store.selectedLayerID = liveLayer.id
            store.clearSelectedTimelineKeyframes()
            draggingLayerID = liveLayer.id
            dragOriginInPoint = liveLayer.inPoint.seconds
            dragOriginOutPoint = liveLayer.outPoint.seconds
            dragOriginStartTime = liveLayer.startTime.seconds
            dragOriginCompositionDuration = compositionDuration
            dragRowOffset = 0
            clearSnapFeedback()
            store.beginLayerTimelineDrag(layerID: liveLayer.id)
            triggerMediumHaptic()
        }

        let duration = max(0.05, dragOriginOutPoint - dragOriginInPoint)
        let rawDeltaSec = Double(translation.width) / Double(max(1, pixelsPerSecond))
        let rawIn = max(0.0, dragOriginInPoint + rawDeltaSec)

        let snappedIn: Double
        if store.isTimelineSnapEnabled {
            let ownKeyframeMembers = Set(
                store.timelineKeyframeClusters(for: liveLayer).flatMap(\.members)
            )
            let targets = store.timelineSnapTargets(
                excludingLayerIDForClipMove: liveLayer.id,
                excludingKeyframeMembers: ownKeyframeMembers,
                keyframeOwnerLayerID: liveLayer.id
            ).map { target -> TimelineSnapTarget in
                if target.kind == .compositionEnd {
                    return TimelineSnapTarget(time: dragOriginCompositionDuration, kind: .compositionEnd)
                }
                return target
            }
            let result = TimelineSnapEngine.snapClipMove(
                rawInTime: rawIn,
                duration: duration,
                targets: targets,
                threshold: snapThresholdSeconds,
                keyframeThreshold: keyframeThreshold,
                minInTime: 0.0
            )
            snappedIn = result.snappedInTime
            updateSnapFeedback(matchedTarget: result.matchedTarget)
        } else {
            snappedIn = rawIn
            clearSnapFeedback()
        }

        let actualDelta = snappedIn - dragOriginInPoint
        let newIn = RationalTime.fromSeconds(snappedIn)
        let newOut = RationalTime.fromSeconds(snappedIn + duration)
        let newStart = RationalTime.fromSeconds(dragOriginStartTime + actualDelta)
        store.updateLayerTimelineTiming(
            layerID: liveLayer.id,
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
        clearSnapFeedback()
    }

    // MARK: - 片段左右邊緣拖曳修剪（Trim Handles）

    private func handleTrimChanged(layer: Layer, edge: TrimEdge, translationX: CGFloat) {
        let liveLayer = store.activeComposition.layers.first(where: { $0.id == layer.id }) ?? layer
        guard !liveLayer.isLocked, draggingLayerID == nil, draggingKeyframeLayerID == nil else { return }

        if trimmingLayerID != liveLayer.id || trimmingEdge != edge {
            if let previousID = trimmingLayerID {
                store.endLayerTrim(layerID: previousID)
            }
            store.selectedLayerID = liveLayer.id
            store.clearSelectedTimelineKeyframes()
            trimmingLayerID = liveLayer.id
            trimmingEdge = edge
            trimOriginInPoint = liveLayer.inPoint.seconds
            trimOriginOutPoint = liveLayer.outPoint.seconds
            trimOriginCompositionDuration = compositionDuration
            clearSnapFeedback()
            store.beginLayerTrim(layerID: liveLayer.id)
            triggerLightHaptic()
        }

        let deltaSec = Double(translationX) / Double(max(1, pixelsPerSecond))
        let minDuration = max(0.05, 1.0 / max(1.0, store.activeComposition.fps))
        let bounds = store.trimBounds(for: liveLayer)

        let snapTargets: [TimelineSnapTarget]
        if store.isTimelineSnapEnabled {
            snapTargets = store.timelineSnapTargets(excludingLayerIDForClipMove: liveLayer.id).map { target in
                if target.kind == .compositionEnd {
                    return TimelineSnapTarget(time: trimOriginCompositionDuration, kind: .compositionEnd)
                }
                return target
            }
        } else {
            snapTargets = []
        }

        let newInSec: Double
        let newOutSec: Double
        let matchedTarget: TimelineSnapTarget?

        switch edge {
        case .leading:
            let maxIn = max(0.0, trimOriginOutPoint - minDuration)
            let minIn = min(bounds.minIn, maxIn)
            let rawIn = trimOriginInPoint + deltaSec
            if store.isTimelineSnapEnabled {
                let result = TimelineSnapEngine.snap(
                    rawTime: rawIn,
                    targets: snapTargets,
                    threshold: snapThresholdSeconds,
                    keyframeThreshold: keyframeThreshold,
                    minTime: minIn,
                    maxTime: maxIn
                )
                newInSec = min(max(result.snappedTime, minIn), maxIn)
                matchedTarget = result.matchedTarget
            } else {
                newInSec = min(max(rawIn, minIn), maxIn)
                matchedTarget = nil
            }
            newOutSec = trimOriginOutPoint

        case .trailing:
            let minOut = trimOriginInPoint + minDuration
            let maxOut = max(minOut, bounds.maxOut ?? 600.0)
            let rawOut = trimOriginOutPoint + deltaSec
            if store.isTimelineSnapEnabled {
                let result = TimelineSnapEngine.snap(
                    rawTime: rawOut,
                    targets: snapTargets,
                    threshold: snapThresholdSeconds,
                    keyframeThreshold: keyframeThreshold,
                    minTime: minOut,
                    maxTime: maxOut
                )
                newOutSec = min(max(result.snappedTime, minOut), maxOut)
                matchedTarget = result.matchedTarget
            } else {
                newOutSec = min(max(rawOut, minOut), maxOut)
                matchedTarget = nil
            }
            newInSec = trimOriginInPoint
        }

        updateSnapFeedback(matchedTarget: matchedTarget)

        store.updateLayerTrimDuringDrag(
            layerID: liveLayer.id,
            inPoint: .fromSeconds(newInSec),
            outPoint: .fromSeconds(newOutSec),
            allowExtendComposition: true
        )
    }

    private func handleTrimEnded(layer: Layer) {
        guard trimmingLayerID == layer.id else { return }
        store.endLayerTrim(layerID: layer.id)
        trimmingLayerID = nil
        trimmingEdge = nil
        clearSnapFeedback()
    }

    private func trimHUDLabel(for layer: Layer, edge: TrimEdge) -> String {
        let durationSec = max(0, layer.outPoint.seconds - layer.inPoint.seconds)
        let durationText = String(format: "%05.2fs", durationSec)
        switch edge {
        case .leading:
            return "入點 \(formatTimelineTimecode(layer.inPoint.seconds)) · 時長 \(durationText)"
        case .trailing:
            return "出點 \(formatTimelineTimecode(layer.outPoint.seconds)) · 時長 \(durationText)"
        }
    }

    private func triggerMediumHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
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

    private func playheadIndicator(lineHeight: CGFloat) -> some View {
        let x = CGFloat(max(0, store.playheadTime.seconds)) * pixelsPerSecond
        return ZStack(alignment: .top) {
            Rectangle()
                .fill(Color.white)
                .frame(width: 1, height: lineHeight)
                .allowsHitTesting(false)

            ZStack(alignment: .top) {
                Color.clear
                    .frame(width: 34, height: rulerHeight)
                    .contentShape(Rectangle())
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 12)).foregroundStyle(Studio.primary)
            }
            .frame(width: 34, height: rulerHeight, alignment: .top)
            .contentShape(Rectangle())
            .highPriorityGesture(scrubGesture)
        }
        .offset(x: x - 17, y: 0)
    }

    // MARK: - 播放頭拖曳與全域磁吸

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("timelineTracks"))
            .onChanged { value in
                let rawSeconds = max(0, min(compositionDuration, Double(value.location.x / max(1, pixelsPerSecond))))
                let targetSeconds: Double
                if store.isTimelineSnapEnabled {
                    let targets = store.timelineSnapTargets(excludingPlayhead: true)
                    let result = TimelineSnapEngine.snap(
                        rawTime: rawSeconds,
                        targets: targets,
                        threshold: snapThresholdSeconds,
                        keyframeThreshold: keyframeThreshold,
                        minTime: 0.0,
                        maxTime: compositionDuration
                    )
                    targetSeconds = result.snappedTime
                    updateSnapFeedback(matchedTarget: result.matchedTarget)
                } else {
                    targetSeconds = rawSeconds
                    clearSnapFeedback()
                }
                store.seek(to: .fromSeconds(targetSeconds))
            }
            .onEnded { _ in
                clearSnapFeedback()
            }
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
}

// MARK: - 子元件：時間軸磁吸開關與縮放控制（非泛型獨立 View 防火牆）

@MainActor
private struct TimelineDurationButton: View {
    let store: EditorStore
    @State private var editing = false
    @State private var text = ""

    private var seconds: Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(input), TimelineSnapEngine.durationRange.contains(value) else { return nil }
        return value
    }

    var body: some View {
        Button {
            store.pause()
            text = String(format: "%.5f", store.activeComposition.duration.seconds)
                .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
            editing = true
        } label: {
            TimelineToolLabel(title: "合成長度", icon: "timer")
        }
        .buttonStyle(.plain)
        .fixedSize()
        .alert("合成長度", isPresented: $editing) {
            TextField("秒", text: $text)
                #if canImport(UIKit)
                .keyboardType(.decimalPad)
                #endif
            Button("套用") {
                if let seconds { store.updateCompositionDuration(seconds) }
            }.disabled(seconds == nil)
            if TimelineSnapEngine.durationRange.contains(store.playheadTime.seconds) {
                Button("設為播放頭位置") { store.updateCompositionDuration(store.playheadTime.seconds) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("輸入 1–600 秒，可使用小數。縮短只會限制播放與匯出範圍，保留原有片段和關鍵幀。")
        }
    }
}

@MainActor
private struct TimelineEndHandle: View {
    let store: EditorStore
    let pixelsPerSecond: CGFloat
    let width: CGFloat
    let height: CGFloat
    let rulerHeight: CGFloat
    let threshold: Double
    @GestureState private var draft: Double?

    private func proposedEnd(_ translation: CGFloat) -> Double {
        let comp = store.activeComposition
        return TimelineSnapEngine.compositionEnd(
            rawTime: comp.duration.seconds + Double(translation / pixelsPerSecond),
            fps: comp.fps, targets: store.isTimelineSnapEnabled ? store.timelineSnapTargets() : [],
            threshold: threshold, keyframeThreshold: TimelineScale.keyframeRadius(at: pixelsPerSecond))
    }

    var body: some View {
        let duration = draft ?? store.activeComposition.duration.seconds
        let x = CGFloat(duration) * pixelsPerSecond
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.42)
                .frame(width: max(0, width - x), height: height)
                .allowsHitTesting(false)
            Rectangle().fill(Color.orange)
                .frame(width: 1.5, height: height)
                .allowsHitTesting(false)
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.and.right")
                Text(formatTimelineTimecode(duration)).monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 8)
            .frame(height: rulerHeight)
            .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
            .background(Studio.base)
            .fixedSize()
            .contentShape(Rectangle())
            .accessibilityLabel("合成長度")
            .accessibilityValue("\(duration) 秒")
            .accessibilityAdjustableAction { direction in
                let step = 1 / max(1, store.activeComposition.fps)
                store.updateCompositionDuration(duration + (direction == .increment ? step : -step))
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("timelineTracks"))
                    .updating($draft) { value, state, _ in
                        state = proposedEnd(value.translation.width)
                    }
                    .onChanged { _ in
                        if store.isPlaying { store.pause() }
                    }
                    .onEnded { value in
                        // Commit once. A cancelled gesture leaves the original duration intact.
                        store.updateCompositionDuration(proposedEnd(value.translation.width))
                    }
            )
        }
        .offset(x: x)
    }
}

@MainActor
private struct TimelineNormalBar: View {
    let store: EditorStore
    @Binding var pixelsPerSecond: CGFloat
    let haptic: () -> Void

    var body: some View {
        Group {
            if store.selectedLayer != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        TimelineQuickRow(store: store, haptic: haptic).frame(minWidth: 210)
                        TimelineFixedActions(store: store, haptic: haptic)
                        TimelineZoomControl(pixelsPerSecond: $pixelsPerSecond)
                    }
                    VStack(spacing: 4) {
                        TimelineQuickRow(store: store, haptic: haptic)
                        HStack(spacing: 4) {
                            TimelineFixedActions(store: store, haptic: haptic)
                            Spacer(minLength: 4)
                            TimelineZoomControl(pixelsPerSecond: $pixelsPerSecond, compact: true)
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    TimelineDurationButton(store: store)
                    TimelineFixedActions(store: store, haptic: haptic)
                    Spacer(minLength: 4)
                    TimelineZoomControl(pixelsPerSecond: $pixelsPerSecond, compact: true)
                }
            }
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(Color.white.opacity(0.03))
    }
}

@MainActor
private struct TimelineQuickRow: View {
    let store: EditorStore
    let haptic: () -> Void

    var body: some View {
        if let selected = store.selectedLayer {
            TimelineSelectedLayerQuickActionsBar(store: store, layer: selected, onLightHaptic: haptic)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@MainActor
private struct TimelineFixedActions: View {
    let store: EditorStore
    let haptic: () -> Void

    var body: some View {
        if let layer = store.selectedLayer, layer.supportsReverse {
            Button { store.toggleReverseLayer(layerID: layer.id) } label: {
                TimelineToolLabel(title: "", icon: "backward.fill", isActive: layer.isReversed)
            }.buttonStyle(.plain).help("倒放").accessibilityLabel("倒放")
        }
        Button { store.enterTimelineMultiSelectMode() } label: {
            TimelineToolLabel(title: "", icon: "checkmark.circle")
        }.buttonStyle(.plain).help("多選").accessibilityLabel("多選")
        Button {
            store.isTimelineSnapEnabled.toggle()
            haptic()
        } label: {
            TimelineToolLabel(title: "", icon: "scope", isActive: store.isTimelineSnapEnabled)
        }.buttonStyle(.plain).help("磁吸").accessibilityLabel("磁吸")
    }
}

private struct TimelineToolLabel: View {
    let title: String
    let icon: String
    var isActive = false
    var tint: Color = Studio.accent

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
            if !title.isEmpty {
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
        }
        .foregroundStyle(isActive ? tint : Color.white.opacity(0.86))
        .padding(.horizontal, 4)
        .frame(minWidth: 28, minHeight: 26)
        .contentShape(Rectangle())
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct TimelineToolDivider: View {
    var body: some View {
        Divider().frame(height: 15).padding(.horizontal, 2)
    }
}

@MainActor
private struct TimelineChoice: View {
    let store: EditorStore
    let name: String
    let layer: Layer

    var body: some View {
        let checked = store.selectedLayerIDs.contains(layer.id)
        Button { store.toggleLayerMultiSelection(layer.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Studio.accent : Color.secondary)
                Text(name).font(.caption2).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(checked ? Studio.accent.opacity(0.18) : Color.white.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(checked ? Studio.accent : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.vertical, 3)
    }
}

@MainActor
private struct TimelineSelectionBar: View {
    let store: EditorStore

    var body: some View {
        HStack {
            Text("已選 \(store.selectedLayerIDs.count) 個").foregroundStyle(Studio.accent)
                .padding(6)
            Spacer(minLength: 0)
            Button { store.createCompoundClipFromSelection() } label: {
                Label("建立複合片段", systemImage: "rectangle.stack.badge.plus")
            }.buttonStyle(.plain).foregroundStyle(Studio.accent).disabled(!store.canCreateCompoundClip)
            Button("取消") { store.exitTimelineMultiSelectMode() }.buttonStyle(.plain).padding(.horizontal, 6)
        }.font(.caption.bold()).padding(6)
        if !store.canCreateCompoundClip {
            Text("請選取至少兩個素材").font(.caption2).foregroundStyle(.secondary).padding(.bottom, 4)
        }
    }
}

@MainActor
private struct TimelineBreadcrumb: View {
    let store: EditorStore
    let parent: String

    var body: some View {
        Button { store.leaveCompound() } label: {
            Label(parent + " / " + store.activeComposition.name, systemImage: "chevron.left")
                .lineLimit(1).font(.caption.bold()).padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@MainActor
private struct TimelineZoomControl: View {
    @Binding var pixelsPerSecond: CGFloat
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                pixelsPerSecond = max(TimelineScale.range.lowerBound, pixelsPerSecond * 0.8)
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("縮小時間軸")

            StudioMicroSlider(value: Binding(
                get: { TimelineScale.position(for: pixelsPerSecond) },
                set: { pixelsPerSecond = TimelineScale.zoom(at: $0) }
            ), in: 0...1)
                .frame(minWidth: compact ? 36 : 116, idealWidth: 156, maxWidth: 180)
                .controlSize(.small)
                .tint(Studio.accent)
                .accessibilityLabel("時間軸縮放")

            Button {
                pixelsPerSecond = min(TimelineScale.range.upperBound, pixelsPerSecond * 1.25)
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("放大時間軸")
        }
    }
}

// MARK: - 子元件：時間軸上方已選素材快速動作欄（非泛型獨立 View 防火牆）

@MainActor
private struct TimelineSelectedLayerQuickActionsBar: View {
    let store: EditorStore
    let layer: Layer
    let onLightHaptic: () -> Void

    var body: some View {
        selectedLayerQuickActionsBar(for: layer)
    }

    private func selectedLayerQuickActionsBar(for layer: Layer) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                TimelineDurationButton(store: store)
                TimelineToolDivider()
                if layer.type == .precomp {
                    Button { store.enterCompound(layer) } label: {
                        TimelineToolLabel(title: "進入編輯", icon: "rectangle.stack")
                    }.buttonStyle(.plain)
                }
                Button { store.splitSelectedLayer() } label: {
                    TimelineToolLabel(title: "分割", icon: "scissors")
                }
                .buttonStyle(.plain)
                .disabled(store.playheadTime <= layer.inPoint || store.playheadTime >= layer.outPoint)
                if layer.type == .audio {
                    audioQuickActions(for: layer)
                } else {
                    nonAudioQuickActions(for: layer)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 26)
    }

    @ViewBuilder
    private func audioQuickActions(for layer: Layer) -> some View {
        let hasAutoBeatsForLayer = store.project.beatMarkers.contains {
            $0.sourceLayerID == layer.id || ($0.isAutoDetected && $0.sourceLayerID == nil)
        }

        Button {
            store.toggleLayerEnabled(layerID: layer.id)
        } label: {
            TimelineToolLabel(
                title: layer.isEnabled ? "靜音" : "啟用",
                icon: layer.isEnabled ? "speaker.slash" : "speaker.wave.2.fill",
                isActive: !layer.isEnabled
            )
        }
        .buttonStyle(.plain)

        TimelineToolDivider()
        Button {
            store.detectBeatsForAudioLayer(layerID: layer.id)
        } label: {
            TimelineToolLabel(
                title: "自動偵測節拍點",
                icon: "waveform",
                isActive: store.isAnalyzingAudio || hasAutoBeatsForLayer
            )
        }
        .buttonStyle(.plain)
        .disabled(store.isAnalyzingAudio)

        Button {
            store.clearAutoBeatMarkers(forLayerID: layer.id)
        } label: {
            TimelineToolLabel(
                title: "清除節拍點",
                icon: "bookmark.slash"
            )
        }
        .buttonStyle(.plain)

        TimelineToolDivider()
        Button {
            store.deleteLayer(id: layer.id)
        } label: {
            TimelineToolLabel(title: "", icon: "trash")
                .accessibilityLabel("刪除圖層").help("刪除圖層")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func nonAudioQuickActions(for layer: Layer) -> some View {
        let supportsVisualFlipAndMB = (
            layer.type == .video ||
            layer.type == .image ||
            layer.type == .solid ||
            layer.type == .shape ||
            layer.type == .text ||
            layer.type == .precomp
        )

        if layer.type == .video || layer.type == .image {
            Button { store.openInspector(tab: .properties) } label: {
                TimelineToolLabel(title: "裁切", icon: "crop", isActive: !layer.transform.crop.isZero)
            }.buttonStyle(.plain)
        }
        TimelineToolDivider()
        timelineKeyframeQuickControls(for: layer)

        Button {
            store.activeSheet = .graphEditor
        } label: {
            TimelineToolLabel(title: "曲線", icon: "point.topleft.down.to.point.bottomright.curvepath")
        }
        .buttonStyle(.plain)

        TimelineToolDivider()
        if supportsVisualFlipAndMB {
            Menu {
                Button {
                    store.toggleFlipHorizontal(layerID: layer.id)
                } label: {
                    Label(
                        layer.transform.flipHorizontal ? "取消水平翻轉" : "水平翻轉",
                        systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right"
                    )
                }
                Button {
                    store.toggleFlipVertical(layerID: layer.id)
                } label: {
                    Label(
                        layer.transform.flipVertical ? "取消垂直翻轉" : "垂直翻轉",
                        systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down"
                    )
                }
            } label: {
                TimelineToolLabel(
                    title: "翻轉",
                    icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    isActive: layer.transform.flipHorizontal || layer.transform.flipVertical
                )
            }

            Button {
                store.updateMotionBlur(layerID: layer.id, enabled: !layer.isMotionBlurEnabled)
            } label: {
                TimelineToolLabel(title: "動態模糊", icon: "wind", isActive: layer.isMotionBlurEnabled)
            }
            .buttonStyle(.plain)
        }

        Button {
            store.toggleLayerEnabled(layerID: layer.id)
        } label: {
            TimelineToolLabel(
                title: layer.isEnabled ? "顯示" : "隱藏",
                icon: layer.isEnabled ? "eye" : "eye.slash",
                isActive: !layer.isEnabled
            )
        }
        .buttonStyle(.plain)

        TimelineToolDivider()
        Button {
            store.deleteLayer(id: layer.id)
        } label: {
            TimelineToolLabel(title: "", icon: "trash")
                .accessibilityLabel("刪除圖層").help("刪除圖層")
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func timelineKeyframeQuickControls(for layer: Layer) -> some View {
        let hasSelectedCluster = !store.selectedTimelineKeyframeMembers.isEmpty
            && store.selectedTimelineKeyframeLayerID == layer.id
        let hasKeyframeAtPlayhead = store.hasKeyframeAtPlayhead(
            layerID: layer.id,
            target: store.activeGraphTarget
        )

        HStack(spacing: 3) {
            Button {
                store.stepToKeyframe(layerID: layer.id, target: store.activeGraphTarget, next: false)
                onLightHaptic()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("上一顆關鍵幀")
            .help("跳至上一顆關鍵幀")

            if hasSelectedCluster {
                Button(role: .destructive) {
                    store.deleteSelectedTimelineKeyframes()
                    onLightHaptic()
                } label: {
                    TimelineToolLabel(
                        title: "刪除關鍵幀",
                        icon: "diamond.fill", isActive: true, tint: Studio.keyframe
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刪除選取的關鍵幀")
                .help("刪除時間軸上已選取的關鍵幀")
            } else if hasKeyframeAtPlayhead {
                Button {
                    store.toggleKeyframeAtPlayhead(layerID: layer.id, target: store.activeGraphTarget)
                    onLightHaptic()
                } label: {
                    TimelineToolLabel(
                        title: "刪除關鍵幀",
                        icon: "diamond.fill", isActive: true, tint: Studio.keyframe
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刪除播放頭關鍵幀")
                .help("刪除播放頭位置的關鍵幀")
            } else {
                Button {
                    store.toggleKeyframeAtPlayhead(layerID: layer.id, target: store.activeGraphTarget)
                    onLightHaptic()
                } label: {
                    TimelineToolLabel(
                        title: "關鍵幀",
                        icon: "diamond"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新增關鍵幀")
                .help("在播放頭位置新增關鍵幀")
            }

            Button {
                store.stepToKeyframe(layerID: layer.id, target: store.activeGraphTarget, next: true)
                onLightHaptic()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("下一顆關鍵幀")
            .help("跳至下一顆關鍵幀")
        }
    }

}
// MARK: - 子元件：時間尺規

/// Keep long timelines from allocating one full-width drawing surface at high zoom.
private struct TimelineCanvas: View {
    let width: CGFloat
    let height: CGFloat
    let draw: (inout GraphicsContext, CGSize, Range<CGFloat>) -> Void

    var body: some View {
        let tile: CGFloat = 1024
        LazyHStack(spacing: 0) {
            ForEach(0..<Int(ceil(width / tile)), id: \.self) { index in
                let x = CGFloat(index) * tile
                Canvas { context, size in
                    context.translateBy(x: -x, y: 0)
                    draw(&context, CGSize(width: width, height: height), x..<(x + size.width))
                }
                .frame(width: min(tile, max(0, width - x)), height: height)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
    }
}

private struct TimelineRulerView: View {
    let contentWidth: CGFloat
    let fps: Double
    let pixelsPerSecond: CGFloat
    let beats: [BeatMarker]
    let height: CGFloat

    var body: some View {
        TimelineCanvas(width: contentWidth, height: height) { context, size, visible in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.32)))

            let majorStep: Double
            let frameTicks = pixelsPerSecond > 260 && fps.isFinite && fps >= 1 && pixelsPerSecond / fps >= 5
            let minorCount = frameTicks ? max(1, Int(ceil(64 * fps / pixelsPerSecond))) : 4
            if frameTicks {
                majorStep = Double(minorCount) / fps
            } else if pixelsPerSecond >= 140 {
                majorStep = 0.5
            } else if pixelsPerSecond >= 70 {
                majorStep = 1.0
            } else {
                majorStep = 2.0
            }
            let stepWidth = majorStep * pixelsPerSecond
            let first = max(0, Int(visible.lowerBound / stepWidth) - 1)
            let last = Int(visible.upperBound / stepWidth) + 1
            for index in first...last {
                let t = Double(index) * majorStep
                let x = CGFloat(t) * pixelsPerSecond
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height - 10))
                tick.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(tick, with: .color(.white.opacity(0.45)), lineWidth: 1)

                let label = Text(String(format: frameTicks ? "%.2fs" : "%.1fs", t))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                context.draw(label, at: CGPoint(x: x + 4, y: 8), anchor: .leading)

                for sub in 1..<minorCount {
                    let st = t + majorStep * Double(sub) / Double(minorCount)
                    let sx = CGFloat(st) * pixelsPerSecond
                    var subTick = Path()
                    subTick.move(to: CGPoint(x: sx, y: size.height - 5))
                    subTick.addLine(to: CGPoint(x: sx, y: size.height))
                    context.stroke(subTick, with: .color(.white.opacity(0.18)), lineWidth: 1)
                }
            }

            // 節拍三角形標記點
            for beat in beats {
                let bx = CGFloat(beat.time.seconds) * pixelsPerSecond
                guard bx >= visible.lowerBound - 5, bx <= visible.upperBound + 5 else { continue }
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
    let name: String
    let layer: Layer
    let isSelected: Bool
    let isDragging: Bool
    let isTrimming: Bool
    let isTrimmingTrailing: Bool
    let isAnyKeyframeDragging: Bool
    let dragVerticalOffset: CGFloat
    let draggingTimeLabel: String?
    let trimmingTimeLabel: String?
    let pixelsPerSecond: CGFloat
    let contentWidth: CGFloat
    let rowHeight: CGFloat
    let bakeProgress: Double?
    let playheadSeconds: Double
    let snappedTime: Double?
    let keyframeClusters: [TimelineKeyframeCluster]
    let selectedKeyframeMembers: Set<TimelineKeyframeOwner>
    let draggingKeyframeClusterID: String?
    let onTap: () -> Void
    let onLongPressDragChanged: (CGSize) -> Void
    let onLongPressDragEnded: (CGSize) -> Void
    let onLeadingTrimChanged: (CGFloat) -> Void
    let onLeadingTrimEnded: () -> Void
    let onTrailingTrimChanged: (CGFloat) -> Void
    let onTrailingTrimEnded: () -> Void
    let onKeyframeTap: (TimelineKeyframeCluster) -> Void
    let onKeyframeDragChanged: (TimelineKeyframeCluster, CGFloat) -> Void
    let onKeyframeDragEnded: () -> Void

    private var isBaked: Bool {
        layer.frameInterpolation.prebakeCacheKey != nil || (bakeProgress ?? 0) >= 1.0
    }

    var body: some View {
        let startX = CGFloat(max(0, layer.inPoint.seconds)) * pixelsPerSecond
        let durationWidth = max(18, CGFloat(max(0, layer.outPoint.seconds - layer.inPoint.seconds)) * pixelsPerSecond)
        let trimHandleWidth = min(18, max(12, durationWidth * 0.30))
        let barColor = trackColor(for: layer.type)
        let clampedOffsetY = max(-rowHeight * 2, min(rowHeight * 2, dragVerticalOffset))
        let isActiveClip = isDragging || isTrimming
        let trimHUDAlignment: Alignment = (isTrimmingTrailing && (startX + durationWidth) >= 180)
            ? .topTrailing
            : .topLeading
        let longPressDrag = LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("timelineTracks")))
            .onChanged { value in
                guard !isTrimming, !isAnyKeyframeDragging else { return }
                switch value {
                case .second(true, let drag):
                    onLongPressDragChanged(drag?.translation ?? .zero)
                default:
                    break
                }
            }
            .onEnded { value in
                guard !isTrimming, !isAnyKeyframeDragging else { return }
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
                RoundedRectangle(cornerRadius: Studio.radiusControl)
                    .fill(Studio.control)
                    .overlay(alignment: .leading) { Rectangle().fill(barColor).frame(width: 3) }
                    .clipShape(RoundedRectangle(cornerRadius: Studio.radiusControl))
                    .opacity(layer.isEnabled ? 1 : 0.48)
                    .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl)
                        .strokeBorder(isActiveClip || isSelected ? Studio.accent : Studio.strong,
                                      lineWidth: isActiveClip || isSelected ? 1.5 : 0.5))

                // 片段名稱與插值徽章
                HStack(spacing: 5) {
                    Text(name)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(layer.isEnabled ? 0.92 : 0.45))

                    Spacer(minLength: 4)
                    if layer.supportsReverse && layer.isReversed {
                        StudioBadge(text: "倒放")
                    }

                    if layer.transform.flipHorizontal || layer.transform.flipVertical {
                        StudioBadge(text: "反轉")
                    }

                    if !layer.transform.crop.isZero {
                        StudioBadge(text: "裁切")
                    }

                    if layer.frameInterpolation.mode == .rife {
                        StudioBadge(text: isBaked ? "RIFE 已烘焙" : "RIFE")
                    } else if layer.frameInterpolation.mode == .metalFX2x {
                        StudioBadge(text: "MFX 2x")
                    }

                    if !keyframeClusters.isEmpty {
                        Text("◆ \(keyframeClusters.count)")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Studio.keyframe.opacity(0.26), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                            .foregroundStyle(Studio.keyframe)
                    }
                }
                .padding(.horizontal, (!layer.isLocked && (isSelected || isTrimming)) ? 12 : 8)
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
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .gesture(longPressDrag)
            .overlay(alignment: .leading) {
                if !layer.isLocked {
                    trimHandle(isLeading: true, hitWidth: trimHandleWidth)
                }
            }
            .overlay(alignment: .trailing) {
                if !layer.isLocked {
                    trimHandle(isLeading: false, hitWidth: trimHandleWidth)
                }
            }
            .scaleEffect(isDragging ? 1.02 : 1.0)
            .overlay(alignment: .topLeading) {
                if isDragging, let label = draggingTimeLabel {
                    Text(label)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Studio.accent, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                        .offset(y: -18)
                        .fixedSize()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: trimHUDAlignment) {
                if isTrimming, let label = trimmingTimeLabel {
                    Text(label)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Studio.accent, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                        .offset(y: -20)
                        .fixedSize()
                        .allowsHitTesting(false)
                }
            }
            .offset(x: startX, y: isDragging ? clampedOffsetY : 0)
            .zIndex(1)

            // 可互動關鍵幀菱形覆蓋層（置於片段與修剪手把之上，zIndex 20 / 拖曳中 25）
            ForEach(keyframeClusters) { cluster in
                keyframeDiamondView(cluster: cluster, clampedOffsetY: clampedOffsetY)
            }
        }
        .frame(width: contentWidth, height: rowHeight)
        .background(isSelected ? Color.white.opacity(0.04) : Color.clear)
    }

    @ViewBuilder
    private func keyframeDiamondView(
        cluster: TimelineKeyframeCluster,
        clampedOffsetY: CGFloat
    ) -> some View {
        let isClusterSelected = !selectedKeyframeMembers.isEmpty
            && !selectedKeyframeMembers.isDisjoint(with: cluster.members)
        let isClusterDragging = (draggingKeyframeClusterID == cluster.id)
        let isAlignedWithPlayhead = abs(cluster.compositionTime - playheadSeconds) <= 0.004
        let isSnapped = snappedTime.map { abs(cluster.compositionTime - $0) <= 0.004 } ?? false
        let isHighlighted = isClusterSelected || isClusterDragging || isAlignedWithPlayhead || isSnapped
        let diamondSize: CGFloat = (isClusterSelected || isClusterDragging || isSnapped) ? 12 : 10
        let centerX = CGFloat(max(0.0, cluster.compositionTime)) * pixelsPerSecond
        let hudShiftX: CGFloat = centerX < 30 ? 22 : 0

        let keyframeDragGesture = LongPressGesture(minimumDuration: 0.22)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("timelineTracks")))
            .onChanged { value in
                guard !isDragging, !isTrimming else { return }
                switch value {
                case .second(true, let drag):
                    onKeyframeDragChanged(cluster, drag?.translation.width ?? 0)
                default:
                    break
                }
            }
            .onEnded { value in
                switch value {
                case .second(true, _):
                    onKeyframeDragEnded()
                default:
                    if isClusterDragging {
                        onKeyframeDragEnded()
                    }
                }
            }

        ZStack {
            Color.clear
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())

            if isSnapped || isAlignedWithPlayhead {
                Rectangle()
                    .stroke(isSnapped ? Studio.accent : Color.white.opacity(0.9), lineWidth: 1.5)
                    .frame(width: diamondSize + 5, height: diamondSize + 5)
                    .rotationEffect(.degrees(45))
                    .allowsHitTesting(false)
            }

            Rectangle()
                .fill(Studio.keyframe)
                .overlay(
                    Rectangle()
                        .stroke(
                            isHighlighted ? Color.white : Color.black.opacity(0.8),
                            lineWidth: isHighlighted ? 1.5 : 1.0
                        )
                )
                .frame(width: diamondSize, height: diamondSize)
                .rotationEffect(.degrees(45))
                .allowsHitTesting(false)
        }
        .frame(width: 26, height: 26)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isDragging, !isTrimming else { return }
            onKeyframeTap(cluster)
        }
        .highPriorityGesture(keyframeDragGesture)
        .allowsHitTesting(!isDragging && !isTrimming)
        .overlay(alignment: .top) {
            if isClusterDragging {
                Text(formatTimelineTimecode(cluster.compositionTime))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accent, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    .offset(x: hudShiftX, y: -20)
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
        .offset(x: centerX - 13, y: isDragging ? clampedOffsetY : 0)
        .zIndex(isClusterDragging ? 25 : 20)
        .accessibilityLabel("關鍵幀 \(formatTimelineTimecode(cluster.compositionTime))")
    }

    @ViewBuilder
    private func trimHandle(isLeading: Bool, hitWidth: CGFloat) -> some View {
        let isActiveEdge = isTrimming && (isLeading ? !isTrimmingTrailing : isTrimmingTrailing)
        let isHighlighted = isSelected || isTrimming
        let bracketWidth: CGFloat = isActiveEdge ? 9 : (isHighlighted ? 7 : 4)
        let bracketFill: Color = isActiveEdge
            ? Studio.accent
            : (isHighlighted ? Color.white.opacity(0.92) : Color.white.opacity(0.28))
        let gripColor: Color = isActiveEdge
            ? Color.black.opacity(0.85)
            : (isHighlighted ? Color.black.opacity(0.65) : Color.white.opacity(0.70))

        ZStack(alignment: isLeading ? .leading : .trailing) {
            Color.clear
            UnevenRoundedRectangle(
                topLeadingRadius: isLeading ? 6 : 1.5,
                bottomLeadingRadius: isLeading ? 6 : 1.5,
                bottomTrailingRadius: isLeading ? 1.5 : 6,
                topTrailingRadius: isLeading ? 1.5 : 6,
                style: .continuous
            )
            .fill(bracketFill)
            .frame(width: bracketWidth, height: rowHeight - 8)
            .overlay {
                RoundedRectangle(cornerRadius: Studio.radiusControl)
                    .fill(gripColor)
                    .frame(width: isHighlighted ? 2 : 1.5, height: isActiveEdge ? 16 : (isHighlighted ? 14 : 10))
            }
        }
        .frame(width: hitWidth, height: rowHeight - 8)
        .contentShape(Rectangle())
        .opacity(isDragging ? 0 : 1)
        .allowsHitTesting(!isDragging && !isAnyKeyframeDragging)
        .onTapGesture(perform: onTap)
        .highPriorityGesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named("timelineTracks"))
                .onChanged { value in
                    guard !isDragging, !isAnyKeyframeDragging else { return }
                    if isLeading {
                        onLeadingTrimChanged(value.translation.width)
                    } else {
                        onTrailingTrimChanged(value.translation.width)
                    }
                }
                .onEnded { _ in
                    if isLeading {
                        onLeadingTrimEnded()
                    } else {
                        onTrailingTrimEnded()
                    }
                }
        )
        .accessibilityLabel(isLeading ? "修剪片段入點" : "修剪片段出點")
    }

    private func trackColor(for type: LayerType) -> Color {
        switch type {
        case .video: return Studio.rgb(0x4C6EF5)
        case .image: return Studio.rgb(0x4F9DA6)
        case .solid: return Studio.rgb(0x868E96)
        case .shape: return Studio.rgb(0x868E96)
        case .text: return Studio.rgb(0xD97706)
        case .audio: return Studio.rgb(0x2F9E44)
        case .null: return Studio.rgb(0x868E96)
        case .adjustment: return Studio.rgb(0x9C6ADE)
        case .precomp: return Studio.rgb(0xB08968)
        }
    }
}

// MARK: - 子元件：音訊波形帶（對齊音訊片段 [inPoint, outPoint]）

private struct TimelineWaveformStrip: View {
    let peaks: [Float]
    let beats: [BeatMarker]
    let audioInPoint: Double
    let audioOutPoint: Double
    let pixelsPerSecond: CGFloat
    let contentWidth: CGFloat
    let height: CGFloat

    var body: some View {
        TimelineCanvas(width: contentWidth, height: height) { context, size, visible in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.teal.opacity(0.06)))
            let midY = size.height * 0.5
            let clampedIn = max(0.0, audioInPoint)
            let clampedOut = max(clampedIn, audioOutPoint)
            let startX = CGFloat(clampedIn) * pixelsPerSecond
            let spanWidth = max(0, CGFloat(clampedOut - clampedIn) * pixelsPerSecond)

            if spanWidth > 0.5 {
                let clipRegion = CGRect(x: startX, y: 2, width: spanWidth, height: max(0, size.height - 4))
                context.fill(
                    Path(roundedRect: clipRegion, cornerRadius: 4),
                    with: .color(Color.teal.opacity(0.12))
                )

                if peaks.isEmpty {
                    var line = Path()
                    line.move(to: CGPoint(x: startX, y: midY))
                    line.addLine(to: CGPoint(x: startX + spanWidth, y: midY))
                    context.stroke(line, with: .color(.teal.opacity(0.45)), lineWidth: 1)
                } else {
                    let count = peaks.count
                    let step = spanWidth / CGFloat(max(1, count))
                    let barWidth = max(1.5, min(4.0, step * 0.72))
                    let first = max(0, Int((visible.lowerBound - startX - barWidth) / step))
                    let end = min(count, Int((visible.upperBound - startX) / step) + 1)
                    for i in first..<max(first, end) {
                        let amp = CGFloat(max(0.04, min(1.0, Double(peaks[i]))))
                        let barHeight = amp * (size.height - 8)
                        let x = startX + CGFloat(i) * step
                        let clampedWidth = min(barWidth, max(0, (startX + spanWidth) - x))
                        guard clampedWidth > 0.25 else { continue }
                        let rect = CGRect(x: x, y: midY - barHeight * 0.5, width: clampedWidth, height: barHeight)
                        context.fill(
                            Path(roundedRect: rect, cornerRadius: clampedWidth * 0.5),
                            with: .color(Color.teal.opacity(0.75))
                        )
                    }
                }
            }

            for beat in beats {
                let bx = CGFloat(beat.time.seconds) * pixelsPerSecond
                guard bx >= visible.lowerBound - 5, bx <= visible.upperBound + 5 else { continue }
                var line = Path()
                line.move(to: CGPoint(x: bx, y: 0))
                line.addLine(to: CGPoint(x: bx, y: size.height))
                context.stroke(line, with: .color(parseHexColor(beat.colorHex).opacity(0.6)), lineWidth: 1)
            }
        }
        .frame(width: contentWidth, height: height)
    }
}

private func formatTimelineTimecode(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    let mins = Int(clamped) / 60
    let secs = clamped - Double(mins * 60)
    return String(format: "%02d:%05.2f", mins, secs)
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
