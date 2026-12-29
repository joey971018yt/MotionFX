import Foundation
import CurveMath
import EditorCore
import EffectRegistry
import PresetArchive

#if canImport(SwiftUI)
import SwiftUI

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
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
    @State private var exportedPresetData: Data?
    @State private var exportedPresetURL: URL?
    @State private var exportPresetError: String?

    @State private var showingMediaImporter: Bool = false
    @State private var mediaImportKind: AssetKind = .video
    @State private var showingNewTextSheet: Bool = false
    @State private var newTextContent: String = "MotionFX 標題"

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
                Color(red: 0.04, green: 0.045, blue: 0.06)
                    .ignoresSafeArea()

                if isCompactHeight {
                    iPhoneLandscapeLayout
                } else if isWidePad {
                    iPadWideLayout(isNarrowToolbar: false)
                } else if horizontalSizeClass == .regular {
                    iPadNarrowLayout
                } else {
                    iPhonePortraitLayout
                }

                keyboardShortcutLayer
            }
        }
        .sheet(item: $store.activeSheet) { sheet in
            activeSheetView(for: sheet)
        }
        .sheet(isPresented: $showNarrowInspectorDrawer) {
            NavigationStack {
                InspectorPanelView(store: store)
                    .navigationTitle("屬性與特效")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showNarrowInspectorDrawer = false }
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
        #if canImport(UniformTypeIdentifiers)
        .fileImporter(
            isPresented: $showingMediaImporter,
            allowedContentTypes: Self.allowedContentTypes(for: mediaImportKind),
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                if mediaImportKind == .lut {
                    store.importLUT(from: url)
                } else {
                    store.importMedia(from: url, kind: mediaImportKind)
                }
            case .failure(let error):
                store.lastMediaImportError = error.localizedDescription
            }
        }
        #endif
        .onChange(of: store.selectedLayerID) { _, _ in
            exportedPresetData = nil
            exportedPresetURL = nil
            exportPresetError = nil
        }
    }

    #if canImport(UniformTypeIdentifiers)
    private static func allowedContentTypes(for kind: AssetKind) -> [UTType] {
        switch kind {
        case .video:
            return [.movie, .mpeg4Movie, .quickTimeMovie]
        case .image:
            return [.image]
        case .audio:
            return [.audio]
        case .lut:
            var types: [UTType] = [.data, .plainText]
            if let cube = UTType(filenameExtension: "cube") {
                types.insert(cube, at: 0)
            }
            return types
        case .font:
            return [.font]
        }
    }
    #endif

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
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.75))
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
                        .frame(width: 30, height: 30)
                }
                .disabled(!store.canUndo)
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Button {
                    store.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(width: 30, height: 30)
                }
                .disabled(!store.canRedo)
                .buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())

                Menu {
                    addMediaAndLayerMenuItems
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 30, height: 30)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("匯入素材或新增圖層")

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
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                } else {
                    Button {
                        store.activeSheet = .canvasSettings
                    } label: {
                        Label("\(store.activeComposition.width)×\(store.activeComposition.height)", systemImage: "aspectratio")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Menu {
                        previewScaleMenuItems
                    } label: {
                        Text(previewScaleLabel(store.previewScale))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    Button {
                        if let layer = store.selectedLayer {
                            store.updateMotionBlur(layerID: layer.id, enabled: !layer.isMotionBlurEnabled)
                        }
                    } label: {
                        Text("MB")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(store.selectedLayer?.isMotionBlurEnabled == true ? Color.cyan : Color.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.upscalerConfig.splitCompareEnabled.toggle()
                    } label: {
                        Label("對比", systemImage: "rectangle.split.2x1")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(store.upscalerConfig.splitCompareEnabled ? Color.cyan : Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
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
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }

                Button {
                    store.activeSheet = .export
                } label: {
                    Text("匯出")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.cyan, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, max(12, windowControlsLeadingInset))
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.28))
    }

    @ViewBuilder
    private var addMediaAndLayerMenuItems: some View {
        Section("匯入素材") {
            Button {
                mediaImportKind = .video
                showingMediaImporter = true
            } label: {
                Label("匯入影片", systemImage: "film")
            }
            Button {
                mediaImportKind = .image
                showingMediaImporter = true
            } label: {
                Label("匯入圖片", systemImage: "photo")
            }
            Button {
                mediaImportKind = .audio
                showingMediaImporter = true
            } label: {
                Label("匯入音訊（自動分析波形與節拍）", systemImage: "waveform")
            }
            Button {
                mediaImportKind = .lut
                showingMediaImporter = true
            } label: {
                Label("匯入 .cube LUT", systemImage: "camera.filters")
            }
        }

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
                    .background(Color.cyan.opacity(0.25), in: Circle())
                    .overlay(Circle().stroke(Color.cyan.opacity(0.65), lineWidth: 1))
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

            Text("\(store.currentTimecodeFormatted) / \(store.durationTimecodeFormatted)")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(Color.white.opacity(0.88))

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
            .accessibilityLabel("分割選取圖層")
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
    }

    // MARK: - Adaptive Layouts

    private var iPhonePortraitLayout: some View {
        VStack(spacing: 0) {
            topToolbar(isNarrow: true)

            MetalCanvasView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            transportBar

            TimelineView(store: store)
                .frame(height: 210)
                .background(Color(red: 0.06, green: 0.065, blue: 0.085))

            HStack(spacing: 0) {
                bottomToolButton(title: "屬性", icon: "slider.horizontal.3") {
                    store.inspectorTab = .properties
                    showNarrowInspectorDrawer = true
                }
                bottomToolButton(title: "曲線", icon: "point.topleft.down.to.point.bottomright.curvepath") {
                    store.activeSheet = .graphEditor
                }
                bottomToolButton(title: "變速", icon: "speedometer") {
                    store.activeSheet = .velocityEditor
                }
                bottomToolButton(title: "特效", icon: "sparkles") {
                    store.inspectorTab = .effects
                    store.activeSheet = .effectPicker
                }
                bottomToolButton(title: "超分", icon: "arrow.up.left.and.arrow.down.right") {
                    store.inspectorTab = .upscaler
                    showNarrowInspectorDrawer = true
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }

    private var iPhoneLandscapeLayout: some View {
        ZStack(alignment: .bottom) {
            MetalCanvasView(store: store)
                .ignoresSafeArea()

            VStack {
                topToolbar(isNarrow: true)
                Spacer()
            }

            VStack(spacing: 8) {
                if showLandscapeTimeline {
                    TimelineView(store: store)
                        .frame(height: 120)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                            .foregroundStyle(store.upscalerConfig.splitCompareEnabled ? Color.cyan : Color.white)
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
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.75))
                .padding(.bottom, 12)
            }
        }
    }

    private func iPadWideLayout(isNarrowToolbar: Bool) -> some View {
        VStack(spacing: 0) {
            topToolbar(isNarrow: isNarrowToolbar)

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    MetalCanvasView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    transportBar
                }

                Divider().overlay(Color.white.opacity(0.08))

                InspectorPanelView(store: store)
                    .frame(width: 320)
                    .background(Color(red: 0.065, green: 0.07, blue: 0.09))
            }

            Divider().overlay(Color.white.opacity(0.08))

            TimelineView(store: store)
                .frame(height: 240)
                .background(Color(red: 0.055, green: 0.06, blue: 0.078))
        }
    }

    private var iPadNarrowLayout: some View {
        VStack(spacing: 0) {
            topToolbar(isNarrow: true)

            Divider().overlay(Color.white.opacity(0.08))

            MetalCanvasView(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 0) {
                transportBar
                Button {
                    showNarrowInspectorDrawer = true
                } label: {
                    Label("面板", systemImage: "sidebar.right")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 12)
            }

            Divider().overlay(Color.white.opacity(0.08))

            TimelineView(store: store)
                .frame(height: 230)
                .background(Color(red: 0.055, green: 0.06, blue: 0.078))
        }
    }

    private func bottomToolButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.caption2)
            }
            .foregroundStyle(Color.white.opacity(0.9))
            .frame(maxWidth: .infinity)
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
        case .graphEditor:
            NavigationStack {
                GraphEditorView(store: store)
                    .navigationTitle("曲線編輯器")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { store.activeSheet = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])

        case .velocityEditor:
            NavigationStack {
                VelocityEditorView(store: store)
                    .navigationTitle("曲線變速")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { store.activeSheet = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])

        case .effectPicker:
            NavigationStack {
                InspectorPanelView(store: store)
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
            exportSheetView

        case .sharePresetZip:
            sharePresetZipSheetView

        case .canvasSettings:
            CanvasSettingsSheetView(store: store)
        }
    }

    private var exportSheetView: some View {
        let comp = store.activeComposition
        return NavigationStack {
            Form {
                Section("輸出規格") {
                    LabeledContent("解析度", value: "\(comp.width) × \(comp.height)")
                    LabeledContent("比例", value: CanvasAspectRatio.displayRatioLabel(width: comp.width, height: comp.height))
                    LabeledContent("幀率", value: "\(Int(comp.fps)) fps")
                    LabeledContent("編碼", value: store.project.globalExportSettings.codec.rawValue.uppercased())
                    LabeledContent("超分引擎", value: store.upscalerConfig.engine.rawValue)
                    Button {
                        store.activeSheet = .canvasSettings
                    } label: {
                        Label("調整畫布尺寸與比例…", systemImage: "aspectratio")
                    }
                }

                if store.isExporting {
                    Section("匯出進度") {
                        ProgressView(value: store.exportProgress)
                            .tint(Color.cyan)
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
                            store.startExport()
                        } label: {
                            Label(
                                store.lastExportedVideoURL == nil ? "開始匯出影片" : "重新匯出影片",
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
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var sharePresetZipSheetView: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "shippingbox.circle.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(Color.cyan)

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
    @State private var aspectLocked: Bool = false
    @State private var scaleMatchingSolids: Bool = true

    init(store: EditorStore) {
        self.store = store
        let comp = store.activeComposition
        self._width = State(initialValue: CanvasDimensionLimits.sanitized(comp.width))
        self._height = State(initialValue: CanvasDimensionLimits.sanitized(comp.height))
        self._fps = State(initialValue: comp.fps)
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
                        store.updateActiveCompositionCanvas(
                            width: width,
                            height: height,
                            fps: fps,
                            scaleMatchingSolids: scaleMatchingSolids
                        )
                        store.activeSheet = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .presentationDetents([.large])
    }
}
#endif
