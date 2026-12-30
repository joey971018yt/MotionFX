import Foundation
import CurveMath
import EditorCore
import EffectRegistry
import PresetArchive

#if canImport(SwiftUI)
import SwiftUI

import UniformTypeIdentifiers
#if canImport(PhotosUI)
import PhotosUI
#endif

/// 雙端自適應剪輯工作區（iPhone 直式 / 橫式全螢幕預覽 / iPad 寬視窗三區 / iPad 窄視窗摺疊面板）。
public struct EditorWorkspaceView: View {
    @Bindable private var store: EditorStore

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #if canImport(UIKit)
    @Environment(\.windowControlsLeadingInset) private var windowControlsLeadingInset
    #else
    private let windowControlsLeadingInset: CGFloat = 0
    #endif

    @State private var showLandscapeTimeline: Bool = false
    @State private var showNarrowInspectorDrawer: Bool = false
    @State private var showLandscapeInspectorSheet: Bool = false
    @State private var exportedPresetData: Data?
    @State private var exportedPresetURL: URL?
    @State private var exportPresetError: String?

    @State private var mediaPicker = MediaPickerState()
    @State private var showingNewTextSheet: Bool = false
    @State private var newTextContent: String = "MotionFX 標題"
    private var inlineGraph: Bool {
        store.activeSheet == .graphEditor || store.activeSheet == .velocityEditor
    }

    @AppStorage("motionfx.layout.inspectorWidthRatio") private var inspectorWidthRatio: Double = 0.28
    @AppStorage("motionfx.layout.timelineHeightRatio") private var timelineHeightRatio: Double = 0.30
    @AppStorage("motionfx.layout.compactTimelineHeightRatio") private var compactTimelineHeightRatio: Double = 0.32
    @AppStorage("motionfx.layout.portraitInspectorHeightRatio") private var portraitInspectorHeightRatio: Double = 0.36
    @State private var dragStartInspectorWidth: CGFloat?
    @State private var dragStartTimelineHeight: CGFloat?
    @State private var isResizingInspector: Bool = false
    @State private var isResizingTimeline: Bool = false

    private static let wideBreakpoint: CGFloat = 900

    public init(store: EditorStore) {
        self.store = store
    }

    private var mediaImportErrorBinding: Binding<Bool> {
        Binding(
            get: { store.lastMediaImportError != nil },
            set: { presented in
                if !presented {
                    store.lastMediaImportError = nil
                }
            }
        )
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompactHeight = verticalSizeClass == .compact
            let isWidePad = horizontalSizeClass == .regular && geo.size.width >= Self.wideBreakpoint && !isCompactHeight

            ZStack {
                Studio.base
                    .ignoresSafeArea()

                if inlineGraph {
                    GraphWorkspace(store: store)
                } else if isCompactHeight {
                    iPhoneLandscapeLayout
                } else if isWidePad {
                    iPadWideLayout(isNarrowToolbar: false, totalSize: geo.size)
                } else if horizontalSizeClass == .regular {
                    iPadNarrowLayout(totalSize: geo.size)
                } else {
                    iPhonePortraitLayout(totalSize: geo.size)
                }

                if !inlineGraph && !store.isTimelineMultiSelectMode { keyboardShortcutLayer }
            }
            .onChange(of: store.inspectorOpenNonce) { _, _ in
                if isCompactHeight {
                    showLandscapeInspectorSheet = true
                } else if !isWidePad {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showNarrowInspectorDrawer = true
                    }
                }
            }
        }
        .onChange(of: store.editingMask) { _, selection in
            if selection != nil { showLandscapeInspectorSheet = false }
        }
        .onChange(of: store.pickerTarget) { _, target in
            if target != nil { showLandscapeInspectorSheet = false }
        }
        .onChange(of: store.activeSheet) { _, sheet in
            if sheet == .graphEditor || sheet == .velocityEditor { showLandscapeInspectorSheet = false }
        }
        .sheet(item: Binding<ActiveEditorSheet?>(
            get: { inlineGraph ? nil : store.activeSheet },
            set: { if !inlineGraph { store.activeSheet = $0 } }
        )) { sheet in
            activeSheetView(for: sheet)
        }
        .sheet(isPresented: $showLandscapeInspectorSheet) {
            NavigationStack {
                InspectorPanelView(store: store)
                .disabled(store.isTimelineMultiSelectMode)
                    .navigationTitle("屬性與特效")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showLandscapeInspectorSheet = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingNewTextSheet) {
            newTextLayerSheet
        }
        .alert("素材匯入失敗", isPresented: mediaImportErrorBinding) {
            Button("確定", role: .cancel) {
                store.lastMediaImportError = nil
            }
        } message: {
            Text(store.lastMediaImportError ?? "未知錯誤")
        }
        .overlay { WorkspaceMediaPicker(store: store, picker: $mediaPicker) }
        .onChange(of: store.selectedLayerID) { _, _ in
            exportedPresetData = nil
            exportedPresetURL = nil
            exportPresetError = nil
        }
    }

    // MARK: - Top Liquid Glass Toolbar (Window Controls Avoidance)

    private func topToolbar(isNarrow: Bool) -> some View {
        HStack(spacing: 10) {
            // 左側僅放置低頻操作，並動態避開 iPadOS 26 紅綠燈
            HStack(spacing: 8) {
                Button {
                    store.pause()
                    store.isEditorPresented = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.backward")
                        Text("專案")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(Color.white.opacity(0.16), lineWidth: 0.75))
                }
                .buttonStyle(.plain)

                if !isNarrow {
                    Text(store.project.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // 右側高頻控制區，窄視窗自動摺疊次要按鈕至 [⋯] Menu
            HStack(spacing: 6) {
                Button {
                    store.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: 28, height: 28)
                }
                .disabled(!store.canUndo)
                .buttonStyle(.plain)
                .background(Studio.panel, in: Circle())

                Button {
                    store.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(width: 28, height: 28)
                }
                .disabled(!store.canRedo)
                .buttonStyle(.plain)
                .background(Studio.panel, in: Circle())

                Menu {
                    addMediaAndLayerMenuItems
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 28, height: 28)
                        .background(Studio.panel, in: Circle())
                }
                .accessibilityLabel("匯入素材或新增圖層")
                .disabled(store.isTimelineMultiSelectMode)

                if isNarrow {
                    Menu {
                        previewScaleMenuItems
                        Divider()
                        Button {
                            if let layer = store.selectedLayer {
                                store.updateMotionBlur(layerID: layer.id, enabled: !layer.isMotionBlurEnabled)
                            }
                        } label: {
                            Label(
                                store.selectedLayer?.isMotionBlurEnabled == true ? "關閉動態模糊" : "開啟動態模糊",
                                systemImage: "camera.aperture"
                            )
                        }
                        Button {
                            store.upscalerConfig.splitCompareEnabled.toggle()
                        } label: {
                            Label(
                                store.upscalerConfig.splitCompareEnabled ? "關閉超分對比" : "開啟超分對比",
                                systemImage: "rectangle.split.2x1"
                            )
                        }
                        Button {
                            store.activeSheet = .canvasSettings
                        } label: {
                            Label(
                                "畫布尺寸與比例（\(store.activeComposition.width)×\(store.activeComposition.height)）",
                                systemImage: "aspectratio"
                            )
                        }
                        Button {
                            store.activeSheet = .sharePresetZip
                        } label: {
                            Label("分享預設 ZIP", systemImage: "square.and.arrow.up")
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.deleteSelectedLayer()
                        } label: {
                            Label("刪除所選片段", systemImage: "trash")
                        }
                        .disabled(store.selectedLayer == nil)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 28, height: 28)
                            .background(Studio.panel, in: Circle())
                    }
                } else {
                    Button {
                        store.activeSheet = .canvasSettings
                    } label: {
                        Label("\(store.activeComposition.width)×\(store.activeComposition.height)", systemImage: "aspectratio")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 28)
                            .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }
                    .buttonStyle(.plain)

                    Menu {
                        previewScaleMenuItems
                    } label: {
                        Text(previewScaleLabel(store.previewScale))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 28)
                            .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }

                    Button {
                        if let layer = store.selectedLayer {
                            store.updateMotionBlur(layerID: layer.id, enabled: !layer.isMotionBlurEnabled)
                        }
                    } label: {
                        Text("MB")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(store.selectedLayer?.isMotionBlurEnabled == true ? Studio.accent : Color.secondary)
                            .padding(.horizontal, 9)
                            .frame(minHeight: 28)
                            .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.upscalerConfig.splitCompareEnabled.toggle()
                    } label: {
                        Label("對比", systemImage: "rectangle.split.2x1")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(store.upscalerConfig.splitCompareEnabled ? Studio.accent : Color.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 28)
                            .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button {
                            store.activeSheet = .sharePresetZip
                        } label: {
                            Label("分享預設 .mfxpreset.zip", systemImage: "shippingbox")
                        }
                        Button {
                            store.addBeatMarkerAtPlayhead()
                        } label: {
                            Label("新增節拍標記 (M)", systemImage: "bookmark")
                        }
                        Button {
                            store.splitSelectedLayer()
                        } label: {
                            Label("分割圖層 (⌘⇧D)", systemImage: "scissors")
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.deleteSelectedLayer()
                        } label: {
                            Label("刪除所選片段 (⌘⌫)", systemImage: "trash")
                        }
                        .disabled(store.selectedLayer == nil)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 28, height: 28)
                            .background(Studio.panel, in: Circle())
                    }
                }

                Button {
                    store.activeSheet = .export
                } label: {
                    Text("匯出")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .background(Studio.accent, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, max(12, windowControlsLeadingInset))
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .background(Studio.panel)
        .overlay(alignment: .bottom) { Divider().overlay(Studio.strong) }
    }

    @ViewBuilder
    private var addMediaAndLayerMenuItems: some View {
        MediaImportMenu(picker: $mediaPicker)

        Section("新增圖層") {
            Button {
                addSolidLayer()
            } label: {
                Label("純色圖層 (Solid)", systemImage: "square.fill")
            }
            Menu("形狀圖層 (Shape)") {
                Button { addShapeLayer(kind: .rectangle, title: "矩形圖層") } label: {
                    Label("矩形", systemImage: "rectangle.fill")
                }
                Button { addShapeLayer(kind: .ellipse, title: "圓形圖層") } label: {
                    Label("圓形", systemImage: "circle.fill")
                }
                Button { addShapeLayer(kind: .star, title: "星形圖層") } label: {
                    Label("星形", systemImage: "star.fill")
                }
            }
            Button {
                newTextContent = "MotionFX 標題"
                showingNewTextSheet = true
            } label: {
                Label("文字圖層 (Text)", systemImage: "textformat")
            }
            Button {
                addAdjustmentLayer()
            } label: {
                Label("調整圖層 (Adjustment)", systemImage: "wand.and.stars")
            }
            Button {
                addNullLayer()
            } label: {
                Label("空物件控制層 (Null)", systemImage: "scope")
            }
        }
    }

    @ViewBuilder
    private var previewScaleMenuItems: some View {
        Button { store.previewScale = 1.0 } label: {
            if store.previewScale == 1.0 {
                Label("完整 1/1 (100%)", systemImage: "checkmark")
            } else {
                Text("完整 1/1 (100%)")
            }
        }
        Button { store.previewScale = 0.5 } label: {
            if store.previewScale == 0.5 {
                Label("一半 1/2 (50%)", systemImage: "checkmark")
            } else {
                Text("一半 1/2 (50%)")
            }
        }
        Button { store.previewScale = 0.25 } label: {
            if store.previewScale == 0.25 {
                Label("四分之一 1/4 (25%)", systemImage: "checkmark")
            } else {
                Text("四分之一 1/4 (25%)")
            }
        }
    }

    // MARK: - Layer Creation Helpers

    private func addSolidLayer() {
        let comp = store.activeComposition
        let layer = Layer(
            name: "純色圖層",
            type: .solid,
            inPoint: .zero,
            outPoint: min(comp.duration, .fromSeconds(5.0)),
            payload: .solid(
                color: RGBA(r: 0.16, g: 0.28, b: 0.48, a: 1.0),
                width: comp.width,
                height: comp.height
            )
        )
        store.addLayer(layer)
    }

    private func addShapeLayer(kind: ShapeKind, title: String) {
        let comp = store.activeComposition
        let layer = Layer(
            name: title,
            type: .shape,
            inPoint: .zero,
            outPoint: min(comp.duration, .fromSeconds(5.0)),
            payload: .shape(
                kind: kind,
                fillColor: RGBA(r: 0.12, g: 0.72, b: 0.94, a: 1.0),
                strokeColor: RGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.9),
                strokeWidth: 4.0
            )
        )
        store.addLayer(layer)
    }

    private func addTextLayer(content: String) {
        let comp = store.activeComposition
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "MotionFX 標題" : trimmed
        let layer = Layer(
            name: "文字：\(title)",
            type: .text,
            inPoint: .zero,
            outPoint: min(comp.duration, .fromSeconds(5.0)),
            payload: .text(
                content: title,
                fontName: "PingFangTC-Semibold",
                fontSize: max(36.0, Double(min(comp.width, comp.height)) * 0.08),
                color: .white
            )
        )
        store.addLayer(layer)
    }

    private func addAdjustmentLayer() {
        let layer = Layer(
            name: "調整圖層",
            type: .adjustment,
            inPoint: .zero,
            outPoint: store.activeComposition.duration,
            payload: .adjustment
        )
        store.addLayer(layer)
    }

    private func addNullLayer() {
        let layer = Layer(
            name: "Null 控制層",
            type: .null,
            inPoint: .zero,
            outPoint: store.activeComposition.duration,
            payload: .null
        )
        store.addLayer(layer)
    }

    // MARK: - Transport Controls

    private var transportBar: some View {
        HStack(spacing: 14) {
            Button {
                store.skipFrames(-1)
            } label: {
                Image(systemName: "backward.frame.fill")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)

            Button {
                store.togglePlay()
            } label: {
                Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .foregroundStyle(Color.white)
                    .frame(width: 38, height: 38)
                    .background(Studio.control, in: Circle())
                    .overlay(Circle().stroke(Studio.strong, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                store.skipFrames(1)
            } label: {
                Image(systemName: "forward.frame.fill")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)

            Spacer()

            HStack(spacing: 4) {
                Text(store.currentTimecodeFormatted).foregroundStyle(Studio.primary)
                Text("/ " + store.durationTimecodeFormatted).foregroundStyle(Studio.secondary)
            }
            .font(.system(size: 14, weight: .medium).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.7)

            Spacer()

            Button {
                store.addBeatMarkerAtPlayhead()
            } label: {
                Image(systemName: "flag.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.red.opacity(0.9))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在播放頭新增節拍標記")

            Button {
                store.splitSelectedLayer()
            } label: {
                Image(systemName: "scissors")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)
            .disabled(store.selectedLayer == nil)
            .accessibilityLabel("分割選取圖層")

            Button(role: .destructive) {
                store.deleteSelectedLayer()
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(store.selectedLayer == nil ? Color.secondary : Color.red.opacity(0.9))
            }
            .buttonStyle(.plain)
            .disabled(store.selectedLayer == nil)
            .accessibilityLabel("刪除所選片段")
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
    }

    // MARK: - Adaptive Layouts

    private func iPhonePortraitLayout(totalSize: CGSize) -> some View {
        let minTimelineH: CGFloat = 140
        let maxTimelineH: CGFloat = max(170, totalSize.height * 0.58)

        let chromeReserve: CGFloat = 180
        let minPreviewH: CGFloat = 140
        let minDockedTimelineH: CGFloat = 120
        let minInspectorH: CGFloat = 180
        let usableH = max(minPreviewH + minDockedTimelineH + minInspectorH, totalSize.height - chromeReserve)
        let maxInspectorH = max(minInspectorH, min(totalSize.height * 0.45, usableH - minPreviewH - minDockedTimelineH))
        let currentInspectorH = min(max(CGFloat(portraitInspectorHeightRatio) * totalSize.height, minInspectorH), maxInspectorH)
        let maxDockedTimelineH = max(minDockedTimelineH, usableH - minPreviewH - currentInspectorH)

        let activeMinTimelineH = showNarrowInspectorDrawer ? minDockedTimelineH : minTimelineH
        let activeMaxTimelineH = showNarrowInspectorDrawer ? maxDockedTimelineH : maxTimelineH
        let currentTimelineH = min(max(CGFloat(compactTimelineHeightRatio) * totalSize.height, activeMinTimelineH), activeMaxTimelineH)

        return VStack(spacing: 0) {
            topToolbar(isNarrow: true)

            MetalCanvasView(store: store)
                .allowsHitTesting(!store.isTimelineMultiSelectMode)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            transportBar

            verticalSplitHandle(
                currentHeight: currentTimelineH,
                minHeight: activeMinTimelineH,
                maxHeight: activeMaxTimelineH,
                totalHeight: totalSize.height,
                ratio: $compactTimelineHeightRatio,
                defaultRatio: 0.32
            )

            TimelineView(store: store)
                .frame(height: currentTimelineH)
                .background(Studio.base)

            if showNarrowInspectorDrawer {
                DockedPortraitInspectorContainer(
                    store: store,
                    currentHeight: currentInspectorH,
                    minHeight: minInspectorH,
                    maxHeight: maxInspectorH,
                    totalHeight: totalSize.height,
                    heightRatio: $portraitInspectorHeightRatio,
                    defaultRatio: 0.36,
                    onClose: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            showNarrowInspectorDrawer = false
                        }
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 0) {
                bottomToolButton(
                    title: "屬性",
                    icon: "slider.horizontal.3",
                    isActive: showNarrowInspectorDrawer && store.inspectorTab == .properties
                ) {
                    togglePortraitInspector(tab: .properties)
                }
                bottomToolButton(
                    title: "曲線",
                    icon: "point.topleft.down.to.point.bottomright.curvepath"
                ) {
                    store.activeSheet = .graphEditor
                }
                bottomToolButton(
                    title: "變速",
                    icon: "speedometer",
                    isActive: showNarrowInspectorDrawer && store.inspectorTab == .speed
                ) {
                    togglePortraitInspector(tab: .speed)
                }
                bottomToolButton(
                    title: "特效",
                    icon: "sparkles",
                    isActive: showNarrowInspectorDrawer && store.inspectorTab == .effects
                ) {
                    togglePortraitInspector(tab: .effects)
                }
                bottomToolButton(
                    title: "超分",
                    icon: "arrow.up.left.and.arrow.down.right",
                    isActive: showNarrowInspectorDrawer && store.inspectorTab == .upscaler
                ) {
                    togglePortraitInspector(tab: .upscaler)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .background(Studio.panel)
            .disabled(store.isTimelineMultiSelectMode)
        }
    }

    private func togglePortraitInspector(tab: InspectorTab) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            if showNarrowInspectorDrawer && store.inspectorTab == tab {
                showNarrowInspectorDrawer = false
            } else {
                store.inspectorTab = tab
                showNarrowInspectorDrawer = true
            }
        }
    }

    private var iPhoneLandscapeLayout: some View {
        ZStack(alignment: .bottom) {
            MetalCanvasView(store: store)
                .allowsHitTesting(!store.isTimelineMultiSelectMode)
                .ignoresSafeArea()

            VStack {
                topToolbar(isNarrow: true)
                Spacer()
            }

            VStack(spacing: 8) {
                if showLandscapeTimeline {
                    TimelineView(store: store)
                        .frame(height: 120)
                        .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))
                        .padding(.horizontal, 12)
                }

                HStack(spacing: 16) {
                    Button { store.togglePlay() } label: {
                        Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                            .font(.headline)
                            .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)

                    Text(store.currentTimecodeFormatted)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.white)

                    Button {
                        store.upscalerConfig.splitCompareEnabled.toggle()
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .foregroundStyle(store.upscalerConfig.splitCompareEnabled ? Studio.accent : Color.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            showLandscapeTimeline.toggle()
                        }
                    } label: {
                        Image(systemName: showLandscapeTimeline ? "chevron.down" : "timeline.selection")
                            .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(Color.white.opacity(0.2), lineWidth: 0.75))
                .padding(.bottom, 12)
            }
        }
    }

    private func iPadWideLayout(isNarrowToolbar: Bool, totalSize: CGSize) -> some View {
        let minInspectorW: CGFloat = 240
        let maxInspectorW: CGFloat = max(260, min(totalSize.width * 0.52, totalSize.width - 320))
        let currentInspectorW = min(max(CGFloat(inspectorWidthRatio) * totalSize.width, minInspectorW), maxInspectorW)

        let minTimelineH: CGFloat = 150
        let maxTimelineH: CGFloat = max(180, totalSize.height * 0.60)
        let currentTimelineH = min(max(CGFloat(timelineHeightRatio) * totalSize.height, minTimelineH), maxTimelineH)

        return VStack(spacing: 0) {
            topToolbar(isNarrow: isNarrowToolbar)

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    MetalCanvasView(store: store)
                .allowsHitTesting(!store.isTimelineMultiSelectMode)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    transportBar
                }
                .frame(minWidth: 280, maxWidth: .infinity)

                horizontalSplitHandle(
                    currentWidth: currentInspectorW,
                    minWidth: minInspectorW,
                    maxWidth: maxInspectorW,
                    totalWidth: totalSize.width
                )

                InspectorPanelView(store: store)
                .disabled(store.isTimelineMultiSelectMode)
                    .frame(width: currentInspectorW)
                    .background(Studio.base)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            verticalSplitHandle(
                currentHeight: currentTimelineH,
                minHeight: minTimelineH,
                maxHeight: maxTimelineH,
                totalHeight: totalSize.height,
                ratio: $timelineHeightRatio,
                defaultRatio: 0.30
            )

            TimelineView(store: store)
                .frame(height: currentTimelineH)
                .background(Studio.base)
        }
    }

    private func iPadNarrowLayout(totalSize: CGSize) -> some View {
        let minTimelineH: CGFloat = 140
        let maxTimelineH: CGFloat = max(170, totalSize.height * 0.58)

        let chromeReserve: CGFloat = 128
        let minPreviewH: CGFloat = 180
        let minDockedTimelineH: CGFloat = 136
        let minInspectorH: CGFloat = 220
        let usableH = max(minPreviewH + minDockedTimelineH + minInspectorH, totalSize.height - chromeReserve)
        let maxInspectorH = max(minInspectorH, min(totalSize.height * 0.46, usableH - minPreviewH - minDockedTimelineH))
        let currentInspectorH = min(max(CGFloat(portraitInspectorHeightRatio) * totalSize.height, minInspectorH), maxInspectorH)
        let maxDockedTimelineH = max(minDockedTimelineH, usableH - minPreviewH - currentInspectorH)

        let activeMinTimelineH = showNarrowInspectorDrawer ? minDockedTimelineH : minTimelineH
        let activeMaxTimelineH = showNarrowInspectorDrawer ? maxDockedTimelineH : maxTimelineH
        let currentTimelineH = min(max(CGFloat(compactTimelineHeightRatio) * totalSize.height, activeMinTimelineH), activeMaxTimelineH)

        return VStack(spacing: 0) {
            topToolbar(isNarrow: true)

            Divider().overlay(Color.white.opacity(0.08))

            MetalCanvasView(store: store)
                .allowsHitTesting(!store.isTimelineMultiSelectMode)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 0) {
                transportBar
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        showNarrowInspectorDrawer.toggle()
                    }
                } label: {
                    Label(
                        showNarrowInspectorDrawer ? "收合面板" : "面板",
                        systemImage: showNarrowInspectorDrawer ? "chevron.down" : "slider.horizontal.3"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(showNarrowInspectorDrawer ? Studio.accent : Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        showNarrowInspectorDrawer ? Studio.accent.opacity(0.18) : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: Studio.radiusControl)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(
                            showNarrowInspectorDrawer ? Studio.accent.opacity(0.6) : Color.white.opacity(0.16),
                            lineWidth: 0.75
                        )
                    )
                }
                .buttonStyle(.plain)
                .padding(.trailing, 12)
            }

            verticalSplitHandle(
                currentHeight: currentTimelineH,
                minHeight: activeMinTimelineH,
                maxHeight: activeMaxTimelineH,
                totalHeight: totalSize.height,
                ratio: $compactTimelineHeightRatio,
                defaultRatio: 0.32
            )

            TimelineView(store: store)
                .frame(height: currentTimelineH)
                .background(Studio.base)

            if showNarrowInspectorDrawer {
                DockedPortraitInspectorContainer(
                    store: store,
                    currentHeight: currentInspectorH,
                    minHeight: minInspectorH,
                    maxHeight: maxInspectorH,
                    totalHeight: totalSize.height,
                    heightRatio: $portraitInspectorHeightRatio,
                    defaultRatio: 0.36,
                    onClose: {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            showNarrowInspectorDrawer = false
                        }
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func horizontalSplitHandle(
        currentWidth: CGFloat,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        totalWidth: CGFloat
    ) -> some View {
        ZStack {
            Rectangle()
                .fill(isResizingInspector ? Studio.accent.opacity(0.18) : Color.white.opacity(0.03))
            Rectangle()
                .fill(isResizingInspector ? Studio.accent : Studio.strong)
                .frame(width: 1)
            RoundedRectangle(cornerRadius: Studio.radiusControl)
                .fill(isResizingInspector ? Studio.accent : Color.clear)
                .frame(width: 3, height: 32)
        }
        .frame(width: 12)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartInspectorWidth == nil {
                        dragStartInspectorWidth = currentWidth
                        isResizingInspector = true
                    }
                    let startW = dragStartInspectorWidth ?? currentWidth
                    let nextW = min(max(startW - value.translation.width, minWidth), maxWidth)
                    inspectorWidthRatio = Double(nextW / max(totalWidth, 1))
                }
                .onEnded { _ in
                    dragStartInspectorWidth = nil
                    isResizingInspector = false
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                inspectorWidthRatio = 0.28
            }
        }
        .accessibilityLabel("調整預覽窗與控制面板寬度比例")
    }

    private func verticalSplitHandle(
        currentHeight: CGFloat,
        minHeight: CGFloat,
        maxHeight: CGFloat,
        totalHeight: CGFloat,
        ratio: Binding<Double>,
        defaultRatio: Double
    ) -> some View {
        ZStack {
            Rectangle()
                .fill(isResizingTimeline ? Studio.accent.opacity(0.18) : Color.white.opacity(0.03))
            Rectangle()
                .fill(isResizingTimeline ? Studio.accent : Studio.strong)
                .frame(height: 1)
            RoundedRectangle(cornerRadius: Studio.radiusControl)
                .fill(isResizingTimeline ? Studio.accent : Color.clear)
                .frame(width: 36, height: 3.5)
        }
        .frame(height: 14)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartTimelineHeight == nil {
                        dragStartTimelineHeight = currentHeight
                        isResizingTimeline = true
                    }
                    let startH = dragStartTimelineHeight ?? currentHeight
                    let nextH = min(max(startH - value.translation.height, minHeight), maxHeight)
                    ratio.wrappedValue = Double(nextH / max(totalHeight, 1))
                }
                .onEnded { _ in
                    dragStartTimelineHeight = nil
                    isResizingTimeline = false
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                ratio.wrappedValue = defaultRatio
            }
        }
        .accessibilityLabel("調整時間軸高度比例")
    }

    private func bottomToolButton(title: String, icon: String, isActive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.caption2.weight(isActive ? .semibold : .regular))
            }
            .foregroundStyle(isActive ? Studio.accent : Color.white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(
                isActive ? Studio.accent.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Keyboard Shortcuts (AE-aligned)

    private var keyboardShortcutLayer: some View {
        Group {
            Button("") { store.togglePlay() }
                .keyboardShortcut(.space, modifiers: [])
            Button("") { store.undo() }
                .keyboardShortcut("z", modifiers: [.command])
            Button("") { store.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            Button("") { store.splitSelectedLayer() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("") { store.deleteSelectedLayer() }
                .keyboardShortcut(.delete, modifiers: [.command])
            Button("") { store.addBeatMarkerAtPlayhead() }
                .keyboardShortcut("m", modifiers: [])
            Button("") { focusProperty("position") }
                .keyboardShortcut("p", modifiers: [])
            Button("") { focusProperty("scale") }
                .keyboardShortcut("s", modifiers: [])
            Button("") { focusProperty("rotation") }
                .keyboardShortcut("r", modifiers: [])
            Button("") { focusProperty("opacity") }
                .keyboardShortcut("t", modifiers: [])
            Button("") { focusProperty("keyframes") }
                .keyboardShortcut("u", modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func focusProperty(_ key: String) {
        store.expandedPropertyFilter = key
        store.inspectorTab = .properties
    }

    // MARK: - Sheets

    private var newTextLayerSheet: some View {
        NavigationStack {
            Form {
                Section("文字內容") {
                    TextField("輸入標題或字幕", text: $newTextContent)
                }
            }
            .navigationTitle("新增文字圖層")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingNewTextSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入") {
                        addTextLayer(content: newTextContent)
                        showingNewTextSheet = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .presentationDetents([.height(220)])
    }

    @ViewBuilder
    private func activeSheetView(for sheet: ActiveEditorSheet) -> some View {
        switch sheet {
        case .graphEditor, .velocityEditor:
            EmptyView() // Both use the inline Metal workspace.
        case .effectPicker:
            NavigationStack {
                InspectorPanelView(store: store)
                .disabled(store.isTimelineMultiSelectMode)
                    .navigationTitle("特效選擇器")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { store.activeSheet = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .onAppear {
                store.inspectorTab = .effects
            }

        case .export:
            ExportSheetView(store: store)

        case .sharePresetZip:
            sharePresetZipSheetView

        case .canvasSettings:
            CanvasSettingsSheetView(store: store)
        }
    }

    private var sharePresetZipSheetView: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "shippingbox.circle.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(Studio.accent)

                Text("匯出為 .mfxpreset.zip")
                    .font(.title3.weight(.bold))

                if let layer = store.selectedLayer {
                    Text("將打包「\(layer.name)」的 \(layer.effects.count) 個特效與關鍵幀曲線，附帶 manifest.json 與 SHA-256 校驗碼。")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                }

                if let data = exportedPresetData {
                    Label("已成功產生預設包（\(data.count) bytes）", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.green)

                    if let tempURL = exportedPresetURL {
                        ShareLink(item: tempURL) {
                            Label("透過 Share Sheet / AirDrop 分享", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if let error = exportPresetError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }

                Button("立即打包預設 ZIP") {
                    do {
                        let data = try store.exportSelectedLayerPresetZip()
                        let tempURL = try writeTempPresetFile(data: data)
                        exportedPresetData = data
                        exportedPresetURL = tempURL
                        exportPresetError = nil
                    } catch {
                        exportedPresetData = nil
                        exportedPresetURL = nil
                        exportPresetError = error.localizedDescription
                    }
                }
                .buttonStyle(.bordered)
                .disabled(store.selectedLayer == nil)
            }
            .padding(24)
            .navigationTitle("分享預設 ZIP")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        exportedPresetData = nil
                        exportedPresetURL = nil
                        exportPresetError = nil
                        store.activeSheet = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func writeTempPresetFile(data: Data) throws -> URL {
        let name = (store.selectedLayer?.name ?? "MotionFXPreset")
            .replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name).mfxpreset.zip")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func previewScaleLabel(_ scale: Double) -> String {
        if scale >= 0.9 { return "1/1" }
        if scale >= 0.4 { return "1/2" }
        return "1/4"
    }
}

private struct CanvasSettingsSheetView: View {
    @Bindable var store: EditorStore

    @State private var width: Int
    @State private var height: Int
    @State private var fps: Double
    @State private var durationSeconds: Double
    @State private var durationText: String
    @State private var aspectLocked: Bool = false
    @State private var scaleMatchingSolids: Bool = true
    @FocusState private var isDurationFocused: Bool

    private static let durationRange = TimelineSnapEngine.durationRange
    private static let quickDurationPresets: [Double] = [5, 10, 15, 30, 60]

    init(store: EditorStore) {
        self.store = store
        let comp = store.activeComposition
        let clampedDuration = min(
            max(comp.duration.seconds, Self.durationRange.lowerBound),
            Self.durationRange.upperBound
        )
        self._width = State(initialValue: CanvasDimensionLimits.sanitized(comp.width))
        self._height = State(initialValue: CanvasDimensionLimits.sanitized(comp.height))
        self._fps = State(initialValue: comp.fps)
        self._durationSeconds = State(initialValue: clampedDuration)
        self._durationText = State(initialValue: Self.formatDurationField(clampedDuration))
    }

    var body: some View {
        NavigationStack {
            Form {
                CanvasSizeEditorSection(
                    width: $width,
                    height: $height,
                    aspectLocked: $aspectLocked
                )

                Section("合成選項") {
                    Picker("幀率", selection: $fps) {
                        Text("24 fps").tag(24.0)
                        Text("30 fps").tag(30.0)
                        Text("60 fps").tag(60.0)
                        Text("120 fps").tag(120.0)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("合成總時長")
                                .font(.subheadline)
                            Spacer(minLength: 8)
                            TextField("秒", text: $durationText)
                                .multilineTextAlignment(.trailing)
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .frame(width: 68)
                                .textFieldStyle(.roundedBorder)
                                #if canImport(UIKit)
                                .keyboardType(.decimalPad)
                                #endif
                                .focused($isDurationFocused)
                                .onSubmit {
                                    commitDurationText()
                                }
                                .onChange(of: isDurationFocused) { _, focused in
                                    if !focused {
                                        commitDurationText()
                                    }
                                }
                                .onChange(of: durationText) { _, newValue in
                                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if let parsed = Double(trimmed),
                                       parsed >= Self.durationRange.lowerBound,
                                       parsed <= Self.durationRange.upperBound {
                                        durationSeconds = parsed
                                    }
                                }
                            Text("秒")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                            Stepper(
                                "",
                                value: Binding(
                                    get: { durationSeconds },
                                    set: { setDuration($0) }
                                ),
                                in: Self.durationRange,
                            )
                            .labelsHidden()
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Self.quickDurationPresets, id: \.self) { preset in
                                    let isActive = abs(durationSeconds - preset) < 0.01
                                    Button {
                                        setDuration(preset)
                                    } label: {
                                        Text("\(Int(preset))s")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(
                                                isActive ? Studio.accent.opacity(0.28) : Color.white.opacity(0.08),
                                                in: RoundedRectangle(cornerRadius: Studio.radiusControl)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Text("範圍 1–600 秒；在時間軸拖曳圖層右邊緣亦可自動延長合成時長。")
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.vertical, 2)

                    Toggle("同步調整滿版純色背景", isOn: $scaleMatchingSolids)
                }
            }
            .navigationTitle("畫布尺寸與比例")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { store.activeSheet = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("套用") {
                        commitDurationText()
                        store.updateActiveCompositionCanvas(
                            width: width,
                            height: height,
                            fps: fps,
                            scaleMatchingSolids: scaleMatchingSolids
                        )
                        if abs(durationSeconds - store.activeComposition.duration.seconds) > 1e-4 {
                            store.updateCompositionDuration(durationSeconds)
                        }
                        store.activeSheet = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
                #if canImport(UIKit)
                if isDurationFocused {
                    ToolbarItem(placement: .keyboard) {
                        Button("完成") {
                            commitDurationText()
                            isDurationFocused = false
                        }
                    }
                }
                #endif
            }
        }
        .presentationDetents([.large])
    }

    private func setDuration(_ seconds: Double) {
        let clamped = min(max(seconds, Self.durationRange.lowerBound), Self.durationRange.upperBound)
        durationSeconds = clamped
        durationText = Self.formatDurationField(clamped)
    }

    private func commitDurationText() {
        let trimmed = durationText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Double(trimmed) {
            setDuration(parsed)
        } else {
            durationText = Self.formatDurationField(durationSeconds)
        }
    }

    private static func formatDurationField(_ seconds: Double) -> String {
        if abs(seconds - seconds.rounded()) < 0.005 {
            return String(format: "%.0f", seconds.rounded())
        }
        return String(format: "%.2f", seconds)
    }
}

private struct ExportSheetView: View {
    @Bindable var store: EditorStore
    @State private var bitrateText: String = ""
    @FocusState private var isBitrateFocused: Bool

    private static let quickBitratePresetsKbps: [Int] = [8_000, 20_000, 50_000, 100_000]

    var body: some View {
        let comp = store.activeComposition
        let settings = store.project.globalExportSettings
        let currentCodec = settings.codec.normalizedForMP4
        let recommendedKbps = ExportSettings.recommendedBitrateKbps(
            width: comp.width,
            height: comp.height,
            fps: comp.fps,
            codec: currentCodec
        )
        let effectiveVideoKbps = settings.bitrateMode == .recommended
            ? recommendedKbps
            : min(max(settings.customBitrateKbps, ExportSettings.minVideoBitrateKbps), ExportSettings.maxVideoBitrateKbps)
        let estimatedSizeMB = ((Double(effectiveVideoKbps) + Double(settings.audioBitrate.rawValue)) / 8.0)
            * max(0.0, comp.duration.seconds) / 1024.0

        return NavigationStack {
            Form {
                Section("輸出規格") {
                    LabeledContent("解析度", value: "\(comp.width) × \(comp.height)")
                    LabeledContent("比例", value: CanvasAspectRatio.displayRatioLabel(width: comp.width, height: comp.height))
                    LabeledContent("幀率", value: "\(Int(comp.fps)) fps")
                    LabeledContent("輸出格式", value: "MP4 (.mp4)")
                    LabeledContent("超分引擎", value: store.upscalerConfig.engine.rawValue)
                    Button {
                        store.activeSheet = .canvasSettings
                    } label: {
                        Label("調整畫布尺寸與比例…", systemImage: "aspectratio")
                    }
                }

                Section("影片編碼與碼率") {
                    Picker("視訊編碼", selection: Binding(
                        get: { currentCodec },
                        set: { newCodec in
                            store.updateExportSettings {
                                $0.codec = newCodec
                                if newCodec == .h264 && $0.colorSpace == .hdrHLG { $0.colorSpace = .rec709 }
                            }
                        }
                    )) {
                        ForEach(VideoCodecPreset.mp4Codecs, id: \.self) { codec in
                            Text(codec.displayName).tag(codec)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("碼率模式", selection: Binding(
                        get: { settings.bitrateMode },
                        set: { newMode in
                            store.updateExportSettings { target in
                                target.bitrateMode = newMode
                                if newMode == .custom && target.customBitrateKbps < ExportSettings.minVideoBitrateKbps {
                                    target.customBitrateKbps = recommendedKbps
                                }
                            }
                            bitrateText = "\(store.project.globalExportSettings.customBitrateKbps)"
                        }
                    )) {
                        Text("推薦").tag(VideoBitrateMode.recommended)
                        Text("自訂").tag(VideoBitrateMode.custom)
                    }
                    .pickerStyle(.segmented)

                    if settings.bitrateMode == .recommended {
                        LabeledContent(
                            "推薦編碼速率",
                            value: "\(recommendedKbps.formatted(.number)) kbps (\(String(format: "%.2f", Double(recommendedKbps) / 1000.0)) Mbps)"
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("自訂碼率")
                                    .font(.subheadline)
                                Spacer()
                                TextField("kbps", text: $bitrateText)
                                    #if canImport(UIKit)
                                    .keyboardType(.numberPad)
                                    #endif
                                    .multilineTextAlignment(.trailing)
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .frame(width: 96)
                                    .textFieldStyle(.roundedBorder)
                                    .focused($isBitrateFocused)
                                    .onSubmit {
                                        commitBitrateText()
                                    }
                                    .onChange(of: isBitrateFocused) { _, focused in
                                        if !focused {
                                            commitBitrateText()
                                        }
                                    }
                                Text("kbps")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(Color.secondary)
                            }

                            HStack {
                                Text(String(format: "%.2f Mbps（最高 100 Mbps）", Double(settings.customBitrateKbps) / 1000.0))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Color.secondary)
                                Spacer()
                                Button("套用推薦") {
                                    setCustomBitrateKbps(recommendedKbps)
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }

                            StudioMicroSlider(
                                value: Binding(
                                    get: { Double(settings.customBitrateKbps) },
                                    set: { newVal in
                                        setCustomBitrateKbps(Int(newVal.rounded()))
                                    }
                                ),
                                in: Double(ExportSettings.minVideoBitrateKbps)...Double(ExportSettings.maxVideoBitrateKbps)
                            )

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Self.quickBitratePresetsKbps, id: \.self) { kbps in
                                        let isActive = settings.customBitrateKbps == kbps
                                        Button {
                                            setCustomBitrateKbps(kbps)
                                        } label: {
                                            Text(kbps >= 1_000 ? "\(kbps / 1_000) Mbps" : "\(kbps) kbps")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(
                                                    isActive ? Studio.accent.opacity(0.28) : Color.white.opacity(0.08),
                                                    in: RoundedRectangle(cornerRadius: Studio.radiusControl)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    Picker("色彩空間", selection: Binding(
                        get: { settings.colorSpace },
                        set: { newCS in
                            store.updateExportSettings {
                                $0.colorSpace = newCS
                                if newCS == .hdrHLG { $0.codec = .hevc }
                            }
                        }
                    )) {
                        Text("Rec.709").tag(ColorSpacePreset.rec709)
                        Text("Display P3").tag(ColorSpacePreset.displayP3)
                        Text("HDR · HLG 10-bit").tag(ColorSpacePreset.hdrHLG)
                    }
                    if settings.colorSpace == .hdrHLG {
                        Text("HEVC Main 10 · BT.2020 HLG。AI 生成的中間幀使用 8-bit HLG 模型輸入。").font(.caption)
                    }
                    Toggle("匯出後自動存入相簿", isOn: Binding(
                        get: { store.saveExportsToPhotos }, set: { store.saveExportsToPhotos = $0 }
                    ))
                }

                Section("音訊編碼") {
                    Picker("音訊碼率", selection: Binding(
                        get: { settings.audioBitrate },
                        set: { newRate in
                            store.updateExportSettings { $0.audioBitrate = newRate }
                        }
                    )) {
                        ForEach(AudioBitratePreset.allCases, id: \.self) { preset in
                            Text(preset.displayLabel).tag(preset)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section("預估輸出") {
                    LabeledContent(
                        "預估檔案大小",
                        value: String(format: "%.1f MB", max(0.1, estimatedSizeMB))
                    )
                    LabeledContent(
                        "總碼率",
                        value: "\((effectiveVideoKbps + settings.audioBitrate.rawValue).formatted(.number)) kbps"
                    )
                }

                if store.isExporting {
                    Section("匯出進度") {
                        ProgressView(value: store.exportProgress)
                            .tint(Studio.accent)
                        HStack {
                            Text("正在以 Metal / AVAssetWriter 渲染 \(Int((store.exportProgress * 100).rounded()))%")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                            Spacer()
                            if let eta = store.exportETA, eta > 0 {
                                Text(String(format: "預估剩餘 %.0fs", eta))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        if store.isExportThermalThrottled {
                            Label("系統散熱節流保護中，輸出速度暫時放緩", systemImage: "thermometer.high")
                                .font(.caption2)
                                .foregroundStyle(Color.orange)
                        }
                    }
                } else if let error = store.lastExportError {
                    Section("匯出失敗") {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.red)
                    }
                } else if let exportedURL = store.lastExportedVideoURL {
                    Section("匯出完成") {
                        Label("已產生真實影片檔案：\(exportedURL.lastPathComponent)", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.green)
                        if let message = store.photoMessage { Text(message).font(.caption) }
                        Button {
                            Task { await store.saveVideoToPhotos(exportedURL) }
                        } label: {
                            Label(store.savingPhoto ? "儲存中…" : "儲存到相簿", systemImage: "photo.badge.plus")
                        }.disabled(store.savingPhoto || store.savedPhotoURL == exportedURL)
                        ShareLink(item: exportedURL) {
                            Label("分享或儲存影片", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                Section {
                    if store.isExporting {
                        Button("取消匯出", role: .destructive) {
                            store.cancelExport()
                        }
                    } else {
                        Button {
                            if settings.bitrateMode == .custom {
                                commitBitrateText()
                            }
                            store.startExport()
                        } label: {
                            Label(
                                store.lastExportedVideoURL == nil ? "開始匯出 MP4 影片" : "重新匯出 MP4 影片",
                                systemImage: "film.stack"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("匯出影片")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { store.activeSheet = nil }
                }
                if isBitrateFocused {
                    ToolbarItem(placement: .keyboard) {
                        Button("完成") {
                            commitBitrateText()
                            isBitrateFocused = false
                        }
                    }
                }
            }
            .onAppear {
                bitrateText = "\(settings.customBitrateKbps)"
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func setCustomBitrateKbps(_ kbps: Int) {
        let clamped = min(max(kbps, ExportSettings.minVideoBitrateKbps), ExportSettings.maxVideoBitrateKbps)
        store.updateExportSettings { $0.customBitrateKbps = clamped }
        bitrateText = "\(clamped)"
    }

    private func commitBitrateText() {
        let cleaned = bitrateText.filter { $0.isNumber }
        if let parsed = Int(cleaned) {
            setCustomBitrateKbps(parsed)
        } else {
            bitrateText = "\(store.project.globalExportSettings.customBitrateKbps)"
        }
    }
}

// MARK: - 直式內嵌檢視器面板容器（非泛型獨立 View 防火牆）

@MainActor
private struct DockedPortraitInspectorContainer: View {
    let store: EditorStore
    let currentHeight: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let totalHeight: CGFloat
    @Binding var heightRatio: Double
    let defaultRatio: Double
    let onClose: () -> Void

    @State private var dragStartHeight: CGFloat?
    @State private var isResizing: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Rectangle()
                    .fill(isResizing ? Studio.accent.opacity(0.16) : Studio.panel)

                VStack {
                    Rectangle()
                        .fill(isResizing ? Studio.accent.opacity(0.8) : Color.white.opacity(0.12))
                        .frame(height: 1)
                    Spacer()
                }

                RoundedRectangle(cornerRadius: Studio.radiusControl)
                    .fill(isResizing ? Studio.accent : Color.white.opacity(0.38))
                    .frame(width: 38, height: 3.5)

                HStack {
                    Spacer()
                    Button(action: onClose) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.down")
                            Text("收合")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收合檢視器面板")
                    .padding(.trailing, 10)
                }
            }
            .frame(height: 26)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartHeight == nil {
                            dragStartHeight = currentHeight
                            isResizing = true
                        }
                        let startH = dragStartHeight ?? currentHeight
                        let nextH = min(max(startH - value.translation.height, minHeight), maxHeight)
                        heightRatio = Double(nextH / max(totalHeight, 1))
                    }
                    .onEnded { _ in
                        dragStartHeight = nil
                        isResizing = false
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    heightRatio = defaultRatio
                }
            }
            .accessibilityLabel("調整底部檢視器面板高度比例")

            InspectorPanelView(store: store)
                .disabled(store.isTimelineMultiSelectMode)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: currentHeight)
        .background(Studio.panel)
    }
}

// MARK: - 素材來源與匯入進度

private enum MediaImportAction {
    case video, image, audio, soundtrack, lut

    var kind: AssetKind {
        switch self {
        case .video: .video
        case .image: .image
        case .audio, .soundtrack: .audio
        case .lut: .lut
        }
    }

    var types: [UTType] {
        switch self {
        case .video, .soundtrack: [.movie, .mpeg4Movie, .quickTimeMovie]
        case .image: [.image]
        case .audio: [.audio]
        case .lut: [UTType.data, UTType.plainText] + [UTType(filenameExtension: "cube")].compactMap { $0 }
        }
    }
}

private struct MediaPickerState {
    var action: MediaImportAction = .video
    var files = false
    var photos = false
}

@MainActor
private struct MediaImportMenu: View {
    @Binding var picker: MediaPickerState

    var body: some View {
        Section("匯入素材") {
            MovieSourceMenu(picker: $picker, action: .video)
            Button {
                picker = MediaPickerState(action: .image, files: true)
            } label: {
                Label("匯入圖片", systemImage: "photo")
            }
            Button {
                picker = MediaPickerState(action: .audio, files: true)
            } label: {
                Label("匯入音訊檔案", systemImage: "music.note")
            }
            MovieSourceMenu(picker: $picker, action: .soundtrack)
            Button {
                picker = MediaPickerState(action: .lut, files: true)
            } label: {
                Label("匯入 .cube LUT", systemImage: "camera.filters")
            }
        }
    }
}

@MainActor
private struct MovieSourceMenu: View {
    @Binding var picker: MediaPickerState
    let action: MediaImportAction

    var body: some View {
        Menu {
            #if canImport(PhotosUI)
            Button {
                picker = MediaPickerState(action: action, photos: true)
            } label: {
                Label("照片圖庫", systemImage: "photo.on.rectangle")
            }
            #endif
            Button {
                picker = MediaPickerState(action: action, files: true)
            } label: {
                Label("檔案", systemImage: "folder")
            }
        } label: {
            if action == .soundtrack {
                Label("從影片提取音訊", systemImage: "waveform")
            } else {
                Label("匯入影片", systemImage: "film")
            }
        }
    }
}

@MainActor
private struct WorkspaceMediaPicker: View {
    let store: EditorStore
    @Binding var picker: MediaPickerState
    @State private var importTask: Task<Void, Never>?
    #if canImport(PhotosUI)
    @State private var selection: PhotosPickerItem?
    #endif

    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
            if importTask != nil {
                MediaImportProgress(extracting: picker.action == .soundtrack) {
                    importTask?.cancel()
                }
            }
        }
        .fileImporter(isPresented: $picker.files, allowedContentTypes: picker.action.types) { result in
            switch result {
            case .success(let url):
                start { try await importFile(url, action: picker.action) }
            case .failure(let error):
                store.lastMediaImportError = error.localizedDescription
            }
        }
        #if canImport(PhotosUI)
        .photosPicker(isPresented: $picker.photos, selection: $selection,
                      matching: .videos, preferredItemEncoding: .current)
        .onChange(of: selection) { _, item in
            guard let item else { return }
            selection = nil
            let action = picker.action
            start {
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                    throw ProjectStorageError.invalidSourceFile("無法從照片圖庫載入影片，請確認影片已下載。")
                }
                defer { withExtendedLifetime(movie) {} }
                try await importFile(movie.file.url, action: action)
            }
        }
        #endif
        .onDisappear { importTask?.cancel() }
    }

    private func importFile(_ url: URL, action: MediaImportAction) async throws {
        try Task.checkCancellation()
        try await store.importMedia(from: url, kind: action.kind, extractAudio: action == .soundtrack)
    }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        guard importTask == nil else { return }
        store.pause()
        store.lastMediaImportError = nil
        importTask = Task { @MainActor in
            defer { importTask = nil }
            do {
                try await operation()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { store.lastMediaImportError = error.localizedDescription }
            }
        }
    }
}

@MainActor
private struct MediaImportProgress: View {
    let extracting: Bool
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.38).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                Text(extracting ? "正在從影片提取音訊…" : "正在匯入素材…")
                    .font(.subheadline.weight(.medium))
                Button("取消", role: .cancel, action: cancel).buttonStyle(.bordered)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
        }
    }
}

#endif
