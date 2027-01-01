import Foundation
import EditorCore
import PresetArchive

#if canImport(SwiftUI)
import SwiftUI

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

private struct RIFERecommendationCard: View {
    let policy: RIFEPolicy
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("裝置推薦", systemImage: "cpu").font(.headline).foregroundStyle(Studio.accent)
            Text(policy.constrained ? "低耗電或高溫狀態，預覽優先節省資源。" : "依裝置記憶體與 GPU 能力估算。")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("即時預覽", value: policy.ranking(for: .preview).first?.displayName ?? "—")
            LabeledContent("最終匯出", value: policy.ranking(for: .export).first?.displayName ?? "—")
            Text("可在影片圖層的「變速」中分別指定模型。").font(.caption).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(14)
        .background(Studio.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// 專案大廳：顯示持久化專案、真實 `sample-presets.json` 範本預設與真實 RIFE 模型管理（含狀態刷新與刪除）。
public struct ProjectLobbyView: View {
    @Bindable private var store: EditorStore

    @AppStorage(VideoAcceleration.key) private var acceleration = VideoAcceleration.automatic.rawValue
    @AppStorage(VideoAcceleration.monitorKey) private var monitor = false
    @AppStorage(VideoAcceleration.prefetchKey) private var readAhead = true

    private var performanceSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("影片與效能", systemImage: "speedometer").font(.headline)
            Picker("影片編解碼", selection: $acceleration) {
                ForEach(VideoAcceleration.allCases, id: \.rawValue) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }.pickerStyle(.segmented)
            Text("適用於 H.264 與 HEVC。裝置或格式不支援指定模式時改由系統處理。軟體編解碼可能增加耗電與發熱。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("播放時預讀下一幀", isOn: $readAhead)
            Toggle("顯示效能監視器", isOn: $monitor)
            Text("顯示播放 FPS、GPU 耗時、記憶體及編解碼狀態。系統自動模式無法確認實際引擎。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding().background(.white.opacity(0.06),in: RoundedRectangle(cornerRadius: 12)).padding()
    }

    enum LobbySection: String, CaseIterable, Identifiable {
        case projects = "全部專案"
        case presets = "範本預設"
        case models = "RIFE 模型"

        var id: String { rawValue }
    }

    private struct PendingBuiltinPreset: Identifiable {
        let manifest: ArchiveManifest
        let payload: PresetPayload
        var id: UUID { manifest.id }
    }

    @State private var activeSection: LobbySection = .projects
    @State private var showingNewProjectSheet: Bool = false
    @State private var showingModelSheet: Bool = false
    @State private var showingFileImporter: Bool = false
    @State private var pendingPresetToApply: PendingBuiltinPreset? = nil

    @State private var newProjectName: String = ""
    @State private var newProjectWidth: Int = 1080
    @State private var newProjectHeight: Int = 1920
    @State private var newProjectAspectLocked: Bool = false
    @State private var newProjectFPS: Double = 60.0

    public init(store: EditorStore) {
        self.store = store
    }

    private var importSheetBinding: Binding<Bool> {
        Binding(
            get: { store.pendingImportReport != nil },
            set: { presented in
                if !presented {
                    store.clearPendingImport()
                }
            }
        )
    }

    private var importErrorBinding: Binding<Bool> {
        Binding(
            get: { store.pendingImportError != nil },
            set: { presented in
                if !presented {
                    store.pendingImportError = nil
                }
            }
        )
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("分類", selection: $activeSection) {
                    ForEach(LobbySection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                ScrollView {
                    switch activeSection {
                    case .projects:
                        projectGridContent
                    case .presets:
                        presetLibraryContent
                    case .models:
                        rifeModelManagementContent
                    }
                }
            }
            .background(Studio.base)
            .navigationTitle("MotionFX")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showingFileImporter = true
                    } label: {
                        Label("匯入 ZIP", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        showingModelSheet = true
                    } label: {
                        Label("設定", systemImage: "gearshape")
                    }

                    Button {
                        newProjectName = ""
                        showingNewProjectSheet = true
                    } label: {
                        Label("新增專案", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .task {
                await store.bootstrap()
            }
            .sheet(isPresented: $showingNewProjectSheet) {
                newProjectSheet
            }
            .sheet(isPresented: $showingModelSheet) {
                NavigationStack {
                    ScrollView {
                        performanceSettings
                        Text("RIFE 模型管理").font(.headline).frame(maxWidth: .infinity,alignment: .leading).padding(.horizontal)
                        rifeModelManagementContent
                    }
                    .background(Studio.base)
                    .navigationTitle("設定")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showingModelSheet = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: importSheetBinding) {
                if let report = store.pendingImportReport {
                    zipImportConfirmSheet(report: report)
                }
            }
            .sheet(item: $pendingPresetToApply) { preset in
                PresetApplyTargetSheet(
                    store: store,
                    manifest: preset.manifest,
                    payload: preset.payload
                ) {
                    pendingPresetToApply = nil
                }
            }
            .alert("匯入 ZIP 驗證失敗", isPresented: importErrorBinding) {
                Button("確定", role: .cancel) {
                    store.pendingImportError = nil
                }
            } message: {
                Text(store.pendingImportError ?? "未知錯誤")
            }
            #if canImport(UniformTypeIdentifiers)
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: Self.supportedImportTypes,
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    store.stageZipImport(url: url)
                }
            }
            #endif
        }
    }

    #if canImport(UniformTypeIdentifiers)
    private static var supportedImportTypes: [UTType] {
        var types: [UTType] = [.zip]
        if let preset = UTType("com.motionfx.preset-zip") {
            types.append(preset)
        }
        if let project = UTType("com.motionfx.project-zip") {
            types.append(project)
        }
        return types
    }
    #endif

    // MARK: - Project Grid

    @ViewBuilder
    private var projectGridContent: some View {
        if store.projects.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "film.stack")
                    .font(.system(size: 42))
                    .foregroundStyle(Color.secondary)
                Text("尚無本地專案")
                    .font(Studio.title)
                    .foregroundStyle(Color.white)
                Text("建立一個新專案，或從「範本預設」一鍵套用內建特效組。")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                Button {
                    newProjectName = ""
                    showingNewProjectSheet = true
                } label: {
                    Label("建立新專案", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
            .padding(24)
        } else {
            let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 16)]

            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(store.projects) { project in
                    projectCard(project)
                }
            }
            .padding(16)
        }
    }

    private func projectCard(_ project: Project) -> some View {
        let comp = project.compositions.first ?? Composition()
        let ratioLabel = CanvasAspectRatio.displayRatioLabel(width: comp.width, height: comp.height)
        let previewFrame = projectPreviewSize(width: comp.width, height: comp.height)

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                store.openProject(project)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous)
                        .fill(Studio.control)
                        .frame(height: 152)

                    RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                        .stroke(Studio.strong, lineWidth: 1)
                        .frame(width: previewFrame.width, height: previewFrame.height)
                        .overlay {
                            VStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color.white.opacity(0.85))
                                Text(ratioLabel)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(Studio.accent.opacity(0.9))
                            }
                        }
                }
            }
            .buttonStyle(.plain)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name)
                        .font(Studio.title)
                        .foregroundStyle(Color.white)
                        .lineLimit(1)

                    Text("\(resolutionTag(comp)) · \(Int(comp.fps))fps · \(project.updatedAt.formatted(date: .numeric, time: .omitted))")
                        .font(Studio.number)
                        .foregroundStyle(Studio.secondary)
                }
                Spacer()
                Menu {
                    Button {
                        store.openProject(project)
                    } label: {
                        Label("開啟編輯", systemImage: "slider.horizontal.3")
                    }
                    Button {
                        store.duplicateProject(project)
                    } label: {
                        Label("複製專案", systemImage: "plus.square.on.square")
                    }
                    Divider()
                    Button(role: .destructive) {
                        store.deleteProject(id: project.id)
                    } label: {
                        Label("刪除", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .foregroundStyle(Color.secondary)
                        .frame(width: 28, height: 28)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        )
    }

    // MARK: - Preset Library (Real sample-presets.json)

    private var presetLibraryContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("內建與匯入的預設包（sample-presets.json / .mfxpreset.zip）")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)

            if store.builtinPresets.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Color.orange)
                    Text("目前 Bundle 中未載入到內建 sample-presets.json。")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
            } else {
                ForEach(Array(store.builtinPresets.enumerated()), id: \.element.manifest.id) { _, item in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "shippingbox.fill")
                                .font(.title2)
                                .foregroundStyle(Studio.accent)
                                .frame(width: 44, height: 44)
                                .background(Studio.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.manifest.name)
                                    .font(Studio.title)
                                    .foregroundStyle(Color.white)
                                Text(item.manifest.description)
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(2)
                                Text("\(item.payload.effects.count) 個特效 · \(item.manifest.tags.prefix(3).joined(separator: " / "))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Studio.accent.opacity(0.85))
                            }

                            Spacer(minLength: 8)
                        }

                        HStack(spacing: 10) {
                            Button {
                                store.createProject(
                                    name: item.manifest.name,
                                    width: 1080,
                                    height: 1920,
                                    fps: 60.0
                                )
                                store.applyBuiltinPreset(
                                    payload: item.payload,
                                    name: item.manifest.name,
                                    createNewAdjustmentLayer: true
                                )
                            } label: {
                                Label("以此新建", systemImage: "plus.rectangle.on.rectangle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                pendingPresetToApply = PendingBuiltinPreset(
                                    manifest: item.manifest,
                                    payload: item.payload
                                )
                            } label: {
                                Label("套用", systemImage: "wand.and.stars")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(14)
                    .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
                    .overlay(
                        RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
                }
            }

            Button {
                showingFileImporter = true
            } label: {
                Label("從「檔案」匯入 .mfxpreset.zip", systemImage: "folder.badge.plus")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
        }
        .padding(16)
    }

    // MARK: - Real RIFE Model Management

    private var rifeModelManagementContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            RIFERecommendationCard(policy: store.rifePolicy)
            ForEach(store.rifeModels) { model in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.displayName)
                                .font(Studio.title)
                                .foregroundStyle(Color.white)
                            Text(model.description)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        if model.isDownloaded {
                            HStack(spacing: 8) {
                                Label("已安裝", systemImage: "checkmark.seal.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.green)
                                Button(role: .destructive) {
                                    store.deleteRIFEModel(id: model.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .accessibilityLabel("刪除 \(model.displayName)")
                            }
                        } else if model.isDownloading {
                            HStack(spacing: 6) {
                                if model.isVerifying {
                                    Text("校驗安裝中…")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Studio.accent)
                                } else if model.downloadedBytes <= 0 && model.downloadProgress < 0.01 {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(Studio.accent)
                                    Text("連線中…")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Studio.accent)
                                } else {
                                    Text("\(Int((model.downloadProgress * 100).rounded()))%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(Studio.accent)
                                }
                                Button("取消", role: .cancel) {
                                    store.cancelRIFEModelDownload(id: model.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        } else {
                            Button(model.errorMessage != nil ? "重試下載 \(model.sizeLabel)" : "下載 \(model.sizeLabel)") {
                                store.downloadRIFEModel(id: model.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    if model.isDownloading {
                        if model.isVerifying || model.downloadedBytes > 0 || model.downloadProgress >= 0.01 {
                            VStack(alignment: .leading, spacing: 4) {
                                ProgressView(value: model.downloadProgress)
                                    .tint(Studio.accent)
                                if !model.isVerifying && model.downloadedBytes > 0 {
                                    Text("\(EditorStore.formatByteCount(model.downloadedBytes)) / \(EditorStore.formatByteCount(max(model.totalBytes, model.downloadedBytes)))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                        } else {
                            ProgressView()
                                .tint(Studio.accent)
                        }
                    }

                    if let errorMessage = model.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.red)
                    }

                    HStack {
                        Text(model.isDownloaded ? "實際佔用：\(model.sizeLabel)" : "預估大小：\(model.sizeLabel)")
                        Spacer()
                        Text("SHA-256: \(model.sha256Short)")
                    }
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.secondary)
                }
                .padding(14)
                .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
            }

            Divider().padding(.vertical, 4)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("RIFE 預烘焙快取")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                    Text("目前佔用 \(store.prebakeCacheSizeFormatted)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Button(role: .destructive) {
                    store.clearPrebakeCache()
                } label: {
                    Label("清除快取", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(store.prebakeCacheSizeBytes <= 0)
            }
            .padding(14)
            .overlay(alignment: .bottom) { Divider().overlay(Studio.subtle) }
        }
        .padding(16)
        .task {
            await store.refreshRIFEModelStatuses()
            await store.refreshPrebakeCacheSize()
        }
    }

    // MARK: - New Project Sheet

    private var newProjectSheet: some View {
        NavigationStack {
            Form {
                Section("基本資訊") {
                    TextField("專案名稱", text: $newProjectName)
                }

                CanvasSizeEditorSection(
                    width: $newProjectWidth,
                    height: $newProjectHeight,
                    aspectLocked: $newProjectAspectLocked
                )

                Section("幀率") {
                    Picker("幀率", selection: $newProjectFPS) {
                        Text("24 fps").tag(24.0)
                        Text("30 fps").tag(30.0)
                        Text("60 fps").tag(60.0)
                        Text("120 fps").tag(120.0)
                    }
                }
            }
            .navigationTitle("新增專案")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingNewProjectSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("建立") {
                        store.createProject(
                            name: newProjectName,
                            width: CanvasDimensionLimits.sanitized(newProjectWidth),
                            height: CanvasDimensionLimits.sanitized(newProjectHeight),
                            fps: newProjectFPS
                        )
                        showingNewProjectSheet = false
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - ZIP Import Confirmation Sheet

    private func zipImportConfirmSheet(report: ArchiveValidationReport) -> some View {
        let manifest = report.manifest
        let isPreset = manifest.packageType == .preset

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Image(systemName: isPreset ? "wand.and.stars" : "doc.zipper")
                            .font(.largeTitle)
                            .foregroundStyle(Studio.accent)
                            .frame(width: 64, height: 64)
                            .background(Studio.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(manifest.name)
                                .font(.title3.weight(.bold))
                            Text("作者：\(manifest.author.isEmpty ? "未知創作者" : manifest.author)")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                            Text(isPreset ? "預設包 (.mfxpreset.zip)" : "完整專案 (.mfxproj.zip)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Studio.accent)
                        }
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundStyle(Color.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("SHA-256 完整性驗證通過")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.green)
                            Text("已檢查 \(report.extractedFileCount) 個檔案（\(formatBytes(report.totalUncompressedBytes))），無 Zip Slip 或竄改。")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))

                    HStack(spacing: 12) {
                        summaryMetric(title: "特效數", value: "\(store.pendingImportEffectCount)")
                        summaryMetric(title: "格式版本", value: "v\(manifest.schemaVersion)")
                        summaryMetric(title: "檔案數", value: "\(report.extractedFileCount)")
                    }

                    if !manifest.description.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("說明")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.secondary)
                            Text(manifest.description)
                                .font(.body)
                        }
                    }

                    if !report.warnings.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("相容性與模組提示", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.orange)

                            ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, warning in
                                Text(warningDescription(warning))
                                    .font(.caption)
                                    .foregroundStyle(Color.primary)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("確認匯入 ZIP")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { store.clearPendingImport() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isPreset ? "套用預設" : "開啟專案") {
                        store.confirmZipImport()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func summaryMetric(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.monospacedDigit())
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))
    }

    private func warningDescription(_ warning: ArchiveWarning) -> String {
        switch warning {
        case .optionalModuleMissing(let module):
            return "缺漏可選模組（\(module)）：可稍後於「設定 > RIFE 模型管理」下載。"
        case .unknownEffectPreserved(let effectID):
            return "未知特效已保留（\(effectID)）：重新匯出時不會遺失參數。"
        case .missingAsset(let path):
            return "缺少外部素材檔案：\(path)。"
        }
    }

    private func projectPreviewSize(width: Int, height: Int) -> CGSize {
        let maxW: CGFloat = 156
        let maxH: CGFloat = 114
        let ratio = Swift.max(CGFloat(Swift.max(width, 1)) / CGFloat(Swift.max(height, 1)), 0.05)
        if ratio >= maxW / maxH {
            return CGSize(width: maxW, height: Swift.max(28, maxW / ratio))
        }
        return CGSize(width: Swift.max(28, maxH * ratio), height: maxH)
    }

    private func resolutionTag(_ comp: Composition) -> String {
        return "\(comp.width)×\(comp.height)"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

@MainActor
private struct PresetApplyTargetSheet: View {
    let store: EditorStore
    let manifest: ArchiveManifest
    let payload: PresetPayload
    let onDismiss: () -> Void

    @State private var selectedProjectID: UUID?
    @State private var selectedLayerID: UUID?

    private var selectedProject: Project? {
        guard let selectedProjectID else { return nil }
        return store.projects.first(where: { $0.id == selectedProjectID })
    }

    private var selectedComposition: Composition? {
        guard let project = selectedProject else { return nil }
        return project.compositions.first(where: { $0.id == project.activeCompositionID })
            ?? project.compositions.first
    }

    private var selectableLayers: [Layer] {
        selectedComposition?.layers.filter { $0.type != .audio } ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("範本資訊") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(manifest.name)
                            .font(.headline)
                            .foregroundStyle(Color.white)
                        if !manifest.description.isEmpty {
                            Text(manifest.description)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Text("\(payload.effects.count) 個特效")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Studio.accent)
                    }
                    .padding(.vertical, 2)
                }

                Section("目標專案") {
                    if store.projects.isEmpty {
                        Text("尚無專案，確認後將自動建立新專案並套用。")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    } else {
                        ForEach(store.projects) { project in
                            let comp = project.compositions.first(where: { $0.id == project.activeCompositionID })
                                ?? project.compositions.first
                            let isChosen = (selectedProjectID == project.id)
                            Button {
                                selectedProjectID = project.id
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isChosen ? Studio.accent : Color.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(Color.white)
                                        if let comp {
                                            Text("\(comp.width)×\(comp.height) · \(comp.layers.count) 個圖層")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(Color.secondary)
                                        }
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if selectedProject != nil {
                    Section("目標圖層（依時間軸由上而下）") {
                        let isNewAdjustment = (selectedLayerID == nil)
                        Button {
                            selectedLayerID = nil
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isNewAdjustment ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isNewAdjustment ? Studio.accent : Color.secondary)
                                Image(systemName: "plus.square.on.square")
                                    .foregroundStyle(Studio.accent)
                                    .frame(width: 18)
                                Text("新增調整圖層（置頂套用）")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.white)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if selectableLayers.isEmpty {
                            Text("此專案尚無畫面圖層，將建立置頂調整圖層套用特效。")
                                .font(.caption2)
                                .foregroundStyle(Color.secondary)
                        } else {
                            ForEach(selectableLayers) { layer in
                                let isChosen = (selectedLayerID == layer.id)
                                Button {
                                    selectedLayerID = layer.id
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isChosen ? Studio.accent : Color.secondary)
                                        Image(systemName: layerIcon(layer.type))
                                            .foregroundStyle(isChosen ? Studio.accent : Color.secondary)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(layer.name)
                                                .font(.subheadline)
                                                .foregroundStyle(Color.white)
                                                .lineLimit(1)
                                            Text("目前 \(layer.effects.count) 個特效")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(Color.secondary)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("選擇套用目標")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onDismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("確認套用") {
                        confirmApply()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .onAppear {
                let initialProjectID = store.projects.first(where: { $0.id == store.project.id })?.id
                    ?? store.projects.first?.id
                selectedProjectID = initialProjectID
                if let initialProjectID,
                   initialProjectID == store.project.id,
                   let currentLayer = store.selectedLayer,
                   currentLayer.type != .audio {
                    selectedLayerID = currentLayer.id
                } else {
                    selectedLayerID = defaultLayerID(forProjectID: initialProjectID)
                }
            }
            .onChange(of: selectedProjectID) { _, newProjectID in
                selectedLayerID = defaultLayerID(forProjectID: newProjectID)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func defaultLayerID(forProjectID projectID: UUID?) -> UUID? {
        guard let projectID,
              let project = store.projects.first(where: { $0.id == projectID }),
              let comp = project.compositions.first(where: { $0.id == project.activeCompositionID }) ?? project.compositions.first else {
            return nil
        }
        return comp.layers.first(where: { $0.type != .audio })?.id
    }

    private func confirmApply() {
        if store.projects.isEmpty {
            store.createProject(name: manifest.name, width: 1080, height: 1920, fps: 60.0)
            store.applyBuiltinPreset(
                payload: payload,
                name: manifest.name,
                createNewAdjustmentLayer: true
            )
        } else {
            store.applyBuiltinPreset(
                payload: payload,
                name: manifest.name,
                toProjectID: selectedProjectID,
                targetLayerID: selectedLayerID,
                createNewAdjustmentLayer: (selectedLayerID == nil)
            )
        }
        onDismiss()
    }

    private func layerIcon(_ type: LayerType) -> String {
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
#endif
