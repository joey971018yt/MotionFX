import Foundation
import EditorCore
import EffectRegistry
import PresetArchive

#if canImport(SwiftUI)
import SwiftUI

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

    private static let wideBreakpoint: CGFloat = 900

    public init(store: EditorStore) {
        self.store = store
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompactHeight = verticalSizeClass == .compact
            let isWidePad = horizontalSizeClass == .regular && geo.size.width >= Self.wideBreakpoint && !isCompactHeight

            ZStack {
                Color(red: 0.04, green: 0.045, blue: 0.06)
                    .ignoresSafeArea()

                if isCompactHeight {
                    // iPhone 橫式全螢幕預覽模式（含 Pro Max regular-width / compact-height）
                    iPhoneLandscapeLayout
                } else if isWidePad {
                    // iPad 橫式 / 寬視窗（>= 900pt）三區專業工作區
                    iPadWideLayout(isNarrowToolbar: false)
                } else if horizontalSizeClass == .regular {
                    // iPad 分割視窗 / 窄視窗（< 900pt）摺疊面板
                    iPadNarrowLayout
                } else {
                    // iPhone 直式主編輯器
                    iPhonePortraitLayout
                }

                // iPad 外接鍵盤快捷鍵（隱形無障礙觸發層）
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
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.75))
                }
                .buttonStyle(.plain)

                if !isNarrow {
                    Text(store.project.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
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
                    Menu {
                        previewScaleMenuItems
                    } label: {
                        Text(previewScaleLabel(store.previewScale))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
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
                            .foregroundStyle(store.upscalerConfig.splitCompareEnabled ? .cyan : .white)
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
                        .foregroundStyle(.black)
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
                    .foregroundStyle(.white)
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
                .foregroundStyle(.white.opacity(0.88))

            Spacer()

            Button {
                store.addBeatMarkerAtPlayhead()
            } label: {
                Image(systemName: "flag.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red.opacity(0.9))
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
        .foregroundStyle(.white)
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

            // 拇指友善底部工具列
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
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Text(store.currentTimecodeFormatted)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white)

                    Button {
                        store.upscalerConfig.splitCompareEnabled.toggle()
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .foregroundStyle(store.upscalerConfig.splitCompareEnabled ? .cyan : .white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            showLandscapeTimeline.toggle()
                        }
                    } label: {
                        Image(systemName: showLandscapeTimeline ? "chevron.down" : "timeline.selection")
                            .foregroundStyle(.white)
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
                // 左中預覽畫布區
                VStack(spacing: 0) {
                    MetalCanvasView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    transportBar
                }

                Divider().overlay(Color.white.opacity(0.08))

                // 右側常駐 Inspector
                InspectorPanelView(store: store)
                    .frame(width: 320)
                    .background(Color(red: 0.065, green: 0.07, blue: 0.09))
            }

            Divider().overlay(Color.white.opacity(0.08))

            // 下方寬幅多軌時間軸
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
            .foregroundStyle(.white.opacity(0.9))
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
        }
    }

    private var exportSheetView: some View {
        let comp = store.activeComposition
        return NavigationStack {
            Form {
                Section("輸出規格") {
                    LabeledContent("解析度", value: "\(comp.width) × \(comp.height)")
                    LabeledContent("幀率", value: "\(Int(comp.fps)) fps")
                    LabeledContent("編碼", value: store.project.globalExportSettings.codec.rawValue.uppercased())
                    LabeledContent("超分引擎", value: store.upscalerConfig.engine.rawValue)
                }

                if store.isExporting || store.exportProgress > 0 {
                    Section("匯出進度") {
                        ProgressView(value: store.exportProgress)
                            .tint(.cyan)
                        Text(store.isExporting
                             ? "正在以 Metal 渲染 \(Int((store.exportProgress * 100).rounded()))%"
                             : "匯出完成！")
                        .font(.caption)
                        .foregroundStyle(store.isExporting ? Color.secondary : Color.green)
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
                            Label("開始匯出影片", systemImage: "film.stack")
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
        .presentationDetents([.medium])
    }

    private var sharePresetZipSheetView: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "shippingbox.circle.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(.cyan)

                Text("匯出為 .mfxpreset.zip")
                    .font(.title3.weight(.bold))

                if let layer = store.selectedLayer {
                    Text("將打包「\(layer.name)」的 \(layer.effects.count) 個特效與關鍵幀曲線，附帶 manifest.json 與 SHA-256 校驗碼。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let data = exportedPresetData {
                    Label("已成功產生預設包（\(data.count) bytes）", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)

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
                        .foregroundStyle(.red)
                }

                Button("立即打包預設 ZIP") {
                    do {
                        let data = try store.exportSelectedLayerPresetZip()
                        exportedPresetData = data
                        exportedPresetURL = writeTempPresetFile(data: data)
                        exportPresetError = nil
                    } catch {
                        exportedPresetData = nil
                        exportedPresetURL = nil
                        exportPresetError = error.localizedDescription
                    }
                }
                .buttonStyle(.bordered)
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

    private func writeTempPresetFile(data: Data) -> URL? {
        let name = (store.selectedLayer?.name ?? "MotionFXPreset")
            .replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name).mfxpreset.zip")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private func previewScaleLabel(_ scale: Double) -> String {
        if scale >= 0.9 { return "1/1" }
        if scale >= 0.4 { return "1/2" }
        return "1/4"
    }
}
#endif
