import Foundation
import EditorCore
import PresetArchive

#if canImport(SwiftUI)
import SwiftUI

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// 專案大廳：採用原生 NavigationStack + Toolbar（自動避開 iPadOS 26 視窗左上角紅綠燈）。
public struct ProjectLobbyView: View {
    @Bindable private var store: EditorStore

    enum LobbySection: String, CaseIterable, Identifiable {
        case projects = "全部專案"
        case presets = "範本預設"
        case models = "RIFE 模型"

        var id: String { rawValue }
    }

    @State private var activeSection: LobbySection = .projects
    @State private var showingNewProjectSheet: Bool = false
    @State private var showingModelSheet: Bool = false
    @State private var showingFileImporter: Bool = false

    @State private var newProjectName: String = ""
    @State private var newProjectAspect: AspectPreset = .portrait9x16
    @State private var newProjectFPS: Double = 60.0

    enum AspectPreset: String, CaseIterable, Identifiable {
        case portrait9x16 = "9:16 豎版"
        case square1x1 = "1:1 正方"
        case landscape16x9 = "16:9 橫版"

        var id: String { rawValue }

        var dimensions: (width: Int, height: Int) {
            switch self {
            case .portrait9x16: return (1080, 1920)
            case .square1x1: return (1080, 1080)
            case .landscape16x9: return (1920, 1080)
            }
        }
    }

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
            .background(Color(red: 0.05, green: 0.055, blue: 0.07))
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
            .sheet(isPresented: $showingNewProjectSheet) {
                newProjectSheet
            }
            .sheet(isPresented: $showingModelSheet) {
                NavigationStack {
                    ScrollView {
                        rifeModelManagementContent
                    }
                    .background(Color(red: 0.05, green: 0.055, blue: 0.07))
                    .navigationTitle("RIFE 模型管理")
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

    private var projectGridContent: some View {
        let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 16)]

        return LazyVGrid(columns: columns, spacing: 16) {
            ForEach(store.projects) { project in
                projectCard(project)
            }
        }
        .padding(16)
    }

    private func projectCard(_ project: Project) -> some View {
        let comp = project.compositions.first ?? Composition()
        let isPortrait = comp.height > comp.width
        let isSquare = comp.height == comp.width
        let ratioLabel = isSquare ? "1:1" : (isPortrait ? "9:16" : "16:9")

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                store.openProject(project)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.11, green: 0.16, blue: 0.28),
                                    Color(red: 0.06, green: 0.08, blue: 0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(height: 152)

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.cyan.opacity(0.45), lineWidth: 1.2)
                        .frame(
                            width: isPortrait ? 64 : (isSquare ? 96 : 148),
                            height: isPortrait ? 114 : (isSquare ? 96 : 84)
                        )
                        .overlay {
                            VStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.title3)
                                    .foregroundStyle(.white.opacity(0.85))
                                Text(ratioLabel)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(.cyan.opacity(0.9))
                            }
                        }
                }
            }
            .buttonStyle(.plain)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.name)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text("\(resolutionTag(comp)) · \(Int(comp.fps))fps · \(Int(comp.duration.seconds.rounded()))s")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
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
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        )
    }

    // MARK: - Preset Library Preview

    private var presetLibraryContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("內建與匯入的預設包（.mfxpreset.zip）")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ForEach(
                [
                    ("Impact X-Shake", "OmarFX 風格多頻震動 + 動態拼貼", "fx.multi_octave_shake"),
                    ("BlurMoCurves Pull-In", "推進拉遠動態曲線模糊轉場", "fx.motion_curve_blur"),
                    ("4K CC AMV Grade", "高對比微銳化 + 物理深度發光", "fx.deep_bloom")
                ],
                id: \.0
            ) { item in
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox.fill")
                        .font(.title2)
                        .foregroundStyle(.cyan)
                        .frame(width: 44, height: 44)
                        .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.0)
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(item.1)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("套用") {
                        if let firstProject = store.projects.first {
                            store.openProject(firstProject)
                            store.addEffect(effectID: item.2)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(14)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

    // MARK: - RIFE Model Management

    private var rifeModelManagementContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(store.rifeModels) { model in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.displayName)
                                .font(.headline)
                                .foregroundStyle(.white)
                            Text(model.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.isDownloaded {
                            Label("已驗證", systemImage: "checkmark.seal.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        } else if model.isDownloading {
                            Text("\(Int((model.downloadProgress * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.cyan)
                        } else {
                            Button("下載 \(model.sizeLabel)") {
                                store.downloadRIFEModel(id: model.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    if model.isDownloading {
                        ProgressView(value: model.downloadProgress)
                            .tint(.cyan)
                    }

                    HStack {
                        Text("大小：\(model.sizeLabel)")
                        Spacer()
                        Text("SHA-256: \(model.sha256Short)")
                    }
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            Divider().padding(.vertical, 4)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("RIFE 預烘焙快取")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(String(format: "目前佔用 %.2f GB", store.prebakeCacheSizeGB))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(role: .destructive) {
                    store.clearPrebakeCache()
                } label: {
                    Label("清除快取", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(store.prebakeCacheSizeGB <= 0.0)
            }
            .padding(14)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(16)
    }

    // MARK: - New Project Sheet

    private var newProjectSheet: some View {
        NavigationStack {
            Form {
                Section("基本資訊") {
                    TextField("專案名稱", text: $newProjectName)
                }

                Section("畫布規格") {
                    Picker("比例", selection: $newProjectAspect) {
                        ForEach(AspectPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset)
                        }
                    }
                    Picker("幀率", selection: $newProjectFPS) {
                        Text("24 fps").tag(24.0)
                        Text("30 fps").tag(30.0)
                        Text("60 fps").tag(60.0)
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
                        let dims = newProjectAspect.dimensions
                        store.createProject(
                            name: newProjectName,
                            width: dims.width,
                            height: dims.height,
                            fps: newProjectFPS
                        )
                        showingNewProjectSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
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
                            .foregroundStyle(.cyan)
                            .frame(width: 64, height: 64)
                            .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(manifest.name)
                                .font(.title3.weight(.bold))
                            Text("作者：\(manifest.author.isEmpty ? "未知創作者" : manifest.author)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(isPreset ? "預設包 (.mfxpreset.zip)" : "完整專案 (.mfxproj.zip)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.cyan)
                        }
                    }

                    // SHA-256 驗證綠勾卡片
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("SHA-256 完整性驗證通過")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                            Text("已檢查 \(report.extractedFileCount) 個檔案（\(formatBytes(report.totalUncompressedBytes))），無 Zip Slip 或竄改。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // 摘要數值
                    HStack(spacing: 12) {
                        summaryMetric(title: "特效數", value: "\(store.pendingImportEffectCount)")
                        summaryMetric(title: "格式版本", value: "v\(manifest.schemaVersion)")
                        summaryMetric(title: "檔案數", value: "\(report.extractedFileCount)")
                    }

                    if !manifest.description.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("說明")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(manifest.description)
                                .font(.body)
                        }
                    }

                    // 缺漏模組與未知特效提示
                    if !report.warnings.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("相容性與模組提示", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)

                            ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, warning in
                                Text(warningDescription(warning))
                                    .font(.caption)
                                    .foregroundStyle(.primary)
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
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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

    private func resolutionTag(_ comp: Composition) -> String {
        if comp.width >= 3840 || comp.height >= 3840 { return "4K" }
        if max(comp.width, comp.height) >= 1920 { return "1080p" }
        return "\(comp.width)×\(comp.height)"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
#endif
