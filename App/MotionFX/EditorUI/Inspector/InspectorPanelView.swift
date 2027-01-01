import Foundation
import CurveMath
import EditorCore
import EffectRegistry

#if canImport(SwiftUI)
import SwiftUI

/// 右側／抽屜屬性檢視面板：提供屬性 / 特效 / 變速 / 超分四分頁。
/// 所有分頁、卡片與控制項均拆為非泛型具體 `private struct ...: View`，避免單一 View 泛類型嵌套過深導致 Swift runtime `TypeDecoder` 堆疊溢位。
@MainActor
public struct InspectorPanelView: View {
    @Bindable private var store: EditorStore

    public init(store: EditorStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            InspectorTabBarView(store: store)
            Divider().overlay(Color.white.opacity(0.08))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch store.inspectorTab {
                    case .properties:
                        InspectorPropertiesTabView(store: store)
                    case .effects:
                        InspectorEffectsTabView(store: store)
                            .environment(\.preciseEffectDrag, true)
                    case .speed:
                        InspectorSpeedTabView(store: store)
                    case .upscaler:
                        InspectorUpscalerTabView(store: store)
                    }
                }
                .padding(14)
            }

            .id(store.selectedLayerID)
            .scrollDismissesKeyboard(.interactively)
            Divider().overlay(Color.white.opacity(0.08))
            InspectorExportFooterView(store: store)
        }
        .background(Studio.panel)
        .foregroundStyle(.white)
    }
}

// MARK: - 分頁列

@MainActor
private struct InspectorTabBarView: View {
    @Bindable var store: EditorStore

    var body: some View {
        Picker("檢視器分頁", selection: $store.inspectorTab) {
            ForEach(InspectorTab.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - 1. 屬性分頁（Transform + Motion Blur + Crop + Audio）

@MainActor
private struct InspectorPropertiesTabView: View {
    @State private var timing = true
    @State private var transform = true
    let store: EditorStore

    var body: some View {
        if let layer = store.selectedLayer {
            if layer.type == .text {
                TextLayerInspector(store: store, layer: layer)
                    .id(layer.id)
            }
            StudioSectionHeader(title: "片段時間", expanded: $timing)
            if timing { InspectorLayerTimingCard(store: store, layer: layer) }

            if layer.type == .audio {
                InspectorAudioControlsCard(store: store, layer: layer)
            } else {
                InspectorBlendAndMotionBlurCard(store: store, layer: layer)
                StudioSectionHeader(title: "變形", expanded: $transform)
                if transform { InspectorTransformCard(store: store, layer: layer) }
                InspectorFlipReverseCard(store: store, layer: layer)
                if layer.type != .null {
                    InspectorMaskSection(store: store, layer: layer, effect: nil)
                }

                if layer.type != .null && layer.type != .adjustment {
                    InspectorCropCard(store: store, layer: layer)
                }
            }

            Button(role: .destructive) {
                store.deleteLayer(id: layer.id)
            } label: {
                Label("刪除此素材片段", systemImage: "trash.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .tint(.red)
        } else {
            InspectorNoLayerSelectedCard()
        }
    }
}

@MainActor
private struct InspectorBlendAndMotionBlurCard: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
    // 混合模式與動態模糊
    VStack(spacing: 10) {
        HStack {
            Text("混合模式")
                .font(.subheadline)
            Spacer()
            Picker("混合模式", selection: Binding(
                get: { layer.blendMode },
                set: { newMode in
                    mutateInspectorLayer(store: store, layer.id, label: "變更混合模式") { $0.blendMode = newMode }
                }
            )) {
                ForEach(BlendMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.menu)
        }

        Toggle(isOn: Binding(
            get: { layer.isMotionBlurEnabled },
            set: { store.updateMotionBlur(layerID: layer.id, enabled: $0) }
        )) {
            Label("動態模糊", systemImage: "wind")
                .font(.subheadline)
        }
        .tint(.orange)
    }
    .padding(12)
    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    }
}

@MainActor
private struct InspectorFlipReverseCard: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
    // 翻轉與倒放控制區
    VStack(alignment: .leading, spacing: 10) {
        Text("翻轉與倒放")
            .font(.subheadline.weight(.semibold))

        HStack(spacing: 8) {
            Button {
                store.toggleFlipHorizontal(layerID: layer.id)
            } label: {
                Label("水平反轉", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(layer.transform.flipHorizontal ? Studio.accent : .gray)

            Button {
                store.toggleFlipVertical(layerID: layer.id)
            } label: {
                Label("垂直反轉", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(layer.transform.flipVertical ? Studio.accent : .gray)
        }

        if layer.type == .video {
            Toggle(isOn: Binding(
                get: { layer.isReversed },
                set: { newVal in
                    if newVal != layer.isReversed {
                        store.toggleReverseLayer(layerID: layer.id)
                    }
                }
            )) {
                Label("片段倒放 (Reverse)", systemImage: "backward.fill")
                    .font(.subheadline)
            }
            .tint(.purple)
        }
    }
    .padding(12)
    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    }
}

@MainActor
private struct InspectorCropCard: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
    if layer.type != .null && layer.type != .adjustment {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("裁切")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    store.resetCrop(layerID: layer.id)
                } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(Studio.accent)
                .disabled(layer.transform.crop.isZero)
                .accessibilityLabel("重置素材裁切")
            }

            InspectorNumericSliderRow(
                label: "上",
                value: Binding(
                    get: { layer.transform.crop.top * 100.0 },
                    set: { v in
                        mutateInspectorLayer(store: store, layer.id, label: "調整上邊裁切") { target in
                            let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                            target.transform.crop.top = min(clamped, 0.95 - target.transform.crop.bottom)
                        }
                    }
                ),
                range: 0...95,
                unit: "%",
                defaultValue: 0.0
            )

            InspectorNumericSliderRow(
                label: "下",
                value: Binding(
                    get: { layer.transform.crop.bottom * 100.0 },
                    set: { v in
                        mutateInspectorLayer(store: store, layer.id, label: "調整下邊裁切") { target in
                            let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                            target.transform.crop.bottom = min(clamped, 0.95 - target.transform.crop.top)
                        }
                    }
                ),
                range: 0...95,
                unit: "%",
                defaultValue: 0.0
            )

            InspectorNumericSliderRow(
                label: "左",
                value: Binding(
                    get: { layer.transform.crop.left * 100.0 },
                    set: { v in
                        mutateInspectorLayer(store: store, layer.id, label: "調整左邊裁切") { target in
                            let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                            target.transform.crop.left = min(clamped, 0.95 - target.transform.crop.right)
                        }
                    }
                ),
                range: 0...95,
                unit: "%",
                defaultValue: 0.0
            )

            InspectorNumericSliderRow(
                label: "右",
                value: Binding(
                    get: { layer.transform.crop.right * 100.0 },
                    set: { v in
                        mutateInspectorLayer(store: store, layer.id, label: "調整右邊裁切") { target in
                            let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                            target.transform.crop.right = min(clamped, 0.95 - target.transform.crop.left)
                        }
                    }
                ),
                range: 0...95,
                unit: "%",
                defaultValue: 0.0
            )
        }
        .padding(12)
        .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    }
    }
}

@MainActor
private struct InspectorAudioControlsCard: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
    let currentVolumeDB: Double = {
        if case .audio(_, let volumeDB) = layer.payload {
            return volumeDB
        }
        return 0.0
    }()
    let allBeats = store.project.beatMarkers
    let totalBeatCount = allBeats.count
    let layerAutoBeatCount = allBeats.filter {
        $0.sourceLayerID == layer.id || ($0.isAutoDetected && $0.sourceLayerID == nil)
    }.count
    let manualBeatCount = allBeats.filter { !$0.isAutoDetected }.count
    let isMuted = !layer.isEnabled

    return VStack(alignment: .leading, spacing: 12) {
        InspectorAudioReverse(store: store, layer: layer)
        HStack(spacing: 8) {
            Label("音訊控制 (Audio)", systemImage: "waveform")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text(isMuted ? "已靜音" : "啟用中")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isMuted ? Color.orange : Color.teal)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    (isMuted ? Color.orange : Color.teal).opacity(0.18),
                    in: RoundedRectangle(cornerRadius: Studio.radiusControl)
                )
        }

        Toggle(isOn: Binding(
            get: { layer.isEnabled },
            set: { newVal in
                if newVal != layer.isEnabled {
                    store.toggleLayerEnabled(layerID: layer.id)
                }
            }
        )) {
            Label(
                layer.isEnabled ? "啟用音訊" : "靜音（已停用音訊）",
                systemImage: layer.isEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill"
            )
            .font(.subheadline)
        }
        .tint(.teal)
        .disabled(layer.isLocked)

        InspectorNumericSliderRow(
            label: "音量",
            value: Binding(
                get: { currentVolumeDB.clamped(to: -60.0...12.0) },
                set: { newDB in
                    store.updateAudioVolume(layerID: layer.id, volumeDB: newDB)
                }
            ),
            range: -60.0...12.0,
            unit: " dB",
            defaultValue: 0.0,
            onReset: {
                store.updateAudioVolume(layerID: layer.id, volumeDB: 0.0)
            },
            onEditingChanged: { editing in
                if editing {
                    store.beginTransformSliderEdit(label: "調整音訊音量")
                } else {
                    store.endTransformSliderEdit()
                }
            }
        )
        .disabled(layer.isLocked)
        .opacity(layer.isLocked ? 0.5 : (isMuted ? 0.65 : 1.0))

        Divider().overlay(Color.white.opacity(0.08))

        // 節拍標記管理 (Beat Markers)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("節拍標記管理", systemImage: "metronome.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                Spacer()
                Text("目前節拍點：\(totalBeatCount) 個")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(totalBeatCount > 0 ? Color.red.opacity(0.95) : Color.secondary)
            }

            Text("時間軸上的紅色標記線為音訊節拍點，可供播放頭、片段與關鍵幀磁吸對齊；移除音訊時，此音訊自動偵測的節拍點會一併清除。")
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.60))
                .fixedSize(horizontal: false, vertical: true)

            if totalBeatCount > 0 {
                Text("此音訊自動偵測：\(layerAutoBeatCount) 個 · 手動標記：\(manualBeatCount) 個")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.55))
            }

            Button {
                store.detectBeatsForAudioLayer(layerID: layer.id)
            } label: {
                HStack(spacing: 6) {
                    if store.isAnalyzingAudio {
                        ProgressView()
                            .controlSize(.mini)
                        Text("正在偵測節拍點…")
                    } else {
                        Text("🎵 自動偵測節拍點")
                    }
                }
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(Studio.accent)
            .disabled(store.isAnalyzingAudio || layer.isLocked)

            Button(role: .destructive) {
                store.clearAutoBeatMarkers(forLayerID: layer.id)
            } label: {
                Label("清除節拍點", systemImage: "xmark.circle")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.red)
            .disabled(layerAutoBeatCount == 0 || store.isAnalyzingAudio)

            if totalBeatCount > layerAutoBeatCount {
                Button(role: .destructive) {
                    store.clearAllBeatMarkers()
                } label: {
                    Label("清除全部節拍點（含手動，共 \(totalBeatCount) 個）", systemImage: "trash")
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.orange)
                .disabled(store.isAnalyzingAudio)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }
    .padding(12)
    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    }
}

@MainActor
private struct InspectorLayerTimingCard: View {
    let store: EditorStore
    let layer: Layer

    @State private var activeTimingDragMaxDuration: Double?
    @State private var isDraggingInPointSlider: Bool = false

    var body: some View {
    let minDuration = max(0.05, 1.0 / max(1.0, store.activeComposition.fps))
    let bounds = store.trimBounds(for: layer)
    let currentIn = layer.inPoint.seconds
    let currentOut = layer.outPoint.seconds
    let currentDuration = max(0.0, currentOut - currentIn)
    let maxAllowedOut = bounds.maxOut ?? max(600.0, currentOut)
    let safeMaxOut = max(currentIn + minDuration, maxAllowedOut)
    let isUnbounded = bounds.maxOut == nil

    let computedMaxDuration: Double = {
        if let maxOut = bounds.maxOut {
            return max(minDuration, maxOut - currentIn)
        }
        let desired = max(
            store.activeComposition.duration.seconds + 10.0,
            currentDuration + 10.0,
            30.0
        )
        return min(max(minDuration, safeMaxOut - currentIn), desired)
    }()
    let effectiveMaxDuration = max(minDuration, activeTimingDragMaxDuration ?? computedMaxDuration)
    let durationSliderUpper = max(minDuration + 0.01, effectiveMaxDuration)
    let canSlideDuration = (effectiveMaxDuration - minDuration) > 1e-4

    let minIn = bounds.minIn
    let maxIn = max(minIn, currentOut - minDuration)
    let inPointSliderUpper = max(minIn + 0.01, maxIn)
    let canAdjustIn = (maxIn - minIn) > 1e-4

    return VStack(alignment: .leading, spacing: 10) {
        // 標題與時間摘要
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(layer.name)
                    .font(.headline)
                    .lineLimit(1)
                if layer.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Text(layer.type.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accent.opacity(0.24), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    .foregroundStyle(Studio.accent)
            }
            Text(String(format: "入點 %.2fs · 出點 %.2fs · 時長 %.2fs",
                        currentIn,
                        currentOut,
                        currentDuration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }

        Divider().overlay(Color.white.opacity(0.08))

        // 互動時長與入點控制（圖層鎖定時停用）
        VStack(alignment: .leading, spacing: 10) {
            // 時長控制
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("時長")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2fs", currentDuration))
                        .font(.caption.monospacedDigit())
                    InspectorTimingNudgeButton(title: "-0.5s", disabled: currentDuration <= minDuration + 1e-4) {
                        let nextOut = (currentOut - 0.5).clamped(to: (currentIn + minDuration)...safeMaxOut)
                        store.setLayerTiming(
                            layerID: layer.id,
                            inPoint: layer.inPoint,
                            outPoint: .fromSeconds(nextOut),
                            label: "調整圖層長度"
                        )
                    }
                    InspectorTimingNudgeButton(title: "+0.5s", disabled: currentOut >= safeMaxOut - 1e-4) {
                        let nextOut = (currentOut + 0.5).clamped(to: (currentIn + minDuration)...safeMaxOut)
                        store.setLayerTiming(
                            layerID: layer.id,
                            inPoint: layer.inPoint,
                            outPoint: .fromSeconds(nextOut),
                            label: "調整圖層長度"
                        )
                    }
                }

                StudioMicroSlider(
                    value: Binding(
                        get: { currentDuration.clamped(to: minDuration...durationSliderUpper) },
                        set: { newDur in
                            let clampedDur = newDur.clamped(to: minDuration...effectiveMaxDuration)
                            let nextOut = (currentIn + clampedDur).clamped(to: (currentIn + minDuration)...safeMaxOut)
                            if activeTimingDragMaxDuration != nil {
                                store.updateLayerTrimDuringDrag(
                                    layerID: layer.id,
                                    inPoint: layer.inPoint,
                                    outPoint: .fromSeconds(nextOut),
                                    allowExtendComposition: true
                                )
                            } else {
                                store.setLayerTiming(
                                    layerID: layer.id,
                                    inPoint: layer.inPoint,
                                    outPoint: .fromSeconds(nextOut),
                                    label: "調整圖層長度"
                                )
                            }
                        }
                    ),
                    in: minDuration...durationSliderUpper,
                    onEditingChanged: { editing in
                        if editing {
                            activeTimingDragMaxDuration = computedMaxDuration
                            store.beginLayerTrim(layerID: layer.id)
                        } else if activeTimingDragMaxDuration != nil {
                            store.endLayerTrim(layerID: layer.id)
                            activeTimingDragMaxDuration = nil
                        }
                    }
                )
                .controlSize(.mini)
                .disabled(!canSlideDuration)

                if isUnbounded {
                    HStack(spacing: 6) {
                        Text("快速調整")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        InspectorTimingNudgeButton(title: "-1s", disabled: currentDuration <= minDuration + 1e-4) {
                            let nextOut = (currentOut - 1.0).clamped(to: (currentIn + minDuration)...safeMaxOut)
                            store.setLayerTiming(
                                layerID: layer.id,
                                inPoint: layer.inPoint,
                                outPoint: .fromSeconds(nextOut),
                                label: "調整圖層長度"
                            )
                        }
                        InspectorTimingNudgeButton(title: "+1s", disabled: currentOut >= safeMaxOut - 1e-4) {
                            let nextOut = (currentOut + 1.0).clamped(to: (currentIn + minDuration)...safeMaxOut)
                            store.setLayerTiming(
                                layerID: layer.id,
                                inPoint: layer.inPoint,
                                outPoint: .fromSeconds(nextOut),
                                label: "調整圖層長度"
                            )
                        }
                        InspectorTimingNudgeButton(title: "+5s", disabled: currentOut >= safeMaxOut - 1e-4) {
                            let nextOut = (currentOut + 5.0).clamped(to: (currentIn + minDuration)...safeMaxOut)
                            store.setLayerTiming(
                                layerID: layer.id,
                                inPoint: layer.inPoint,
                                outPoint: .fromSeconds(nextOut),
                                label: "調整圖層長度"
                            )
                        }
                    }
                }
            }

            // 入點控制
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("入點")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2fs", currentIn))
                        .font(.caption.monospacedDigit())
                    InspectorTimingNudgeButton(title: "-0.1s", disabled: currentIn <= minIn + 1e-4) {
                        let nextIn = (currentIn - 0.1).clamped(to: minIn...maxIn)
                        store.setLayerTiming(
                            layerID: layer.id,
                            inPoint: .fromSeconds(nextIn),
                            outPoint: layer.outPoint,
                            label: "調整圖層入點"
                        )
                    }
                    InspectorTimingNudgeButton(title: "+0.1s", disabled: currentIn >= maxIn - 1e-4) {
                        let nextIn = (currentIn + 0.1).clamped(to: minIn...maxIn)
                        store.setLayerTiming(
                            layerID: layer.id,
                            inPoint: .fromSeconds(nextIn),
                            outPoint: layer.outPoint,
                            label: "調整圖層入點"
                        )
                    }
                }

                StudioMicroSlider(
                    value: Binding(
                        get: { currentIn.clamped(to: minIn...inPointSliderUpper) },
                        set: { newIn in
                            let clampedIn = newIn.clamped(to: minIn...maxIn)
                            if isDraggingInPointSlider {
                                store.updateLayerTrimDuringDrag(
                                    layerID: layer.id,
                                    inPoint: .fromSeconds(clampedIn),
                                    outPoint: layer.outPoint,
                                    allowExtendComposition: true
                                )
                            } else {
                                store.setLayerTiming(
                                    layerID: layer.id,
                                    inPoint: .fromSeconds(clampedIn),
                                    outPoint: layer.outPoint,
                                    label: "調整圖層入點"
                                )
                            }
                        }
                    ),
                    in: minIn...inPointSliderUpper,
                    onEditingChanged: { editing in
                        if editing {
                            isDraggingInPointSlider = true
                            store.beginLayerTrim(layerID: layer.id)
                        } else if isDraggingInPointSlider {
                            isDraggingInPointSlider = false
                            store.endLayerTrim(layerID: layer.id)
                        }
                    }
                )
                .controlSize(.mini)
                .disabled(!canAdjustIn)
            }

            // 快速對齊長度按鈕列
            HStack(spacing: 6) {
                Button {
                    store.matchLayerToCompositionDuration(layerID: layer.id)
                } label: {
                    Label("貼齊合成全長", systemImage: "arrow.left.and.right.square")
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(Studio.accent)

                Button {
                    store.matchLayerToContentEnd(layerID: layer.id)
                } label: {
                    Label("對齊片段尾端", systemImage: "arrow.right.to.line")
                        .font(.caption2.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(Studio.accent)
            }
        }
        .disabled(layer.isLocked)
        .opacity(layer.isLocked ? 0.5 : 1.0)
    }
    .padding(12)
    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
        .onChange(of: store.selectedLayerID) { _, _ in
            activeTimingDragMaxDuration = nil
            isDraggingInPointSlider = false
        }
    }
}

@MainActor
private struct InspectorTimingNudgeButton: View {
    let title: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.white.opacity(disabled ? 0.04 : 0.12), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .foregroundStyle(disabled ? Color.white.opacity(0.3) : Color.white)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

@MainActor
private struct InspectorTransformCard: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
    let localTime = store.playheadTime - layer.startTime
    let showSeparateScaleSliders = layer.transform.separateScaleDimensions || !layer.transform.uniformScaleLocked

    return VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
            Text("幾何變換 (Transform)")
                .font(.subheadline.weight(.semibold))
            Spacer()

            Button {
                store.isCanvasSnapEnabled.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "scope")
                    Text("磁吸")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(store.isCanvasSnapEnabled ? Studio.accent : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    store.isCanvasSnapEnabled ? Studio.accent.opacity(0.18) : Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: Studio.radiusControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(
                        store.isCanvasSnapEnabled ? Studio.accent.opacity(0.55) : Color.white.opacity(0.14),
                        lineWidth: 0.75
                    )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.isCanvasSnapEnabled ? "關閉參數磁吸" : "開啟參數磁吸")

            Button {
                store.resetTransform(layerID: layer.id)
            } label: {
                Label("重置", systemImage: "arrow.counterclockwise")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(Studio.accent)
            .accessibilityLabel("重置全部幾何變換")
        }

        // 位置區塊（子標題 + X/Y 分離切換 + 位置 X/Y 滑桿）
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("位置")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle(isOn: Binding(
                    get: { layer.transform.separateDimensions },
                    set: { store.setSeparateDimensions(layerID: layer.id, enabled: $0) }
                )) {
                    Text("X/Y 分離")
                        .font(.caption2.weight(.semibold))
                }
                .toggleStyle(.button)
                .controlSize(.mini)
                .tint(layer.transform.separateDimensions ? Studio.accent : .gray)
            }

            InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .positionX)
            InspectorNumericSliderRow(
                label: "位置 X",
                value: Binding(
                    get: {
                        layer.transform.separateDimensions
                            ? activeTransformValue(of: layer.transform.positionX, localTime: localTime)
                            : activeTransformValue(of: layer.transform.position, localTime: localTime).x
                    },
                    set: { v in
                        store.updatePositionAxisWithSnap(layerID: layer.id, isY: false, rawValue: v)
                    }
                ),
                range: -1500...1500,
                unit: "px",
                defaultValue: 0.0,
                onReset: {
                    store.clearActiveSnapGuides()
                    mutateInspectorLayer(store: store, layer.id, label: "重置位置 X") { target in
                        let t = store.playheadTime - target.startTime
                        if target.transform.separateDimensions {
                            if let idx = target.transform.positionX.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                target.transform.positionX.keyframes[idx].value = 0.0
                            } else {
                                target.transform.positionX.staticValue = 0.0
                            }
                            target.transform.position.staticValue.x = 0.0
                        } else {
                            if let idx = target.transform.position.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                target.transform.position.keyframes[idx].value.x = 0.0
                            } else {
                                target.transform.position.staticValue.x = 0.0
                            }
                            target.transform.positionX.staticValue = 0.0
                        }
                    }
                },
                onEditingChanged: { editing in
                    if editing {
                        store.beginTransformSliderEdit(label: "調整位置 X")
                    } else {
                        store.endTransformSliderEdit()
                    }
                }
            )

            InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .positionY)
            InspectorNumericSliderRow(
                label: "位置 Y",
                value: Binding(
                    get: {
                        layer.transform.separateDimensions
                            ? activeTransformValue(of: layer.transform.positionY, localTime: localTime)
                            : activeTransformValue(of: layer.transform.position, localTime: localTime).y
                    },
                    set: { v in
                        store.updatePositionAxisWithSnap(layerID: layer.id, isY: true, rawValue: v)
                    }
                ),
                range: -1500...1500,
                unit: "px",
                defaultValue: 0.0,
                onReset: {
                    store.clearActiveSnapGuides()
                    mutateInspectorLayer(store: store, layer.id, label: "重置位置 Y") { target in
                        let t = store.playheadTime - target.startTime
                        if target.transform.separateDimensions {
                            if let idx = target.transform.positionY.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                target.transform.positionY.keyframes[idx].value = 0.0
                            } else {
                                target.transform.positionY.staticValue = 0.0
                            }
                            target.transform.position.staticValue.y = 0.0
                        } else {
                            if let idx = target.transform.position.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                target.transform.position.keyframes[idx].value.y = 0.0
                            } else {
                                target.transform.position.staticValue.y = 0.0
                            }
                            target.transform.positionY.staticValue = 0.0
                        }
                    }
                },
                onEditingChanged: { editing in
                    if editing {
                        store.beginTransformSliderEdit(label: "調整位置 Y")
                    } else {
                        store.endTransformSliderEdit()
                    }
                }
            )
        }

        Divider().overlay(Color.white.opacity(0.08))

        // 縮放區塊（子標題 + 獨立 X/Y 分離切換 + 單一或獨立 X/Y 滑桿）
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("縮放")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(layer.type == .text ? (layer.followsSubtitleCenter ? "基準：文字中心" : "基準：自訂錨點") : "基準：素材中心")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.5))
                Spacer()
                if !layer.transform.separateScaleDimensions && !layer.transform.uniformScaleLocked {
                    Button {
                        mutateInspectorLayer(store: store, layer.id, label: "鎖定等比縮放") { target in
                            let avg = (target.transform.scale.staticValue.x + target.transform.scale.staticValue.y) * 0.5
                            target.transform.scale.staticValue = Vec2(x: avg, y: avg)
                            target.transform.scaleX.staticValue = avg
                            target.transform.scaleY.staticValue = avg
                            target.transform.uniformScaleLocked = true
                        }
                    } label: {
                        Label("鎖定比例", systemImage: "lock.open")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.gray)
                }
                Toggle(isOn: Binding(
                    get: { layer.transform.separateScaleDimensions },
                    set: { store.setSeparateScaleDimensions(layerID: layer.id, enabled: $0) }
                )) {
                    Text("X/Y 分離")
                        .font(.caption2.weight(.semibold))
                }
                .toggleStyle(.button)
                .controlSize(.mini)
                .tint(layer.transform.separateScaleDimensions ? Studio.accent : .gray)
            }

            if showSeparateScaleSliders {
                InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .scaleX)
                InspectorNumericSliderRow(
                    label: "縮放 X",
                    value: Binding(
                        get: {
                            layer.transform.separateScaleDimensions
                                ? activeTransformValue(of: layer.transform.scaleX, localTime: localTime)
                                : activeTransformValue(of: layer.transform.scale, localTime: localTime).x
                        },
                        set: { v in
                            store.updateScaleWithSnap(layerID: layer.id, axis: .x, rawPercent: v)
                        }
                    ),
                    range: 0...500,
                    unit: "%",
                    defaultValue: 100.0,
                    onReset: {
                        store.clearActiveSnapGuides()
                        mutateInspectorLayer(store: store, layer.id, label: "重置縮放 X") { target in
                            let t = store.playheadTime - target.startTime
                            if target.transform.separateScaleDimensions {
                                if let idx = target.transform.scaleX.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                    target.transform.scaleX.keyframes[idx].value = 100.0
                                } else {
                                    target.transform.scaleX.staticValue = 100.0
                                }
                                target.transform.scale.staticValue.x = 100.0
                            } else {
                                if let idx = target.transform.scale.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                    target.transform.scale.keyframes[idx].value.x = 100.0
                                } else {
                                    target.transform.scale.staticValue.x = 100.0
                                }
                                target.transform.scaleX.staticValue = 100.0
                            }
                        }
                    },
                    onEditingChanged: { editing in
                        if editing {
                            store.beginTransformSliderEdit(label: "調整縮放 X")
                        } else {
                            store.endTransformSliderEdit()
                        }
                    }
                )

                InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .scaleY)
                InspectorNumericSliderRow(
                    label: "縮放 Y",
                    value: Binding(
                        get: {
                            layer.transform.separateScaleDimensions
                                ? activeTransformValue(of: layer.transform.scaleY, localTime: localTime)
                                : activeTransformValue(of: layer.transform.scale, localTime: localTime).y
                        },
                        set: { v in
                            store.updateScaleWithSnap(layerID: layer.id, axis: .y, rawPercent: v)
                        }
                    ),
                    range: 0...500,
                    unit: "%",
                    defaultValue: 100.0,
                    onReset: {
                        store.clearActiveSnapGuides()
                        mutateInspectorLayer(store: store, layer.id, label: "重置縮放 Y") { target in
                            let t = store.playheadTime - target.startTime
                            if target.transform.separateScaleDimensions {
                                if let idx = target.transform.scaleY.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                    target.transform.scaleY.keyframes[idx].value = 100.0
                                } else {
                                    target.transform.scaleY.staticValue = 100.0
                                }
                                target.transform.scale.staticValue.y = 100.0
                            } else {
                                if let idx = target.transform.scale.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                    target.transform.scale.keyframes[idx].value.y = 100.0
                                } else {
                                    target.transform.scale.staticValue.y = 100.0
                                }
                                target.transform.scaleY.staticValue = 100.0
                            }
                        }
                    },
                    onEditingChanged: { editing in
                        if editing {
                            store.beginTransformSliderEdit(label: "調整縮放 Y")
                        } else {
                            store.endTransformSliderEdit()
                        }
                    }
                )
            } else {
                InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .scale)
                InspectorNumericSliderRow(
                    label: "縮放",
                    value: Binding(
                        get: { activeTransformValue(of: layer.transform.scale, localTime: localTime).x },
                        set: { v in
                            store.updateScaleWithSnap(layerID: layer.id, axis: .both, rawPercent: v)
                        }
                    ),
                    range: 0...500,
                    unit: "%",
                    defaultValue: 100.0,
                    onReset: {
                        store.clearActiveSnapGuides()
                        mutateInspectorLayer(store: store, layer.id, label: "重置縮放") { target in
                            let t = store.playheadTime - target.startTime
                            if let idx = target.transform.scale.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                                target.transform.scale.keyframes[idx].value = Vec2(x: 100.0, y: 100.0)
                            } else {
                                target.transform.scale.staticValue = Vec2(x: 100.0, y: 100.0)
                            }
                            target.transform.scaleX.staticValue = 100.0
                            target.transform.scaleY.staticValue = 100.0
                        }
                    },
                    onEditingChanged: { editing in
                        if editing {
                            store.beginTransformSliderEdit(label: "調整縮放")
                        } else {
                            store.endTransformSliderEdit()
                        }
                    }
                )
            }
        }

        Divider().overlay(Color.white.opacity(0.08))

        // 旋轉與不透明度區塊
        VStack(alignment: .leading, spacing: 8) {
            InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .rotation)
            InspectorNumericSliderRow(
                label: "旋轉",
                value: Binding(
                    get: { activeTransformValue(of: layer.transform.rotation, localTime: localTime) },
                    set: { v in
                        store.updateRotationWithSnap(layerID: layer.id, rawDegrees: v)
                    }
                ),
                range: -360...360,
                unit: "°",
                defaultValue: 0.0,
                onReset: {
                    store.clearActiveSnapGuides()
                    mutateInspectorLayer(store: store, layer.id, label: "重置旋轉") { target in
                        let t = store.playheadTime - target.startTime
                        if let idx = target.transform.rotation.keyframes.firstIndex(where: { abs($0.time.seconds - t.seconds) < 0.005 }) {
                            target.transform.rotation.keyframes[idx].value = 0.0
                        } else {
                            target.transform.rotation.staticValue = 0.0
                        }
                    }
                },
                onEditingChanged: { editing in
                    if editing {
                        store.isActivelyRotating = true
                        store.beginTransformSliderEdit(label: "調整旋轉")
                    } else {
                        store.isActivelyRotating = false
                        store.endTransformSliderEdit()
                    }
                }
            )

            if layer.type != .audio {
                InspectorRotationAnchorSection(store: store, layer: layer)
            }

            InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .opacity)
            InspectorNumericSliderRow(
                label: "不透明度",
                value: Binding(
                    get: { activeTransformValue(of: layer.transform.opacity, localTime: localTime) },
                    set: { v in store.updateOpacity(layerID: layer.id, value: v) }
                ),
                range: 0...100,
                unit: "%",
                defaultValue: 100.0,
                onReset: {
                    store.updateOpacity(layerID: layer.id, value: 100.0)
                },
                onEditingChanged: { editing in
                    if editing {
                        store.beginTransformSliderEdit(label: "調整不透明度")
                    } else {
                        store.endTransformSliderEdit()
                    }
                }
            )
        }

        // 快速對齊與貼合畫布
        HStack(spacing: 6) {
            Button {
                store.centerLayerInCanvas(layerID: layer.id)
            } label: {
                Label("置中", systemImage: "align.horizontal.center")
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                store.fitLayerToCanvas(layerID: layer.id, fill: false)
            } label: {
                Label("貼合畫布", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                store.fitLayerToCanvas(layerID: layer.id, fill: true)
            } label: {
                Label("填滿畫布", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }
    .padding(12)
    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    }
}

@MainActor
private struct InspectorRotationAnchorSection: View {
    @Bindable var store: EditorStore
    let layer: Layer

    private enum AnchorInputField: Hashable {
        case x
        case y
    }

    @State private var anchorXText: String = ""
    @State private var anchorYText: String = ""
    @FocusState private var focusedAnchorField: AnchorInputField?

    var body: some View {
    let comp = store.activeComposition
    let compW = max(1.0, Double(comp.width))
    let compH = max(1.0, Double(comp.height))
    let anchorCanvas = store.rotationAnchorInCanvas(for: layer)
    let isAtCenter = store.isRotationAnchorAtMediaCenter(for: layer)
    let isUnlocked = store.isAnchorPointUnlocked

    return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) {
            Label(layer.type == .text ? "縮放與旋轉錨點" : "旋轉錨點", systemImage: "scope")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.85))
            Spacer()
            Button {
                focusedAnchorField = nil
                store.resetRotationAnchor(layerID: layer.id)
            } label: {
                Label("重置", systemImage: "arrow.counterclockwise")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .tint(.yellow)
            .disabled(isAtCenter)
            .accessibilityLabel(layer.type == .text ? "重置錨點至文字中心" : "重置旋轉錨點至素材中心")

            Toggle(isOn: $store.isAnchorPointUnlocked) {
                Label(
                    isUnlocked ? "已解鎖" : "解除鎖定",
                    systemImage: isUnlocked ? "lock.open.fill" : "lock.fill"
                )
                .font(.caption2.weight(.semibold))
            }
            .toggleStyle(.button)
            .controlSize(.mini)
            .tint(isUnlocked ? .yellow : .gray)
            .accessibilityLabel(isUnlocked ? "鎖定旋轉錨點" : "解除旋轉錨點鎖定")
        }

        InspectorTransformKeyframeStrip(store: store, layer: layer, channel: .anchorX)

        VStack(alignment: .leading, spacing: 6) {
            InspectorNumericSliderRow(
                label: "錨點 X",
                value: Binding(
                    get: { anchorCanvas.x.clamped(to: 0.0...compW) },
                    set: { v in
                        store.updateRotationAnchorAxisWithSnap(layerID: layer.id, isY: false, rawValue: v)
                    }
                ),
                range: 0...compW,
                unit: "px",
                onEditingChanged: { editing in
                    if editing {
                        store.beginTransformSliderEdit(label: "調整旋轉錨點 X")
                    } else {
                        store.endTransformSliderEdit()
                    }
                }
            )

            InspectorNumericSliderRow(
                label: "錨點 Y",
                value: Binding(
                    get: { anchorCanvas.y.clamped(to: 0.0...compH) },
                    set: { v in
                        store.updateRotationAnchorAxisWithSnap(layerID: layer.id, isY: true, rawValue: v)
                    }
                ),
                range: 0...compH,
                unit: "px",
                onEditingChanged: { editing in
                    if editing {
                        store.beginTransformSliderEdit(label: "調整旋轉錨點 Y")
                    } else {
                        store.endTransformSliderEdit()
                    }
                }
            )

            HStack(spacing: 6) {
                anchorAxisTextField(axis: "X", text: $anchorXText, field: .x, layerID: layer.id)
                anchorAxisTextField(axis: "Y", text: $anchorYText, field: .y, layerID: layer.id)
                Button("套用") {
                    commitAnchorManualInput(layerID: layer.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(.yellow)
            }
        }
        .disabled(!isUnlocked)
        .opacity(isUnlocked ? 1.0 : 0.5)

        HStack(spacing: 4) {
            Text("範圍：0–\(comp.width) × 0–\(comp.height) px")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.45))
            if let snapped = store.activeAnchorSnapPoint {
                Text("· 已吸附：\(snapped.kind.displayName)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Studio.keyframe)
            } else if !isUnlocked {
                Text("· 開啟「解除鎖定」後可拖曳畫布或輸入座標")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
    }
    .padding(10)
    .background(
        RoundedRectangle(cornerRadius: 8)
            .fill(isUnlocked ? Studio.keyframe.opacity(0.08) : Color.white.opacity(0.03))
    )
    .overlay(
        RoundedRectangle(cornerRadius: 8)
            .stroke(isUnlocked ? Studio.keyframe.opacity(0.35) : Color.white.opacity(0.07), lineWidth: 0.75)
    )
    .onAppear {
        syncAnchorInputFields(from: anchorCanvas)
    }
    .onChange(of: anchorCanvas) { _, newValue in
        if focusedAnchorField == nil {
            syncAnchorInputFields(from: newValue)
        }
    }
    .onChange(of: focusedAnchorField) { oldField, newField in
        if oldField != nil && newField == nil {
            commitAnchorManualInput(layerID: layer.id)
        }
    }
        .onChange(of: store.selectedLayerID) { _, _ in
            focusedAnchorField = nil
            if let selected = store.selectedLayer, selected.type != .audio {
                syncAnchorInputFields(from: store.rotationAnchorInCanvas(for: selected))
            }
        }
        .onChange(of: store.isAnchorPointUnlocked) { _, unlocked in
            if !unlocked {
                focusedAnchorField = nil
            }
        }
    }

    @ViewBuilder
    private func anchorAxisTextField(
        axis: String,
        text: Binding<String>,
        field: AnchorInputField,
        layerID: UUID
    ) -> some View {
        HStack(spacing: 4) {
            Text(axis)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.65))
            #if canImport(UIKit)
            TextField(axis, text: text)
                .font(.system(size: 11, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .keyboardType(.decimalPad)
                .focused($focusedAnchorField, equals: field)
                .onSubmit {
                    commitAnchorManualInput(layerID: layerID)
                }
            #else
            TextField(axis, text: text)
                .font(.system(size: 11, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .focused($focusedAnchorField, equals: field)
                .onSubmit {
                    commitAnchorManualInput(layerID: layerID)
                }
            #endif
        }
    }

    private func syncAnchorInputFields(from point: Vec2) {
        anchorXText = String(format: "%.1f", point.x)
        anchorYText = String(format: "%.1f", point.y)
    }

    private func commitAnchorManualInput(layerID: UUID) {
        guard let layer = store.activeComposition.layers.first(where: { $0.id == layerID }) else {
            focusedAnchorField = nil
            return
        }
        let comp = store.activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let current = store.rotationAnchorInCanvas(for: layer)

        let parsedX = Double(anchorXText.trimmingCharacters(in: .whitespacesAndNewlines))
        let parsedY = Double(anchorYText.trimmingCharacters(in: .whitespacesAndNewlines))
        let clampedX = (parsedX?.isFinite == true ? parsedX! : current.x).clamped(to: 0.0...compW)
        let clampedY = (parsedY?.isFinite == true ? parsedY! : current.y).clamped(to: 0.0...compH)

        if abs(clampedX - current.x) >= 0.05 || abs(clampedY - current.y) >= 0.05 {
            store.setRotationAnchorManual(layerID: layerID, x: clampedX, y: clampedY)
        }
        syncAnchorInputFields(from: Vec2(x: clampedX, y: clampedY))
        focusedAnchorField = nil
    }
}

@MainActor
private struct InspectorTransformKeyframeStrip: View {
    let store: EditorStore
    let layer: Layer
    let channel: TransformCurveChannel

    var body: some View {
    let localTime = max(.zero, store.playheadTime - layer.startTime)
    let kfTimes = EditorStore.transformKeyframeTimes(in: layer.transform, channel: channel)
    let hasKeyframes = !kfTimes.isEmpty
    let isOnKeyframe = kfTimes.contains { abs($0 - localTime.seconds) < 0.005 }
    let hasPrev = kfTimes.contains { $0 < localTime.seconds - 0.005 }
    let hasNext = kfTimes.contains { $0 > localTime.seconds + 0.005 }

    return InspectorKeyframeControlBar(
        hasKeyframes: hasKeyframes,
        isOnKeyframe: isOnKeyframe,
        hasPrev: hasPrev,
        hasNext: hasNext,
        keyframeCount: kfTimes.count,
        showCountBadge: true,
        showCurveButton: true,
        stopwatchAccessibilityLabel: "\(channel.rawValue) 關鍵幀碼錶",
        curveAccessibilityLabel: "編輯 \(channel.rawValue) 曲線",
        onToggleAnimation: {
            store.toggleTransformAnimation(layerID: layer.id, channel: channel)
        },
        onStepPrev: {
            store.stepToTransformKeyframe(layerID: layer.id, channel: channel, next: false)
        },
        onToggleKeyframe: {
            store.toggleTransformKeyframe(layerID: layer.id, channel: channel)
        },
        onStepNext: {
            store.stepToTransformKeyframe(layerID: layer.id, channel: channel, next: true)
        },
        onOpenCurve: {
            store.openGraphEditor(for: .transform(channel))
        }
    )
    .padding(.top, 2)
    }
}

// MARK: - 2. 特效分頁（別名搜尋選擇器 + 動態參數控制列）

@MainActor
private struct TransitionControls: View {
    let store: EditorStore
    let layer: Layer
    let effect: EffectInstance

    private var mode: String { effect.parameters["mode"]?.staticValue.enumValue ?? "進場" }
    private var sources: [Layer] {
        store.activeComposition.layers.filter { $0.id != layer.id && $0.canTransition }
    }
    private var sourceID: String { effect.parameters["sourceLayer"]?.staticValue.enumValue ?? "" }

    private func set(_ key: String, _ value: String) {
        let newMode = key == "mode" ? value : mode
        let source = sources.first { $0.id.uuidString == (key == "sourceLayer" ? value : sourceID) }
        let half = RationalTime.fromSeconds(0.5)
        let headEnd = min(layer.outPoint, layer.inPoint + half)
        let tailStart = max(layer.inPoint, layer.outPoint - half)
        mutateInspectorLayer(store: store, layer.id, label: "設定轉場") { target in
            guard let i = target.effects.firstIndex(where: { $0.id == effect.id }) else { return }
            target.effects[i].parameters[key] = .init(staticValue: .enumIndex(value))
            // Reposition the two default keys without replacing handles or custom timing.
            guard var progress = effect.parameters["progress"], progress.keyframes.count == 2,
                  progress.keyframes[0].value == .double(0), progress.keyframes[1].value == .double(100) else { return }
            let times = progress.keyframes.map { $0.time + layer.startTime }
            guard times == [layer.inPoint, headEnd] || times == [tailStart, layer.outPoint] else { return }
            var start = newMode == "出場" ? tailStart : layer.inPoint
            var end = newMode == "出場" ? layer.outPoint : headEnd
            if newMode == "雙圖層" {
                guard let source else { return }
                start = max(layer.inPoint, source.inPoint)
                end = min(layer.outPoint, source.outPoint)
            }
            guard start < end else { return }
            progress.keyframes[0].time = start - layer.startTime
            progress.keyframes[1].time = end - layer.startTime
            target.effects[i].parameters["progress"] = progress
        }
    }

    private func timing(_ start: RationalTime, _ end: RationalTime) {
        mutateInspectorLayer(store: store, layer.id, label: "設定轉場時段") { target in
            guard let i = target.effects.firstIndex(where: { $0.id == effect.id }) else { return }
            let progress = target.transitionProgress(from: start, to: end)
            target.effects[i].parameters["progress"] = progress
        }
        store.pause()
        store.seek(to: start)
    }

    var body: some View {
        Picker("轉場模式", selection: Binding(get: { mode }, set: { set("mode", $0) })) {
            Text("進場").tag("進場")
            Text("出場").tag("出場")
            Text("雙圖層 A/B").tag("雙圖層")
        }.pickerStyle(.segmented)
        if mode == "雙圖層" {
            let source = sources.first { $0.id.uuidString == sourceID }
            HStack {
                Text("來源圖層 A")
                Spacer()
                Picker("來源圖層", selection: Binding(get: { source?.id.uuidString ?? "" }, set: { set("sourceLayer", $0) })) {
                    Text("選擇圖層").tag("")
                    ForEach(sources) { item in
                        Text(item.name).tag(item.id.uuidString)
                    }
                }.labelsHidden().pickerStyle(.menu)
            }.font(.caption)
            if let source {
                let start = max(layer.inPoint, source.inPoint)
                let end = min(layer.outPoint, source.outPoint)
                if end <= start {
                    Text("請先讓兩個圖層在時間軸上重疊。").font(.caption).foregroundStyle(.orange)
                } else {
                    Button("套用重疊時段（重設進度關鍵幀）") { timing(start, end) }
                        .font(.caption).buttonStyle(.bordered)
                    Text("0% 顯示 A，100% 顯示目前圖層。僅在兩層同時可見時生效。").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("選擇與目前圖層重疊的素材，或先在時間軸新增另一個圖層。").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            let entrance = mode == "進場"
            let half = RationalTime.fromSeconds(0.5)
            Button(entrance ? "重設進度至片頭 0.5 秒" : "重設進度至片尾 0.5 秒") {
                timing(entrance ? layer.inPoint : max(layer.inPoint, layer.outPoint - half),
                       entrance ? min(layer.outPoint, layer.inPoint + half) : layer.outPoint)
            }.font(.caption).buttonStyle(.bordered)
        }
    }
}

@MainActor
private struct InspectorEffectsTabView: View {
    let store: EditorStore

    @State private var effectSearchQuery: String = ""
    @State private var selectedCategory: EffectCategory?
    @State private var showEffectPicker: Bool = false
    @State private var stackExpansion = EffectStackExpansion()

    @State private var catalogExpansion = EffectCatalogExpansion()
    @State private var pluginMode = false
    @State private var pluginExpansion = EffectGroupExpansion<EffectFamily>()

    private var categorySelection: Binding<EffectCategory?> {
        Binding(get: { selectedCategory }, set: { category in
            selectedCategory = category
            pluginMode = false
            showEffectPicker = true
        })
    }

    private var filteredDescriptors: [EffectDescriptor] {
        let base = EffectRegistry.shared.search(query: effectSearchQuery).filter {
            if $0.id == "fx.echo" || $0.id == "fx.text_animator" {
                return EffectInstance(effectID: $0.id).canAttachSource(to: store.selectedLayer)
            }
            return $0.category != .transition || store.selectedLayer?.canTransition == true
        }
        if pluginMode {
            return base.filter { !EffectRegistry.shared.references(for: $0.id).isEmpty }
        }
        guard let category = selectedCategory else { return base }
        return base.filter { $0.category == category }
    }

    var body: some View {
        Group {
    if let layer = store.selectedLayer {
        let results = filteredDescriptors
        // 特效搜尋框與新增區
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜尋特效、BCC、S_Shake、藍寶石", text: $effectSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .autocorrectionDisabled()
                if !effectSearchQuery.isEmpty {
                    Button {
                        effectSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            .onChange(of: effectSearchQuery) { _, query in
                catalogExpansion.searchChanged(query)
                pluginExpansion.searchChanged(query)
                if !query.isEmpty { showEffectPicker = true }
            }

            // 分類篩選膠囊
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    InspectorCategoryChip(selectedCategory: categorySelection, title: "全部", category: nil,
                                          inactive: pluginMode)
                    Button {
                        pluginMode = true
                        selectedCategory = nil
                        showEffectPicker = true
                    } label: {
                        Text("AE 插件對照")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Studio.accent.opacity(pluginMode ? 0.35 : 0.12),
                                        in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(pluginMode ? .isSelected : [])
                    ForEach(EffectCategory.allCases, id: \.self) { cat in
                        InspectorCategoryChip(selectedCategory: categorySelection, title: inspectorCategoryLabel(cat), category: cat)
                    }
                }
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    showEffectPicker.toggle()
                }
            } label: {
                HStack {
                    Label(showEffectPicker ? "收合特效目錄" : "新增特效...", systemImage: showEffectPicker ? "chevron.up" : "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(results.count) 項")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Studio.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            if showEffectPicker {
                VStack(alignment: .leading, spacing: 6) {
                    if results.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(Color.secondary)
                            Text(effectSearchQuery.isEmpty ? "此圖層沒有可用的特效" : "找不到符合「\(effectSearchQuery)」的特效")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                    } else {
                        InspectorEffectCatalog(results: results, grouped: selectedCategory == nil,
                                               expansion: $catalogExpansion, pluginMode: pluginMode,
                                               pluginExpansion: $pluginExpansion, query: effectSearchQuery) { desc in
                            store.addEffect(effectID: desc.id)
                            effectSearchQuery = ""
                            showEffectPicker = false
                        }
                    }
                }
                .padding(8)
                .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
            }
        }

        // 已套用特效堆疊
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("特效堆疊 (\(layer.effects.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let copy = store.copiedEffect {
                    InspectorEffectPasteButton(store: store, layer: layer, copy: copy)
                }
            }

            if layer.effects.isEmpty {
                Text("尚未套用特效，請使用上方搜尋或點擊「新增特效...」")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ForEach(layer.inspectorEffects) { effect in
                    InspectorEffectStackCard(store: store, layer: layer, effect: effect, stackExpansion: $stackExpansion)
                }
            }
        }
    } else {
        InspectorNoLayerSelectedCard()
    }
        }
        .onAppear {
            syncExpandedEffects()
        }
        .onChange(of: store.selectedLayerID) { _, _ in
            syncExpandedEffects()
        }
        .onChange(of: store.selectedEffectID) { _, newID in
            if let newID {
                stackExpansion.open(newID)
            }
        }
    }

    private func syncExpandedEffects() {
        stackExpansion.reset(effects: store.selectedLayer.map { Array($0.inspectorEffects) } ?? [], selected: store.selectedEffectID)
    }
}

@MainActor
private struct InspectorEffectPasteButton: View {
    let store: EditorStore
    let layer: Layer
    let copy: EffectParameterCopy

    var body: some View {
        let name = EffectRegistry.shared.descriptor(for: copy.effectID)?.displayName ?? copy.displayName ?? "特效"
        let matches = layer.inspectorEffects.filter { $0.effectID == copy.effectID }
        let canAdd = copy.canPaste(on: layer)
        Menu {
            Button {
                store.pasteEffectParameters(layerID: layer.id)
            } label: {
                Label("貼為新特效", systemImage: "plus")
            }.disabled(!canAdd)
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, effect in
                Button {
                    store.pasteEffectParameters(layerID: layer.id, replacing: effect.id)
                } label: {
                    let suffix = matches.count == 1 ? "" : "（由上數第\(index + 1)個）"
                    Label("覆寫\(name)參數\(suffix)", systemImage: "doc.on.clipboard")
                }.disabled(!copy.canPaste(on: layer, replacing: effect.id))
            }
        } label: {
            Label("貼上・\(name)", systemImage: "doc.on.clipboard")
                .font(.caption.weight(.medium)).lineLimit(1)
        }
        .disabled(!canAdd && !matches.contains { copy.canPaste(on: layer, replacing: $0.id) })
    }
}

@MainActor
private struct InspectorEffectStackCard: View {
    let store: EditorStore
    let layer: Layer
    let effect: EffectInstance
    @Binding var stackExpansion: EffectStackExpansion

    var body: some View {
    let descriptor = EffectRegistry.shared.descriptor(for: effect.effectID)
    // Selection opens the card once in onChange. A manual collapse always wins.
    let isExpanded = stackExpansion.isExpanded(effect.id)
    let animatedParamCount = effect.parameters.values.filter { !$0.keyframes.isEmpty }.count
    let stackIndex = layer.effects.firstIndex(where: { $0.id == effect.id }) ?? 0
    let canMoveUp = layer.canMovePanel(at: stackIndex, .up)
    let canMoveDown = layer.canMovePanel(at: stackIndex, .down)

    return VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) {
            Toggle("", isOn: Binding(
                get: { effect.isEnabled },
                set: { _ in store.toggleEffectEnabled(layerID: layer.id, effectID: effect.id) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(descriptor?.displayName ?? effect.displayName ?? effect.effectID)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(effect.isEnabled ? Color.white : Color.secondary)
                        .lineLimit(1)
                    if animatedParamCount > 0 {
                        Text("◆ \(animatedParamCount)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Studio.keyframe)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Studio.keyframe.opacity(0.16), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }
                }
                if descriptor == nil {
                    Text("未知特效（已保留原參數）")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.orange)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                toggleEffectExpanded(effect.id)
            }

            Spacer(minLength: 2)

            // 直接刪除特效按鈕（醒目紅色垃圾桶，支援 Undo 復原）
            Button {
                stackExpansion.close(effect.id)
                store.removeEffect(layerID: layer.id, effectID: effect.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.red)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                            .fill(Color.red.opacity(0.15))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                            .stroke(Color.red.opacity(0.35), lineWidth: 0.75)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刪除此特效")

            Menu {
                Button {
                    store.moveEffect(layerID: layer.id, effectID: effect.id, offset: Layer.PanelMove.up.renderOffset)
                } label: {
                    Label("上移順序", systemImage: "arrow.up")
                }
                .disabled(!canMoveUp)

                Button {
                    store.moveEffect(layerID: layer.id, effectID: effect.id, offset: Layer.PanelMove.down.renderOffset)
                } label: {
                    Label("下移順序", systemImage: "arrow.down")
                }
                .disabled(!canMoveDown)

                Divider()
                Button {
                    store.copyEffectParameters(layerID: layer.id, effectID: effect.id)
                } label: {
                    Label("拷貝特效參數", systemImage: "doc.on.doc")
                }
                if let copy = store.copiedEffect, copy.canPaste(on: layer, replacing: effect.id) {
                    Button {
                        store.pasteEffectParameters(layerID: layer.id, replacing: effect.id)
                        stackExpansion.open(effect.id)
                    } label: {
                        Label("貼上特效參數", systemImage: "doc.on.clipboard")
                    }
                }
                Divider()
                Button {
                    store.duplicateEffect(layerID: layer.id, effectID: effect.id)
                } label: {
                    Label("在此圖層建立副本", systemImage: "plus.square.on.square")
                }.disabled(effect.usesSourceFrames)

                Button {
                    store.resetEffect(layerID: layer.id, effectID: effect.id)
                } label: {
                    Label("重置全部參數", systemImage: "arrow.counterclockwise")
                }

                Divider()

                Button(role: .destructive) {
                    stackExpansion.close(effect.id)
                    store.removeEffect(layerID: layer.id, effectID: effect.id)
                } label: {
                    Label("刪除特效", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多特效操作")

            Button {
                toggleEffectExpanded(effect.id)
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "收合特效參數" : "展開特效參數")
        }

        if isExpanded, let desc = descriptor {
            Divider().overlay(Color.white.opacity(0.08))
            VStack(alignment: .leading, spacing: 10) {
                if effect.effectID == "time.optical_flow_retime", layer.type == .video {
                    VelocityBakeControls(store: store, layer: layer)
                } else {
                    if desc.category == .transition {
                        TransitionControls(store: store, layer: layer, effect: effect)
                    }
                    if effect.usesSourceFrames {
                        Text("使用原始素材，固定在特效順序最前方。").font(.caption).foregroundStyle(.secondary)
                    }
                    if desc.searchAliases.contains("Film Impact") {
                        Button {
                            mutateInspectorLayer(store: store, layer.id, label: "隨機特效參數") { target in
                                guard let i = target.effects.firstIndex(where: { $0.id == effect.id }) else { return }
                                target.effects[i].randomizeImpactControls(desc)
                            }
                        } label: {
                            Label("隨機變化 · Surprise Me", systemImage: "dice")
                        }.font(.caption).buttonStyle(.bordered)
                    }
                    ForEach(desc.parameters.filter {
                        desc.category != .transition || !["mode", "sourceLayer"].contains($0.key)
                    }, id: \.key) { param in
                        InspectorEffectParameterRow(store: store, layer: layer, effect: effect, descriptor: param)
                    }
                    InspectorMaskSection(store: store, layer: layer, effect: effect)
                }
            }
        }
    }
    .padding(10)
    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    .overlay(
        RoundedRectangle(cornerRadius: Studio.radiusPanel)
            .stroke(store.selectedEffectID == effect.id ? Studio.accent.opacity(0.6) : Color.clear, lineWidth: 1)
    )
    }

    private func toggleEffectExpanded(_ effectID: UUID) {
        if stackExpansion.toggle(effectID) {
            store.selectedEffectID = effectID
        } else if store.selectedEffectID == effectID {
            store.selectedEffectID = nil
        }
    }
}

@MainActor
private struct InspectorParameterKeyframeHeader: View {
    let store: EditorStore
    let layer: Layer
    let effect: EffectInstance
    let descriptor: ParameterDescriptor
    let property: AnimatableProperty<PropertyValue>?
    var curveComponent: EffectParameterComponent = .scalar
    var readoutText: String? = nil
    var isModified: Bool = false
    var onTapReadout: (() -> Void)? = nil

    var body: some View {
    let localTime = max(.zero, store.playheadTime - layer.startTime)
    let keyframes = property?.keyframes ?? []
    let hasKeyframes = !keyframes.isEmpty
    let isOnKeyframe = keyframes.contains { abs($0.time.seconds - localTime.seconds) < 0.005 }
    let hasPrev = keyframes.contains { $0.time.seconds < localTime.seconds - 0.005 }
    let hasNext = keyframes.contains { $0.time.seconds > localTime.seconds + 0.005 }
    let showCurveButton = descriptor.type != .bool && descriptor.type != .enumChoice && descriptor.type != .resource

    VStack(alignment: .leading, spacing: 6) {
        // 第 1 列：參數名稱（左）+ 可點擊數值與重置按鈕（右）
        HStack(spacing: 6) {
            Text(descriptor.displayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(hasKeyframes ? Color.white.opacity(0.95) : Color.white.opacity(0.78))
                .lineLimit(1)

            if hasKeyframes {
                InspectorKeyframeCountBadge(count: keyframes.count)
            }

            Spacer(minLength: 4)

            if let readoutText {
                if let onTapReadout {
                    Button(action: onTapReadout) {
                        Text(readoutText)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .frame(minHeight: 28)
                            .background(
                                RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("輸入 \(descriptor.displayName) 數值")
                } else {
                    Text(readoutText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.85))
                }
            }

            InspectorIconButton(
                systemName: "arrow.counterclockwise",
                iconSize: 13,
                foreground: Studio.accent,
                background: Studio.accent.opacity(0.16),
                stroke: Studio.accent.opacity(0.42),
                minWidth: 30,
                minHeight: 28,
                disabled: !isModified,
                accessibilityLabel: "重置 \(descriptor.displayName)"
            ) {
                store.resetEffectParameter(
                    layerID: layer.id,
                    effectID: effect.id,
                    key: descriptor.key,
                    defaultValue: descriptor.defaultValue
                )
            }
        }

        // 第 2 列：大尺寸觸控友善關鍵幀與曲線控制列（每顆 ≥ 32×30pt）
        if descriptor.isAnimatable {
            InspectorKeyframeControlBar(
                hasKeyframes: hasKeyframes,
                isOnKeyframe: isOnKeyframe,
                hasPrev: hasPrev,
                hasNext: hasNext,
                keyframeCount: keyframes.count,
                showCountBadge: false,
                showCurveButton: showCurveButton,
                stopwatchAccessibilityLabel: "\(descriptor.displayName) 關鍵幀碼錶",
                curveAccessibilityLabel: "編輯 \(descriptor.displayName) 曲線",
                onToggleAnimation: {
                    store.toggleEffectParameterAnimation(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        defaultValue: descriptor.defaultValue
                    )
                },
                onStepPrev: {
                    store.stepToEffectParameterKeyframe(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        next: false
                    )
                },
                onToggleKeyframe: {
                    store.toggleEffectParameterKeyframe(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        defaultValue: descriptor.defaultValue
                    )
                },
                onStepNext: {
                    store.stepToEffectParameterKeyframe(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        next: true
                    )
                },
                onOpenCurve: {
                    store.openGraphEditor(
                        for: .effectParameter(
                            effectInstanceID: effect.id,
                            parameterKey: descriptor.key,
                            component: curveComponent
                        )
                    )
                }
            )
        }
    }
    }
}

@MainActor
private struct InspectorEffectParameterRow: View {
    let store: EditorStore
    let layer: Layer
    let effect: EffectInstance
    let descriptor: ParameterDescriptor

    @State private var isEditingNumericText: Bool = false
    @State private var editingNumericParamText: String = ""
    @FocusState private var isNumericParamFieldFocused: Bool

    var body: some View {
        Group {
    let localTime = max(.zero, store.playheadTime - layer.startTime)
    let property = effect.parameters[descriptor.key]
    let currentValue = property?.evaluate(at: localTime) ?? descriptor.defaultValue

    switch descriptor.type {
    case .float, .angle:
        let minV = descriptor.minValue ?? -100.0
        let maxV = descriptor.maxValue ?? 100.0
        let val = currentValue.doubleValue ?? descriptor.defaultValue.doubleValue ?? 0.0
        let defVal = descriptor.defaultValue.doubleValue ?? 0.0
        let unit = descriptor.unitLabel ?? ""
        let isEditingText = isEditingNumericText
        let readout = String(format: maxV - minV <= 10 ? "%.3f" : "%.2f", val) + unit

        VStack(alignment: .leading, spacing: 3) {
            InspectorParameterKeyframeHeader(store: store, 
                layer: layer,
                effect: effect,
                descriptor: descriptor,
                property: property,
                curveComponent: .scalar,
                readoutText: readout,
                isModified: abs(val - defVal) > 1e-3,
                onTapReadout: {
                    if isEditingText {
                        isEditingNumericText = false
                        isNumericParamFieldFocused = false
                    } else {
                        editingNumericParamText = String(format: "%.3f", val)
                        isEditingNumericText = true
                        isNumericParamFieldFocused = true
                    }
                }
            )

            if isEditingText {
                HStack(spacing: 6) {
                    #if canImport(UIKit)
                    TextField("數值", text: $editingNumericParamText)
                        .font(.system(size: 11, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numbersAndPunctuation)
                        .focused($isNumericParamFieldFocused)
                        .onSubmit {
                            commitInlineEffectParamValue(layerID: layer.id, effectID: effect.id, key: descriptor.key)
                        }
                    #else
                    TextField("數值", text: $editingNumericParamText)
                        .font(.system(size: 11, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .focused($isNumericParamFieldFocused)
                        .onSubmit {
                            commitInlineEffectParamValue(layerID: layer.id, effectID: effect.id, key: descriptor.key)
                        }
                    #endif
                    Button("套用") {
                        commitInlineEffectParamValue(layerID: layer.id, effectID: effect.id, key: descriptor.key)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(Studio.accent)
                }
            }

            StudioMicroSlider(
                value: Binding(
                    get: { val.clamped(to: minV...maxV) },
                    set: { newV in
                        store.updateEffectParameter(
                            layerID: layer.id,
                            effectID: effect.id,
                            key: descriptor.key,
                            value: .double(newV)
                        )
                    }
                ),
                in: minV...maxV,
                onEditingChanged: { editing in
                    if editing {
                        store.beginEffectParameterEdit(label: "調整\(descriptor.displayName)")
                    } else {
                        store.endEffectParameterEdit()
                    }
                }
            )
            .controlSize(.mini)
        }

    case .bool:
        let boolVal = currentValue.boolValue ?? descriptor.defaultValue.boolValue ?? false
        let defBool = descriptor.defaultValue.boolValue ?? false
        let hasKeyframes = !(property?.keyframes.isEmpty ?? true)
        let isOnKeyframe = property?.keyframes.contains { abs($0.time.seconds - localTime.seconds) < 0.005 } == true
        HStack(spacing: 8) {
            if descriptor.isAnimatable {
                InspectorIconButton(
                    systemName: isOnKeyframe ? "diamond.fill" : "diamond",
                    iconSize: 14,
                    iconWeight: .bold,
                    foreground: isOnKeyframe ? Studio.keyframe : (hasKeyframes ? Studio.accent : Color.white.opacity(0.75)),
                    background: isOnKeyframe
                        ? Studio.keyframe.opacity(0.22)
                        : (hasKeyframes ? Studio.accent.opacity(0.18) : Color.white.opacity(0.08)),
                    stroke: isOnKeyframe
                        ? Studio.keyframe.opacity(0.65)
                        : (hasKeyframes ? Studio.accent.opacity(0.50) : Color.white.opacity(0.14)),
                    accessibilityLabel: "\(descriptor.displayName) 定格關鍵幀"
                ) {
                    store.toggleEffectParameterKeyframe(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        defaultValue: descriptor.defaultValue
                    )
                }
            }
            Toggle(descriptor.displayName, isOn: Binding(
                get: { boolVal },
                set: { newV in
                    store.updateEffectParameter(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        value: .bool(newV)
                    )
                }
            ))
            .font(.caption)

            if boolVal != defBool {
                InspectorIconButton(
                    systemName: "arrow.counterclockwise",
                    iconSize: 13,
                    foreground: Studio.accent,
                    background: Studio.accent.opacity(0.16),
                    stroke: Studio.accent.opacity(0.42),
                    minWidth: 30,
                    minHeight: 28,
                    accessibilityLabel: "重置 \(descriptor.displayName)"
                ) {
                    store.resetEffectParameter(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        defaultValue: descriptor.defaultValue
                    )
                }
            }
        }

    case .enumChoice:
        let options = descriptor.enumOptions ?? []
        let currentOption = currentValue.enumValue ?? descriptor.defaultValue.enumValue ?? options.first ?? ""
        let defOption = descriptor.defaultValue.enumValue ?? options.first ?? ""
        let hasKeyframes = !(property?.keyframes.isEmpty ?? true)
        let isOnKeyframe = property?.keyframes.contains { abs($0.time.seconds - localTime.seconds) < 0.005 } == true
        HStack(spacing: 8) {
            if descriptor.isAnimatable {
                InspectorIconButton(
                    systemName: isOnKeyframe ? "diamond.fill" : "diamond",
                    iconSize: 14,
                    iconWeight: .bold,
                    foreground: isOnKeyframe ? Studio.keyframe : (hasKeyframes ? Studio.accent : Color.white.opacity(0.75)),
                    background: isOnKeyframe
                        ? Studio.keyframe.opacity(0.22)
                        : (hasKeyframes ? Studio.accent.opacity(0.18) : Color.white.opacity(0.08)),
                    stroke: isOnKeyframe
                        ? Studio.keyframe.opacity(0.65)
                        : (hasKeyframes ? Studio.accent.opacity(0.50) : Color.white.opacity(0.14)),
                    accessibilityLabel: "\(descriptor.displayName) 定格關鍵幀"
                ) {
                    store.toggleEffectParameterKeyframe(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        defaultValue: descriptor.defaultValue
                    )
                }
            }
            Text(descriptor.displayName)
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
            Spacer()
            Picker(descriptor.displayName, selection: Binding(
                get: { currentOption },
                set: { newV in
                    store.updateEffectParameter(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        value: .enumIndex(newV)
                    )
                }
            )) {
                ForEach(options, id: \.self) { opt in
                    Text(optionLabel(opt)).tag(opt)
                }
            }
            .pickerStyle(.menu)
            if currentOption != defOption {
                InspectorIconButton(
                    systemName: "arrow.counterclockwise",
                    iconSize: 13,
                    foreground: Studio.accent,
                    background: Studio.accent.opacity(0.16),
                    stroke: Studio.accent.opacity(0.42),
                    minWidth: 30,
                    minHeight: 28,
                    accessibilityLabel: "重置 \(descriptor.displayName)"
                ) {
                    store.resetEffectParameter(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        defaultValue: descriptor.defaultValue
                    )
                }
            }
        }

    case .vec2:
        let vec = currentValue.vec2Value ?? descriptor.defaultValue.vec2Value ?? .zero
        let defVec = descriptor.defaultValue.vec2Value ?? .zero
        let range = inspectorVec2SliderRange(effectID: effect.effectID, key: descriptor.key)
        let isModified = abs(vec.x - defVec.x) > 1e-3 || abs(vec.y - defVec.y) > 1e-3
        let hasVec2Curve = (property?.keyframes.count ?? 0) >= 2
        VStack(alignment: .leading, spacing: 6) {
            InspectorParameterKeyframeHeader(store: store, 
                layer: layer,
                effect: effect,
                descriptor: descriptor,
                property: property,
                curveComponent: .x,
                isModified: isModified
            )
            HStack(spacing: 6) {
                Text("X")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Studio.accent.opacity(0.9))
                    .frame(width: 14)
                StudioMicroSlider(
                    value: Binding(
                        get: { vec.x.clamped(to: range) },
                        set: { nextX in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec2(Vec2(x: nextX, y: vec.y))
                            )
                        }
                    ),
                    in: range,
                    onEditingChanged: { editing in
                        if editing {
                            store.beginEffectParameterEdit(label: "調整\(descriptor.displayName) X")
                        } else {
                            store.endEffectParameterEdit()
                        }
                    }
                )
                .controlSize(.mini)
                Text(String(format: range.upperBound - range.lowerBound <= 10 ? "%.3f" : "%.2f", vec.x))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .font(.system(size: 10, design: .monospaced))
                    .frame(width: 44, alignment: .trailing)
                InspectorCurvePillButton(
                    isActive: hasVec2Curve,
                    tint: Studio.accent,
                    showLabel: false,
                    accessibilityLabel: "編輯 \(descriptor.displayName) X 曲線"
                ) {
                    store.openGraphEditor(
                        for: .effectParameter(effectInstanceID: effect.id, parameterKey: descriptor.key, component: .x)
                    )
                }
            }
            HStack(spacing: 6) {
                Text("Y")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.orange.opacity(0.9))
                    .frame(width: 14)
                StudioMicroSlider(
                    value: Binding(
                        get: { vec.y.clamped(to: range) },
                        set: { nextY in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec2(Vec2(x: vec.x, y: nextY))
                            )
                        }
                    ),
                    in: range,
                    onEditingChanged: { editing in
                        if editing {
                            store.beginEffectParameterEdit(label: "調整\(descriptor.displayName) Y")
                        } else {
                            store.endEffectParameterEdit()
                        }
                    }
                )
                .controlSize(.mini)
                Text(String(format: range.upperBound - range.lowerBound <= 10 ? "%.3f" : "%.2f", vec.y))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .font(.system(size: 10, design: .monospaced))
                    .frame(width: 44, alignment: .trailing)
                InspectorCurvePillButton(
                    isActive: hasVec2Curve,
                    tint: .orange,
                    showLabel: false,
                    accessibilityLabel: "編輯 \(descriptor.displayName) Y 曲線"
                ) {
                    store.openGraphEditor(
                        for: .effectParameter(effectInstanceID: effect.id, parameterKey: descriptor.key, component: .y)
                    )
                }
            }
        }

    case .vec3:
        let vec3: Vec3 = {
            if case .vec3(let v) = currentValue { return v }
            if case .vec3(let v) = descriptor.defaultValue { return v }
            return .zero
        }()
        let defVec3: Vec3 = {
            if case .vec3(let v) = descriptor.defaultValue { return v }
            return .zero
        }()
        let isModified = abs(vec3.x - defVec3.x) > 1e-3 || abs(vec3.y - defVec3.y) > 1e-3 || abs(vec3.z - defVec3.z) > 1e-3
        VStack(alignment: .leading, spacing: 6) {
            InspectorParameterKeyframeHeader(store: store, 
                layer: layer,
                effect: effect,
                descriptor: descriptor,
                property: property,
                curveComponent: .x,
                isModified: isModified
            )
            InspectorVec3ChannelSlider(store: store, 
                axis: "R",
                tint: .red,
                value: vec3.x,
                layerID: layer.id,
                effectID: effect.id,
                key: descriptor.key,
                displayName: descriptor.displayName,
                component: .x,
                hasCurve: (property?.keyframes.count ?? 0) >= 2
            ) { nextX in
                Vec3(x: nextX, y: vec3.y, z: vec3.z)
            }
            InspectorVec3ChannelSlider(store: store, 
                axis: "G",
                tint: .green,
                value: vec3.y,
                layerID: layer.id,
                effectID: effect.id,
                key: descriptor.key,
                displayName: descriptor.displayName,
                component: .y,
                hasCurve: (property?.keyframes.count ?? 0) >= 2
            ) { nextY in
                Vec3(x: vec3.x, y: nextY, z: vec3.z)
            }
            InspectorVec3ChannelSlider(store: store, 
                axis: "B",
                tint: .blue,
                value: vec3.z,
                layerID: layer.id,
                effectID: effect.id,
                key: descriptor.key,
                displayName: descriptor.displayName,
                component: .z,
                hasCurve: (property?.keyframes.count ?? 0) >= 2
            ) { nextZ in
                Vec3(x: vec3.x, y: vec3.y, z: nextZ)
            }
        }

    case .color:
        let rgba = currentValue.colorValue ?? descriptor.defaultValue.colorValue ?? .white
        let defRGBA = descriptor.defaultValue.colorValue ?? .white
        let isModified = abs(rgba.r - defRGBA.r) > 1e-3 || abs(rgba.g - defRGBA.g) > 1e-3 || abs(rgba.b - defRGBA.b) > 1e-3 || abs(rgba.a - defRGBA.a) > 1e-3
        VStack(alignment: .leading, spacing: 4) {
            InspectorParameterKeyframeHeader(store: store, 
                layer: layer,
                effect: effect,
                descriptor: descriptor,
                property: property,
                curveComponent: .scalar,
                isModified: isModified
            )
            HStack {
                ColorPicker(descriptor.displayName, selection: Binding(
                    get: { Color(red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a) },
                    set: { newColor in
                        if let comps = newColor.cgColor?.components, comps.count >= 3 {
                            let a = comps.count >= 4 ? Double(comps[3]) : 1.0
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .color(RGBA(r: Double(comps[0]), g: Double(comps[1]), b: Double(comps[2]), a: a))
                            )
                        }
                    }
                ))
                .labelsHidden()
                if effect.effectID == "key.color_mask" {
                    let target = ColorPickerTarget(layerID: layer.id, effectID: effect.id, key: descriptor.key)
                    StudioToolButton(title: "畫布取色", icon: "eyedropper", active: store.pickerTarget == target) {
                        store.pause()
                        store.editingMask = nil
                        store.pickerTarget = store.pickerTarget == target ? nil : target
                    }.disabled(layer.isLocked)
                }
            }
        }

    case .resource:
        let ref: String = {
            if case .resourceRef(let s) = currentValue { return s }
            return ""
        }()
        HStack {
            Text(descriptor.displayName)
                .font(.caption)
                .foregroundStyle(Color.secondary)
            Spacer()
            Text(ref.isEmpty ? "未選擇檔案" : ref)
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
        }
        .onChange(of: store.selectedLayerID) { _, _ in
            isEditingNumericText = false
            isNumericParamFieldFocused = false
        }
    }

    private func optionLabel(_ value: String) -> String {
        if effect.effectID == "key.color_mask" { return colorMaskLabel(value) }
        if effect.effectID.hasPrefix("transition."), descriptor.key == "edgeMode" {
            return ["clamp": "延伸", "reflect": "鏡像", "transparent": "透明", "tile": "重複"][value] ?? value
        }
        return value
    }

    private func colorMaskLabel(_ value: String) -> String {
        ["hsv": "HSV", "rgb": "RGB", "chroma": "色度", "alphaMask": "透明遮罩",
         "colorIsolation": "局部留色", "mattePreview": "黑白遮罩檢視", "replaceTint": "目標色替換"][value] ?? value
    }

    private func commitInlineEffectParamValue(layerID: UUID, effectID: UUID, key: String) {
        let trimmed = editingNumericParamText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Double(trimmed), parsed.isFinite {
            store.updateEffectParameter(
                layerID: layerID,
                effectID: effectID,
                key: key,
                value: .double(parsed)
            )
        }
        isEditingNumericText = false
        isNumericParamFieldFocused = false
    }
}

@MainActor
private struct InspectorVec3ChannelSlider: View {
    let store: EditorStore
    let axis: String
    let tint: Color
    let value: Double
    let layerID: UUID
    let effectID: UUID
    let key: String
    let displayName: String
    let component: EffectParameterComponent
    let hasCurve: Bool
    let updatedVec: (Double) -> Vec3

    var body: some View {
    HStack(spacing: 6) {
        Text(axis)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 14)
        StudioMicroSlider(
            value: Binding(
                get: { value.clamped(to: -1.0...1.0) },
                set: { nextV in
                    store.updateEffectParameter(
                        layerID: layerID,
                        effectID: effectID,
                        key: key,
                        value: .vec3(updatedVec(nextV))
                    )
                }
            ),
            in: -1.0...1.0,
            onEditingChanged: { editing in
                if editing {
                    store.beginEffectParameterEdit(label: "調整\(displayName) \(axis)")
                } else {
                    store.endEffectParameterEdit()
                }
            }
        )
        .tint(tint)
        .controlSize(.mini)
        Text(String(format: "%.3f", value))
            .font(.system(size: 10, design: .monospaced))
            .frame(width: 40, alignment: .trailing)
        InspectorCurvePillButton(
            isActive: hasCurve,
            tint: tint,
            showLabel: false,
            accessibilityLabel: "編輯 \(displayName) \(axis) 曲線"
        ) {
            store.openGraphEditor(
                for: .effectParameter(effectInstanceID: effectID, parameterKey: key, component: component)
            )
        }
    }
    }
}

// MARK: - 3. 變速

@MainActor
private struct InspectorAudioReverse: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
        Toggle("片段倒放", isOn: Binding(get: { layer.isReversed }, set: { _ in
            store.toggleReverseLayer(layerID: layer.id)
        })).tint(.purple)
    }
}

@MainActor
private struct InspectorSpeedTabView: View {
    let store: EditorStore

    var body: some View {
        if let layer = store.selectedLayer, layer.supportsSpeed {
            InspectorLinearCard(store: store, layer: layer)
                .disabled(layer.usesCurve)
                .opacity(layer.usesCurve ? 0.42 : 1)
            InspectorCurveSwitch(store: store, layer: layer)
            if layer.usesCurve {
                VelocityEditorView(store: store, compact: true)
            } else if layer.type == .video {
                VelocityBakeControls(store: store, layer: layer)
            }
        } else {
            Label("請選取影片、音訊或複合片段。只有這三種圖層支援變速。", systemImage: "speedometer")
                .font(.callout).foregroundStyle(.secondary).padding()
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
        }
    }
}

@MainActor
private struct InspectorCurveSwitch: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("曲線變速（進階）", isOn: Binding(get: { layer.usesCurve }, set: { enabled in
                store.editSpeed(layer.id) { $0.setCurveEnabled(enabled) }
            })).tint(Studio.accent)
            if layer.usesCurve {
                Text("已開啟曲線變速，線性變速已停用以防止衝突")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    store.activeSheet = .velocityEditor
                } label: {
                    Label("展開大畫布曲線變速", systemImage: "arrow.up.left.and.arrow.down.right")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
            }
        }
    }
}

@MainActor
private struct InspectorLinearCard: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("線性變速").font(.headline)
                Spacer()
                SpeedNumberField(value: layer.linearSpeed, unit: "×") { store.setLinearSpeed($0, for: layer) }
            }
            InspectorSpeedScale(store: store, layer: layer)
            HStack {
                Text(String(format: "%.2fs → %.2fs", layer.sourceWindow.span, layer.outputSpan))
                    .monospacedDigit()
                Spacer()
                Button("重置 1x") { store.setLinearSpeed(1, for: layer) }
            }.font(.caption)
        }
        .padding(12)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
        .onDisappear { store.endSpeedEdit() }
    }
}

@MainActor
private struct InspectorSpeedScale: View {
    let store: EditorStore
    let layer: Layer
    @State private var snapped: Double?

    var body: some View {
        VStack(spacing: 2) {
            StudioMicroSlider(value: Binding(get: { SpeedScale.position(layer.linearSpeed) }, set: { position in
                store.beginSpeedEdit(layer)
                let speed = SpeedScale.speed(position)
                let stop = SpeedScale.stops.contains(speed) ? speed : nil
                if stop != nil && stop != snapped { speedHaptic() }
                snapped = stop
                store.setLinearSpeed(speed, for: layer)
            }), in: 0...1, onEditingChanged: { editing in
                if editing { store.beginSpeedEdit(layer) }
                else { store.endSpeedEdit(); snapped = nil }
            }).tint(Studio.accent)
            GeometryReader { geo in
                ForEach(SpeedScale.stops, id: \.self) { stop in
                    Button { store.setLinearSpeed(stop, for: layer) } label: {
                        VStack(spacing: 4) {
                            Circle().frame(width: 4, height: 4)
                            Text(String(format: "%gx", stop)).font(.caption2.bold())
                                .padding(5).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                        }
                    }.buttonStyle(.plain)
                    .position(x: 16 + (geo.size.width - 32) * CGFloat(SpeedScale.position(stop)), y: 18)
                }
            }.frame(height: 38)
        }
    }
}

// MARK: - 4. 超分分頁（AMD FSR 1.0 vs MetalFX）

@MainActor
private struct InspectorUpscalerTabView: View {
    @Bindable var store: EditorStore

    var body: some View {
    VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 8) {
            Text("超解析度引擎")
                .font(.subheadline.weight(.semibold))

            Picker("超解析度引擎", selection: $store.upscalerConfig.engine) {
                Text("關閉").tag(UpscalerEngineType.none)
                Text("AMD FSR 1.0").tag(UpscalerEngineType.amdFSR1)
                Text("MetalFX Spatial").tag(UpscalerEngineType.metalFXSpatial)
                Text("MetalFX Temporal").tag(UpscalerEngineType.metalFXTemporal)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))

            if store.upscalerConfig.engine == .metalFXTemporal {
                Text("提示：Temporal 為進階選項，動態扭曲/震動強烈時建議切換至 Spatial 或 FSR 1.0。")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }

        // 銳化與目標倍率
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("目標倍率")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("目標倍率", selection: $store.upscalerConfig.targetScale) {
                    Text("1.0x").tag(1.0)
                    Text("1.5x").tag(1.5)
                    Text("2.0x").tag(2.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            InspectorNumericSliderRow(
                label: "RCAS 銳化強度",
                value: $store.upscalerConfig.rcasSharpness,
                range: 0.0...1.0,
                unit: ""
            )

            if store.upscalerConfig.engine == .metalFXSpatial || store.upscalerConfig.engine == .metalFXTemporal {
                HStack {
                    Text("MetalFX 色彩模式")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("色彩模式", selection: $store.upscalerConfig.metalFXColorMode) {
                        Text("Perceptual").tag("perceptual")
                        Text("Linear").tag("linear")
                    }
                    .pickerStyle(.menu)
                }
            }

            if store.upscalerConfig.engine == .metalFXTemporal {
                InspectorNumericSliderRow(
                    label: "切鏡重置閾值",
                    value: $store.upscalerConfig.sceneResetThreshold,
                    range: 0.0...1.0,
                    unit: ""
                )
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }

        // 即時分割對比開關
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $store.upscalerConfig.splitCompareEnabled) {
                Label("即時分割對比 (Before / After)", systemImage: "rectangle.split.2x1")
                    .font(.subheadline)
            }
            .tint(Studio.accent)

            if store.upscalerConfig.splitCompareEnabled {
                InspectorNumericSliderRow(
                    label: "分隔線位置",
                    value: $store.upscalerConfig.splitComparePosition,
                    range: 0.0...1.0,
                    unit: ""
                )
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }

        // 預覽解析度
        HStack {
            Text("預覽解析度")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Picker("預覽解析度", selection: $store.previewScale) {
                Text("Full").tag(1.0)
                Text("1/2").tag(0.5)
                Text("1/4").tag(0.25)
            }
            .pickerStyle(.segmented)
            .frame(width: 170)
        }
        .padding(12)
        .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
    }
    }
}

// MARK: - 底部匯出與分享 ZIP 預設列

@MainActor
private struct InspectorExportFooterView: View {
    let store: EditorStore
    @State private var shareFeedbackMessage: String?

    var body: some View {
    VStack(spacing: 8) {
        if store.isExporting {
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: store.exportProgress)
                    .tint(.accentColor)
                Text(String(format: "正在匯出影片… %.0f%%", store.exportProgress * 100))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }

        if let msg = shareFeedbackMessage {
            Text(msg)
                .font(.caption2)
                .foregroundStyle(.mint)
                .lineLimit(1)
        }

        HStack(spacing: 8) {
            Button {
                store.activeSheet = .export
            } label: {
                Label("匯出影片", systemImage: "square.and.arrow.up.fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                do {
                    let data = try store.exportSelectedLayerPresetZip()
                    shareFeedbackMessage = "已打包預設 (\(data.count) bytes)"
                    store.activeSheet = .sharePresetZip
                } catch {
                    shareFeedbackMessage = "打包失敗：\(error.localizedDescription)"
                }
            } label: {
                Label("分享 ZIP", systemImage: "doc.zipper")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.selectedLayer == nil)
        }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(Color.black.opacity(0.24))
    }
}

// MARK: - 共用非泛型葉節點元件

@MainActor
private struct InspectorNoLayerSelectedCard: View {
    var body: some View {
    VStack(spacing: 8) {
        Image(systemName: "square.dashed")
            .font(.title)
            .foregroundStyle(.secondary)
        Text("請先在時間軸選取一個圖層")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, minHeight: 140)
    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
    }
}

@MainActor
private struct InspectorIconButton: View {
    let systemName: String
    var iconSize: CGFloat = 14
    var iconWeight: Font.Weight = .semibold
    let foreground: Color
    var background: Color = Color.white.opacity(0.08)
    var stroke: Color = Color.white.opacity(0.14)
    var minWidth: CGFloat = 32
    var minHeight: CGFloat = 30
    var disabled: Bool = false
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
    Button(action: action) {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: iconWeight))
            .foregroundStyle(disabled ? Color.white.opacity(0.24) : foreground)
            .frame(minWidth: minWidth, minHeight: minHeight)
            .background(
                RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                    .fill(disabled ? Color.white.opacity(0.04) : background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                    .stroke(disabled ? Color.white.opacity(0.06) : stroke, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .accessibilityLabel(accessibilityLabel)
    }
}

@MainActor
private struct InspectorCurvePillButton: View {
    let isActive: Bool
    var tint: Color = Studio.accent
    var showLabel: Bool = true
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
    Button(action: action) {
        HStack(spacing: 4) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.system(size: showLabel ? 13 : 14, weight: .semibold))
            if showLabel {
                Text("曲線")
                    .font(.system(size: 11, weight: .bold))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(isActive ? tint : tint.opacity(0.92))
        .padding(.horizontal, showLabel ? 8 : 0)
        .frame(minWidth: showLabel ? 54 : 36, minHeight: 30)
        .background(
            RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                .fill(tint.opacity(isActive ? 0.24 : 0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                .stroke(tint.opacity(isActive ? 0.80 : 0.45), lineWidth: 0.9)
        )
        .contentShape(Rectangle())
        .fixedSize()
    }
    .buttonStyle(.plain)
    .accessibilityLabel(accessibilityLabel)
    }
}

@MainActor
private struct InspectorKeyframeCountBadge: View {
    let count: Int

    var body: some View {
    Text("◆ \(count)")
        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
        .foregroundStyle(Studio.keyframe)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Studio.keyframe.opacity(0.16), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
        .fixedSize()
    }
}

@MainActor
private struct InspectorKeyframeNavGroup: View {
    let hasKeyframes: Bool
    let isOnKeyframe: Bool
    let hasPrev: Bool
    let hasNext: Bool
    let stopwatchAccessibilityLabel: String
    let onToggleAnimation: () -> Void
    let onStepPrev: () -> Void
    let onToggleKeyframe: () -> Void
    let onStepNext: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            InspectorIconButton(
                systemName: "timer",
                iconSize: 14.5,
                foreground: hasKeyframes ? Studio.accent : Color.white.opacity(0.75),
                background: hasKeyframes ? Studio.accent.opacity(0.22) : Color.white.opacity(0.08),
                stroke: hasKeyframes ? Studio.accent.opacity(0.60) : Color.white.opacity(0.14),
                accessibilityLabel: stopwatchAccessibilityLabel,
                action: onToggleAnimation
            )

            InspectorIconButton(
                systemName: "chevron.left",
                iconSize: 14,
                iconWeight: .bold,
                foreground: Color.white.opacity(0.92),
                background: Color.white.opacity(0.08),
                stroke: Color.white.opacity(0.14),
                disabled: !hasPrev,
                accessibilityLabel: "上一個關鍵幀",
                action: onStepPrev
            )

            InspectorIconButton(
                systemName: isOnKeyframe ? "diamond.fill" : "diamond",
                iconSize: 14.5,
                iconWeight: .bold,
                foreground: isOnKeyframe ? Studio.keyframe : (hasKeyframes ? Studio.accent : Color.white.opacity(0.85)),
                background: isOnKeyframe
                    ? Studio.keyframe.opacity(0.22)
                    : (hasKeyframes ? Studio.accent.opacity(0.18) : Color.white.opacity(0.08)),
                stroke: isOnKeyframe
                    ? Studio.keyframe.opacity(0.65)
                    : (hasKeyframes ? Studio.accent.opacity(0.50) : Color.white.opacity(0.14)),
                accessibilityLabel: isOnKeyframe ? "移除此處關鍵幀" : "在此處新增關鍵幀",
                action: onToggleKeyframe
            )

            InspectorIconButton(
                systemName: "chevron.right",
                iconSize: 14,
                iconWeight: .bold,
                foreground: Color.white.opacity(0.92),
                background: Color.white.opacity(0.08),
                stroke: Color.white.opacity(0.14),
                disabled: !hasNext,
                accessibilityLabel: "下一個關鍵幀",
                action: onStepNext
            )
        }
        .fixedSize()
    }
}

@MainActor
private struct InspectorKeyframeControlBar: View {
    let hasKeyframes: Bool
    let isOnKeyframe: Bool
    let hasPrev: Bool
    let hasNext: Bool
    let keyframeCount: Int
    let showCountBadge: Bool
    let showCurveButton: Bool
    let stopwatchAccessibilityLabel: String
    let curveAccessibilityLabel: String
    let onToggleAnimation: () -> Void
    let onStepPrev: () -> Void
    let onToggleKeyframe: () -> Void
    let onStepNext: () -> Void
    let onOpenCurve: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // 寬面板：單列顯示 [碼錶][<][◆][>] (+ 數量) + Spacer + [曲線]
            HStack(spacing: 5) {
                navGroup
                if showCountBadge && keyframeCount > 0 {
                    InspectorKeyframeCountBadge(count: keyframeCount)
                }
                Spacer(minLength: 4)
                if showCurveButton {
                    curveButton
                }
            }

            // 中窄面板：省略內聯數量徽章維持單列不擠壓
            HStack(spacing: 4) {
                navGroup
                Spacer(minLength: 4)
                if showCurveButton {
                    curveButton
                }
            }

            // 極窄面板（如 240pt 側欄內子卡）：自動折兩行，維持所有按鈕 ≥ 32×30pt 且字體不截斷
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    navGroup
                    if showCountBadge && keyframeCount > 0 {
                        InspectorKeyframeCountBadge(count: keyframeCount)
                    }
                    Spacer(minLength: 0)
                }
                if showCurveButton {
                    HStack {
                        Spacer(minLength: 0)
                        curveButton
                    }
                }
            }
        }
    }

    private var navGroup: InspectorKeyframeNavGroup {
        InspectorKeyframeNavGroup(
            hasKeyframes: hasKeyframes,
            isOnKeyframe: isOnKeyframe,
            hasPrev: hasPrev,
            hasNext: hasNext,
            stopwatchAccessibilityLabel: stopwatchAccessibilityLabel,
            onToggleAnimation: onToggleAnimation,
            onStepPrev: onStepPrev,
            onToggleKeyframe: onToggleKeyframe,
            onStepNext: onStepNext
        )
    }

    private var curveButton: InspectorCurvePillButton {
        InspectorCurvePillButton(
            isActive: keyframeCount >= 2,
            tint: Studio.accent,
            showLabel: true,
            accessibilityLabel: curveAccessibilityLabel,
            action: onOpenCurve
        )
    }
}

@MainActor
private struct InspectorNumericSliderRow: View {
    let label: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let unit: String
    var defaultValue: Double? = nil
    var onReset: (() -> Void)? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil

    var body: some View {
        HStack(spacing: Studio.gap) {
            Text(label).font(Studio.label).foregroundStyle(Studio.secondary)
                .frame(width: 68, alignment: .leading).minimumScaleFactor(0.8)
            StudioMicroSlider(value: value, in: range) { onEditingChanged?($0) }
                .accessibilityLabel(label)
            StudioScrubField(value: value, range: range, unit: unit, reset: reset) { onEditingChanged?($0) }
        }
    }

    private var reset: (() -> Void)? {
        if let onReset { return onReset }
        guard let defaultValue else { return nil }
        return { value.wrappedValue = defaultValue }
    }
}

@MainActor
private struct InspectorEffectCatalog: View {
    let results: [EffectDescriptor]
    let grouped: Bool
    @Binding var expansion: EffectCatalogExpansion
    let pluginMode: Bool
    @Binding var pluginExpansion: EffectGroupExpansion<EffectFamily>
    let query: String
    let add: (EffectDescriptor) -> Void

    private var pluginGroups: [EffectFamily: [EffectDescriptor]] {
        var groups: [EffectFamily: [EffectDescriptor]] = [:]
        for item in results {
            for ref in EffectRegistry.shared.references(for: item.id, query: query) {
                groups[ref.family, default: []].append(item)
            }
        }
        return groups
    }

    var body: some View {
        LazyVStack(spacing: 6) {
            if pluginMode {
                Text("依常用插件名稱查找相近的 MotionFX 原生效果。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let groups = pluginGroups
                ForEach(EffectFamily.allCases, id: \.self) { family in
                    if let items = groups[family] {
                        section(family.rawValue, items, family: family, open: pluginExpansion.isExpanded(family)) {
                            pluginExpansion.toggle(family)
                        }
                    }
                }
            } else if grouped {
                let sections = Dictionary(grouping: results, by: \.category)
                ForEach(EffectCategory.allCases, id: \.self) { category in
                    if let items = sections[category] {
                        section(inspectorCategoryLabel(category), items, open: expansion.isExpanded(category)) {
                            expansion.toggle(category)
                        }
                    }
                }
            } else {
                ForEach(results) { row($0) }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [EffectDescriptor], family: EffectFamily? = nil,
                         open: Bool, toggle: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { toggle() }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).rotationEffect(.degrees(open ? 90 : 0))
                    .foregroundStyle(open ? Studio.accent : Studio.secondary)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(items.count) 項").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(open ? Studio.accent.opacity(0.14) : Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "已展開" : "已收合")
        if open {
            ForEach(items) { row($0, family: family).padding(.leading, 14) }
        }
    }

    private func row(_ desc: EffectDescriptor, family: EffectFamily? = nil) -> some View {
        let refs = EffectRegistry.shared.references(for: desc.id, query: query)
        let reference = refs.first { family == nil || $0.family == family }
        let subtitle = reference.map { family == nil ? "\($0.family.rawValue) · \($0.name)" : $0.name }
        return Button { add(desc) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(desc.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Text(subtitle ?? desc.id)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Image(systemName: "plus.circle.fill")
                    .font(.body)
                    .foregroundStyle(Studio.accent)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private struct InspectorCategoryChip: View {
    @Binding var selectedCategory: EffectCategory?
    let title: String
    let category: EffectCategory?
    var inactive = false

    var body: some View {
        let isSelected = !inactive && selectedCategory == category
        Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isSelected ? Studio.accent.opacity(0.30) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 檔案內共用輔助函式

fileprivate func activeTransformValue(of property: AnimatableProperty<Double>, localTime: RationalTime) -> Double {
    property.evaluate(at: localTime)
}

fileprivate func activeTransformValue(of property: AnimatableProperty<Vec2>, localTime: RationalTime) -> Vec2 {
    property.evaluate(at: localTime)
}

fileprivate func inspectorVec2SliderRange(effectID: String, key: String) -> ClosedRange<Double> {
    switch (effectID, key) {
    case (_, "center"), (_, "viewCenter"), (_, "tileCenter"):
        return 0.0...1.0
    case ("distort.transform", "scale"):
        return 0.0...500.0
    case ("distort.transform", "position"), ("distort.transform", "anchor"):
        return -1500.0...1500.0
    case ("distort.turbulent_displace", "offset"):
        return -1000.0...1000.0
    case ("fx.motion_curve_blur", "shift"):
        return -2.0...2.0
    default:
        return -500.0...500.0
    }
}

fileprivate func inspectorCategoryLabel(_ category: EffectCategory) -> String {
    switch category {
    case .transition: return "轉場"
    case .distort: return "扭曲"
    case .blur: return "模糊銳化"
    case .color: return "調色"
    case .stylize: return "風格化"
    case .generate: return "生成"
    case .keying: return "去背"
    case .upscale: return "超分"
    case .time: return "時間補幀"
    }
}

@MainActor
fileprivate func mutateInspectorLayer(
    store: EditorStore,
    _ layerID: UUID,
    label: String,
    _ update: (inout Layer) -> Void
) {
    store.document.mutate(label: label) { proj in
        guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
              let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else { return }
        update(&proj.compositions[cIdx].layers[lIdx])
    }
    store.document = store.document
}
#endif
