import Foundation
import CurveMath
import EditorCore
import EffectRegistry
import PresetArchive

#if canImport(Observation)
import Observation
#endif

public enum InspectorTab: String, CaseIterable, Sendable {
    case properties = "屬性"
    case effects = "特效"
    case curves = "曲線"
    case upscaler = "超分"
}

public enum ActiveEditorSheet: Identifiable, Sendable {
    case export
    case sharePresetZip
    case effectPicker
    case velocityEditor
    case graphEditor

    public var id: String {
        switch self {
        case .export: return "export"
        case .sharePresetZip: return "sharePresetZip"
        case .effectPicker: return "effectPicker"
        case .velocityEditor: return "velocityEditor"
        case .graphEditor: return "graphEditor"
        }
    }
}

public enum EditorStoreError: LocalizedError, Sendable {
    case noLayerSelected
    case unsupportedArchiveType(String)
    case missingStagedImport

    public var errorDescription: String? {
        switch self {
        case .noLayerSelected:
            return "請先在時間軸選取一個圖層再匯出預設。"
        case .unsupportedArchiveType(let ext):
            return "不支援的檔案格式（.\(ext)），請選擇 .mfxpreset.zip 或 .mfxproj.zip。"
        case .missingStagedImport:
            return "找不到待確認的匯入檔案。"
        }
    }
}

public struct RIFEModelItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let description: String
    public let sizeLabel: String
    public let sha256Short: String
    public var isDownloaded: Bool
    public var downloadProgress: Double
    public var isDownloading: Bool

    public init(
        id: String,
        displayName: String,
        description: String,
        sizeLabel: String,
        sha256Short: String,
        isDownloaded: Bool = false,
        downloadProgress: Double = 0,
        isDownloading: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.sizeLabel = sizeLabel
        self.sha256Short = sha256Short
        self.isDownloaded = isDownloaded
        self.downloadProgress = downloadProgress
        self.isDownloading = isDownloading
    }
}

#if canImport(Observation)
@MainActor
@Observable
public final class EditorStore {
    // MARK: - Core Shared Contract Properties

    public var document: EditorDocument {
        didSet { documentRevision &+= 1 }
    }

    public var project: Project {
        _ = documentRevision
        return document.project
    }

    public var activeComposition: Composition {
        _ = documentRevision
        if let activeID = document.project.activeCompositionID,
           let match = document.project.compositions.first(where: { $0.id == activeID }) {
            return match
        }
        return document.project.compositions.first ?? Composition()
    }

    public var playheadTime: RationalTime
    public var isPlaying: Bool
    public var selectedLayerID: UUID?
    public var selectedLayer: Layer? {
        _ = documentRevision
        guard let id = selectedLayerID else { return nil }
        return activeComposition.layers.first { $0.id == id }
    }
    public var selectedEffectID: UUID?
    /// 預覽解析度倍率：預設 `0.5`，支援 `1.0` / `0.5` / `0.25`。
    public var previewScale: Double
    public var upscalerConfig: UpscalerConfig
    public var inspectorTab: InspectorTab
    public var activeSheet: ActiveEditorSheet?
    public var pendingImportReport: ArchiveValidationReport?
    public var pendingImportURL: URL?
    public var pendingImportError: String?
    public var waveformPeaks: [Float]
    public var isExporting: Bool
    public var exportProgress: Double
    public var bakeProgressByLayer: [UUID: Double]
    public var copiedCurve: CubicBezierCurve?

    // MARK: - Navigation & Lobby State

    public var projects: [Project]
    public var isEditorPresented: Bool = false
    public var expandedPropertyFilter: String?
    public var rifeModels: [RIFEModelItem]
    public var prebakeCacheSizeGB: Double = 1.24

    // MARK: - Internal Tracking

    /// 供 @Observable 追蹤參考型別 EditorDocument 內的 project 變動。
    private var documentRevision: Int = 0
    private var pendingPresetPayload: PresetPayload?
    private var pendingImportedProject: Project?
    private var playbackTask: Task<Void, Never>?
    private var bakeTasks: [UUID: Task<Void, Never>] = [:]
    private var exportTask: Task<Void, Never>?
    private var modelDownloadTasks: [String: Task<Void, Never>] = [:]

    // MARK: - Convenience Computed Properties

    public var canUndo: Bool {
        _ = documentRevision
        return document.undoManager.canUndo
    }

    public var canRedo: Bool {
        _ = documentRevision
        return document.undoManager.canRedo
    }

    public var currentTimecodeFormatted: String {
        Self.formatTimecode(playheadTime)
    }

    public var durationTimecodeFormatted: String {
        Self.formatTimecode(activeComposition.duration)
    }

    public var pendingImportIsPreset: Bool {
        pendingImportReport?.manifest.packageType == .preset
    }

    public var pendingImportEffectCount: Int {
        if let preset = pendingPresetPayload {
            return preset.effects.count
        }
        if let proj = pendingImportedProject {
            return proj.compositions.reduce(0) { sum, comp in
                sum + comp.layers.reduce(0) { $0 + $1.effects.count }
            }
        }
        return pendingImportReport?.manifest.requiredEffects.count ?? 0
    }

    // MARK: - Init

    public init(project: Project? = nil) {
        let initialProjects = Self.makeInitialProjects()
        let activeProject = project ?? initialProjects[0]

        self.projects = project.map { [$0] + initialProjects } ?? initialProjects
        self.document = EditorDocument(project: activeProject)
        self.playheadTime = .zero
        self.isPlaying = false
        self.selectedLayerID = activeProject.compositions.first?.layers.first?.id
        self.selectedEffectID = activeProject.compositions.first?.layers.first?.effects.first?.id
        self.previewScale = 0.5
        self.upscalerConfig = activeProject.globalExportSettings.upscaler
        self.inspectorTab = .properties
        self.activeSheet = nil
        self.pendingImportReport = nil
        self.pendingImportURL = nil
        self.pendingImportError = nil
        self.waveformPeaks = Self.generateSampleWaveform(count: 160)
        self.isExporting = false
        self.exportProgress = 0.0
        self.bakeProgressByLayer = [:]
        self.copiedCurve = nil
        self.rifeModels = [
            RIFEModelItem(
                id: "rife-v4.15-lite-fp16",
                displayName: "RIFE v4.15 Lite (FP16)",
                description: "輕量快速補幀模型，適合 iPhone 與即時預覽預烘焙。",
                sizeLabel: "68 MB",
                sha256Short: "a8f3…91c2",
                isDownloaded: true,
                downloadProgress: 1.0
            ),
            RIFEModelItem(
                id: "rife-v4.22-standard-fp16",
                displayName: "RIFE v4.22 Standard (FP16)",
                description: "高精準度光流補幀模型，適合 A17 Pro / M 系列裝置與 4K 輸出。",
                sizeLabel: "184 MB",
                sha256Short: "4d7e…b05f",
                isDownloaded: false,
                downloadProgress: 0.0
            )
        ]
    }

    // MARK: - Playback & Timeline Control

    public func togglePlay() {
        if isPlaying {
            pause()
        } else {
            startPlayback()
        }
    }

    public func pause() {
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
    }

    private func startPlayback() {
        isPlaying = true
        playbackTask?.cancel()

        let duration = activeComposition.duration
        if playheadTime >= duration {
            playheadTime = .zero
        }

        playbackTask = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            var lastTick = clock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self, self.isPlaying else { break }

                let now = clock.now
                let elapsed = lastTick.duration(to: now)
                lastTick = now
                let dt = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
                let compDuration = max(self.activeComposition.duration.seconds, 0.1)
                let nextSeconds = self.playheadTime.seconds + max(0, dt)
                if nextSeconds >= compDuration {
                    self.playheadTime = .zero
                } else {
                    self.playheadTime = .fromSeconds(nextSeconds)
                }
            }
        }
    }

    public func seek(to time: RationalTime) {
        let clampedSeconds = time.seconds.clamped(to: 0.0...max(activeComposition.duration.seconds, 0.0))
        playheadTime = .fromSeconds(clampedSeconds)
    }

    public func skipFrames(_ delta: Int) {
        let fps = max(activeComposition.fps, 1.0)
        let target = playheadTime.seconds + Double(delta) / fps
        seek(to: .fromSeconds(target))
    }

    public func jumpToLayerBoundary(end: Bool) {
        guard let layer = selectedLayer else { return }
        seek(to: end ? layer.outPoint : layer.inPoint)
    }

    // MARK: - Undo / Redo

    public func undo() {
        if document.undo() {
            documentRevision &+= 1
            syncSelectionAfterMutation()
        }
    }

    public func redo() {
        if document.redo() {
            documentRevision &+= 1
            syncSelectionAfterMutation()
        }
    }

    // MARK: - Layer & Marker Editing

    public func addLayer(_ layer: Layer) {
        document.addLayer(layer)
        documentRevision &+= 1
        selectedLayerID = layer.id
        selectedEffectID = layer.effects.first?.id
        syncCurrentProjectInLobby()
    }

    public func splitSelectedLayer() {
        guard let layerID = selectedLayerID else { return }
        if let createdID = document.splitLayer(id: layerID, at: playheadTime) {
            documentRevision &+= 1
            selectedLayerID = createdID
            syncCurrentProjectInLobby()
        }
    }

    public func addBeatMarkerAtPlayhead() {
        let time = playheadTime
        document.mutate(label: "新增節拍標記") { proj in
            let idx = proj.beatMarkers.count + 1
            proj.beatMarkers.append(BeatMarker(time: time, label: "Beat \(idx)", isAutoDetected: false))
            proj.beatMarkers.sort { $0.time < $1.time }
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    // MARK: - Effects & Parameters

    public func addEffect(effectID: String) {
        guard let instance = EffectRegistry.shared.makeDefaultInstance(effectID: effectID) else { return }

        if selectedLayerID == nil {
            let adjustment = Layer(
                name: "調整圖層",
                type: .adjustment,
                inPoint: .zero,
                outPoint: activeComposition.duration,
                effects: [instance],
                payload: .adjustment
            )
            addLayer(adjustment)
            return
        }

        guard let targetLayerID = selectedLayerID else { return }
        document.mutate(label: "新增特效") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == targetLayerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].effects.append(instance)
        }
        documentRevision &+= 1
        selectedEffectID = instance.id
        syncCurrentProjectInLobby()
    }

    public func toggleEffectEnabled(layerID: UUID, effectID: UUID) {
        document.mutate(label: "切換特效開關") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].isEnabled.toggle()
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    public func updateEffectParameter(layerID: UUID, effectID: UUID, key: String, value: PropertyValue) {
        let localPlayhead = playheadTime
        document.mutate(label: "調整特效參數") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectID }) else {
                return
            }
            var property = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key]
                ?? AnimatableProperty(staticValue: value)
            if property.keyframes.isEmpty {
                property.staticValue = value
            } else {
                let localTime = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
                if let kfIdx = property.keyframes.firstIndex(where: { abs($0.time.seconds - localTime.seconds) < 0.005 }) {
                    property.keyframes[kfIdx].value = value
                } else {
                    property.staticValue = value
                }
            }
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = property
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    // MARK: - Transform, Motion Blur, Interpolation & Time Remap

    public func setSeparateDimensions(layerID: UUID, enabled: Bool) {
        document.mutate(label: enabled ? "分離 X/Y 維度" : "合併 X/Y 維度") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].transform.setSeparateDimensions(enabled)
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    public func updateMotionBlur(layerID: UUID, enabled: Bool) {
        document.mutate(label: "切換動態模糊") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].isMotionBlurEnabled = enabled
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    public func updateInterpolation(layerID: UUID, config: FrameInterpolationConfig) {
        document.mutate(label: "更新插值設定") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].frameInterpolation = config
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    public func updateTimeRemap(layerID: UUID, track: TimeRemapTrack) {
        document.mutate(label: "更新曲線變速") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].timeRemap = track
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
    }

    // MARK: - RIFE Prebake

    public func triggerPrebake(layerID: UUID) {
        bakeTasks[layerID]?.cancel()
        bakeProgressByLayer[layerID] = 0.02

        bakeTasks[layerID] = Task { @MainActor [weak self] in
            for step in 1...20 {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled, let self else { return }
                self.bakeProgressByLayer[layerID] = Double(step) / 20.0
            }
            guard !Task.isCancelled, let self else { return }
            let cacheKey = "rife-\(layerID.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970))"
            self.document.mutate(label: "預烘焙 RIFE 快取") { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj),
                      let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                    return
                }
                var config = proj.compositions[cIdx].layers[lIdx].frameInterpolation
                config.mode = .rife
                config.prebakeCacheKey = cacheKey
                proj.compositions[cIdx].layers[lIdx].frameInterpolation = config
            }
            self.documentRevision &+= 1
            self.bakeProgressByLayer[layerID] = 1.0
            self.prebakeCacheSizeGB += 0.18
            self.syncCurrentProjectInLobby()
        }
    }

    // MARK: - Render Snapshot

    public func makeSnapshot(isExporting: Bool = false) -> CompositionSnapshot {
        let currentProject = project
        let assetsByID = Dictionary(uniqueKeysWithValues: currentProject.assets.map { ($0.id, $0) })
        return CompositionSnapshot(
            composition: activeComposition,
            assetsByID: assetsByID,
            evaluationTime: playheadTime,
            previewScale: isExporting ? 1.0 : previewScale,
            isExporting: isExporting,
            upscaler: upscalerConfig
        )
    }

    // MARK: - ZIP Import / Export

    public func stageZipImport(url: URL) {
        clearPendingImport()
        pendingImportURL = url

        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url)
            let lowercaseName = url.lastPathComponent.lowercased()
            let availableModules = Set(rifeModels.filter(\.isDownloaded).map(\.id))

            if lowercaseName.hasSuffix(".mfxpreset.zip") || lowercaseName.hasSuffix(".mfxpreset") {
                let (payload, _, report) = try SafeZipExtractor.extractAndValidatePreset(
                    zipData: data,
                    availableOptionalModules: availableModules
                )
                pendingPresetPayload = payload
                pendingImportReport = report
            } else if lowercaseName.hasSuffix(".mfxproj.zip") || lowercaseName.hasSuffix(".mfxproj") {
                let (importedProject, _, report) = try SafeZipExtractor.extractAndValidateProject(
                    zipData: data,
                    availableOptionalModules: availableModules
                )
                pendingImportedProject = importedProject
                pendingImportReport = report
            } else if lowercaseName.hasSuffix(".zip") {
                // 通用 .zip：先嘗試 preset，失敗再嘗試 project
                do {
                    let (payload, _, report) = try SafeZipExtractor.extractAndValidatePreset(
                        zipData: data,
                        availableOptionalModules: availableModules
                    )
                    pendingPresetPayload = payload
                    pendingImportReport = report
                } catch {
                    let (importedProject, _, report) = try SafeZipExtractor.extractAndValidateProject(
                        zipData: data,
                        availableOptionalModules: availableModules
                    )
                    pendingImportedProject = importedProject
                    pendingImportReport = report
                }
            } else {
                throw EditorStoreError.unsupportedArchiveType(url.pathExtension)
            }
        } catch {
            pendingImportError = Self.localizedArchiveError(error)
            pendingImportReport = nil
            pendingPresetPayload = nil
            pendingImportedProject = nil
        }
    }

    public func confirmZipImport() {
        if let preset = pendingPresetPayload {
            if let layerID = selectedLayerID {
                let time = playheadTime
                document.mutate(label: "套用預設 ZIP") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    PresetApplier.apply(
                        preset: preset,
                        to: &proj.compositions[cIdx].layers[lIdx],
                        playheadTime: time
                    )
                }
                documentRevision &+= 1
                selectedEffectID = selectedLayer?.effects.last?.id
            } else {
                var newLayer = Layer(
                    name: pendingImportReport?.manifest.name ?? "匯入預設層",
                    type: .adjustment,
                    inPoint: .zero,
                    outPoint: activeComposition.duration,
                    payload: .adjustment
                )
                PresetApplier.apply(preset: preset, to: &newLayer, playheadTime: playheadTime)
                addLayer(newLayer)
            }
            syncCurrentProjectInLobby()
            clearPendingImport()
            return
        }

        if let importedProject = pendingImportedProject {
            if let idx = projects.firstIndex(where: { $0.id == importedProject.id }) {
                projects[idx] = importedProject
            } else {
                projects.insert(importedProject, at: 0)
            }
            openProject(importedProject)
            clearPendingImport()
            return
        }

        pendingImportError = EditorStoreError.missingStagedImport.localizedDescription
    }

    public func clearPendingImport() {
        pendingImportReport = nil
        pendingImportURL = nil
        pendingImportError = nil
        pendingPresetPayload = nil
        pendingImportedProject = nil
    }

    public func exportSelectedLayerPresetZip() throws -> Data {
        guard let layer = selectedLayer else {
            throw EditorStoreError.noLayerSelected
        }
        let duration = max(0.25, layer.outPoint.seconds - layer.inPoint.seconds)
        let manifest = ArchiveManifest(
            packageType: .preset,
            name: "\(layer.name) 預設",
            author: "MotionFX User",
            description: "由 \(project.name) 匯出的圖層特效與關鍵幀預設包",
            tags: ["MotionFX", "Preset"],
            requiredEffects: Array(Set(layer.effects.map(\.effectID))).sorted(),
            payloadFile: "preset.json"
        )
        let payload = PresetPayload(
            durationMode: .stretchToClip,
            referenceDuration: .fromSeconds(duration),
            anchor: .clipStart,
            effects: layer.effects
        )
        return try ZipPackager.packagePreset(manifest: manifest, payload: payload)
    }

    // MARK: - Project Lobby Helpers

    public func createProject(name: String, width: Int, height: Int, fps: Double) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "未命名專案 \(projects.count + 1)" : trimmed
        let comp = Composition(
            name: "主合成",
            width: width,
            height: height,
            fps: fps,
            duration: .fromSeconds(10.0),
            backgroundColor: RGBA(r: 0.05, g: 0.06, b: 0.08, a: 1.0),
            layers: [
                Layer(
                    name: "主影片片段",
                    type: .solid,
                    inPoint: .zero,
                    outPoint: .fromSeconds(6.0),
                    isMotionBlurEnabled: true,
                    payload: .solid(color: RGBA(r: 0.14, g: 0.19, b: 0.30, a: 1.0), width: width, height: height)
                )
            ]
        )
        let newProject = Project(
            name: title,
            globalExportSettings: ExportSettings(width: width, height: height, fps: fps),
            compositions: [comp],
            activeCompositionID: comp.id
        )
        projects.insert(newProject, at: 0)
        openProject(newProject)
    }

    public func openProject(_ target: Project) {
        pause()
        document = EditorDocument(project: target)
        documentRevision &+= 1
        playheadTime = .zero
        upscalerConfig = target.globalExportSettings.upscaler
        selectedLayerID = target.compositions.first?.layers.first?.id
        selectedEffectID = target.compositions.first?.layers.first?.effects.first?.id
        isEditorPresented = true
    }

    public func duplicateProject(_ target: Project) {
        let copy = Project(
            name: "\(target.name) 副本",
            assets: target.assets,
            beatMarkers: target.beatMarkers,
            savedCurves: target.savedCurves,
            globalExportSettings: target.globalExportSettings,
            compositions: target.compositions,
            activeCompositionID: target.activeCompositionID
        )
        projects.insert(copy, at: 0)
    }

    public func deleteProject(id: UUID) {
        projects.removeAll { $0.id == id }
    }

    // MARK: - Export Simulation

    public func startExport() {
        guard !isExporting else { return }
        isExporting = true
        exportProgress = 0.0
        exportTask?.cancel()
        exportTask = Task { @MainActor [weak self] in
            for step in 1...25 {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let self else { return }
                self.exportProgress = Double(step) / 25.0
            }
            guard !Task.isCancelled, let self else { return }
            self.isExporting = false
            self.exportProgress = 1.0
        }
    }

    public func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        exportProgress = 0.0
    }

    // MARK: - RIFE Model Management

    public func downloadRIFEModel(id: String) {
        guard let idx = rifeModels.firstIndex(where: { $0.id == id }),
              !rifeModels[idx].isDownloaded,
              !rifeModels[idx].isDownloading else { return }
        rifeModels[idx].isDownloading = true
        rifeModels[idx].downloadProgress = 0.05

        modelDownloadTasks[id]?.cancel()
        modelDownloadTasks[id] = Task { @MainActor [weak self] in
            for step in 1...20 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self,
                      let currentIdx = self.rifeModels.firstIndex(where: { $0.id == id }) else { return }
                self.rifeModels[currentIdx].downloadProgress = Double(step) / 20.0
            }
            guard !Task.isCancelled, let self,
                  let finalIdx = self.rifeModels.firstIndex(where: { $0.id == id }) else { return }
            self.rifeModels[finalIdx].isDownloading = false
            self.rifeModels[finalIdx].isDownloaded = true
            self.rifeModels[finalIdx].downloadProgress = 1.0
        }
    }

    public func clearPrebakeCache() {
        prebakeCacheSizeGB = 0.0
        bakeProgressByLayer.removeAll()
        document.mutate(label: "清除預烘焙快取") { proj in
            for cIdx in proj.compositions.indices {
                for lIdx in proj.compositions[cIdx].layers.indices {
                    proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                }
            }
        }
        documentRevision &+= 1
    }

    // MARK: - Private Helpers

    private static func activeCompositionIndex(in proj: Project) -> Int? {
        if let activeID = proj.activeCompositionID,
           let idx = proj.compositions.firstIndex(where: { $0.id == activeID }) {
            return idx
        }
        return proj.compositions.isEmpty ? nil : 0
    }

    private func syncSelectionAfterMutation() {
        let layers = activeComposition.layers
        if let sel = selectedLayerID, !layers.contains(where: { $0.id == sel }) {
            selectedLayerID = layers.first?.id
        }
        if let eff = selectedEffectID,
           selectedLayer?.effects.contains(where: { $0.id == eff }) != true {
            selectedEffectID = selectedLayer?.effects.first?.id
        }
        syncCurrentProjectInLobby()
    }

    private func syncCurrentProjectInLobby() {
        let current = document.project
        if let idx = projects.firstIndex(where: { $0.id == current.id }) {
            projects[idx] = current
        }
    }

    private static func formatTimecode(_ time: RationalTime) -> String {
        let total = max(0, time.seconds)
        let mins = Int(total) / 60
        let secs = Int(total) % 60
        let hundredths = Int((total - floor(total)) * 100.0)
        return String(format: "%02d:%02d.%02d", mins, secs, hundredths)
    }

    private static func localizedArchiveError(_ error: Error) -> String {
        if let archiveError = error as? ArchiveError {
            switch archiveError {
            case .checksumMismatch(let file):
                return "SHA-256 校驗失敗：\(file) 可能已遭竄改或損毀。"
            case .checksumMissingEntry(let file):
                return "封裝缺少校驗項目：\(file)。"
            case .zipSlipDetected(let file):
                return "偵測到不安全路徑（Zip Slip）：\(file)。"
            case .symlinkRejected(let file):
                return "安全限制：拒絕解壓符號連結 \(file)。"
            case .archiveTooLarge:
                return "壓縮檔超過安全大小上限。"
            case .tooManyFiles:
                return "壓縮檔內檔案數量超過限制。"
            case .missingRequiredFile(let file):
                return "缺少必要檔案：\(file)。"
            case .invalidManifest(let msg):
                return "無效的清單資訊：\(msg)。"
            case .crcMismatch(let file):
                return "檔案 CRC-32 校驗錯誤：\(file)。"
            case .unsupportedCompressionMethod(let method):
                return "不支援的壓縮方式代碼：\(method)。"
            case .jsonTooLarge(let file, _, _):
                return "JSON 檔案過大：\(file)。"
            case .invalidArchiveFormat(let msg):
                return "無效的 ZIP 封裝格式：\(msg)。"
            case .ioFailure(let msg):
                return "檔案讀寫失敗：\(msg)。"
            }
        }
        return error.localizedDescription
    }

    private static func generateSampleWaveform(count: Int) -> [Float] {
        (0..<count).map { i in
            let x = Double(i) / Double(max(count, 1))
            let beat = abs(sin(x * .pi * 16.0))
            let envelope = 0.25 + 0.75 * abs(sin(x * .pi * 3.0 + 0.4))
            let micro = 0.15 * abs(cos(x * .pi * 43.0))
            return Float(min(1.0, max(0.08, beat * envelope * 0.8 + micro)))
        }
    }

    private static func makeInitialProjects() -> [Project] {
        let registry = EffectRegistry.shared
        let bloomFX = registry.makeDefaultInstance(effectID: "fx.deep_bloom")
        let blurFX = registry.makeDefaultInstance(effectID: "fx.motion_curve_blur")
        let tileFX = registry.makeDefaultInstance(effectID: "distort.motion_tile")
        let sharpenFX = registry.makeDefaultInstance(effectID: "fx.micro_contrast_sharpen")

        let scaleAnim = AnimatableProperty<Vec2>(
            staticValue: Vec2(x: 100, y: 100),
            keyframes: [
                Keyframe(
                    time: .fromSeconds(0.0),
                    value: Vec2(x: 100, y: 100),
                    interpolation: .bezier,
                    outInfluence: Vec2(x: 0.16, y: 0.85)
                ),
                Keyframe(
                    time: .fromSeconds(1.2),
                    value: Vec2(x: 138, y: 138),
                    interpolation: .bezier,
                    inInfluence: Vec2(x: 0.70, y: 1.0)
                ),
                Keyframe(
                    time: .fromSeconds(2.4),
                    value: Vec2(x: 105, y: 105),
                    interpolation: .bezier,
                    inInfluence: Vec2(x: 0.33, y: 1.0)
                )
            ]
        )

        let amvLayers: [Layer] = [
            Layer(
                name: "調整圖層 1",
                type: .adjustment,
                inPoint: .zero,
                outPoint: .fromSeconds(14.0),
                isMotionBlurEnabled: false,
                effects: [bloomFX, sharpenFX].compactMap { $0 },
                payload: .adjustment
            ),
            Layer(
                name: "片段 A（主剪輯）",
                type: .solid,
                inPoint: .zero,
                outPoint: .fromSeconds(8.5),
                isMotionBlurEnabled: true,
                transform: TransformState(scale: scaleAnim),
                timeRemap: TimeRemapTrack(
                    mode: .speedRamp,
                    speedPoints: [
                        SpeedPoint(outputTime: .fromSeconds(0.0), speed: 1.0),
                        SpeedPoint(outputTime: .fromSeconds(1.8), speed: 3.5),
                        SpeedPoint(outputTime: .fromSeconds(3.2), speed: 0.25),
                        SpeedPoint(outputTime: .fromSeconds(6.0), speed: 1.0)
                    ]
                ),
                frameInterpolation: FrameInterpolationConfig(
                    mode: .rife,
                    sceneCutThreshold: 0.35,
                    rifeModelVariant: "rife-v4.15-lite-fp16",
                    previewEnabled: true,
                    prebakeCacheKey: "rife-demo-ready"
                ),
                effects: [tileFX, blurFX].compactMap { $0 },
                payload: .solid(color: RGBA(r: 0.12, g: 0.20, b: 0.36, a: 1.0), width: 1080, height: 1920)
            ),
            Layer(
                name: "Null 鏡頭控制",
                type: .null,
                inPoint: .zero,
                outPoint: .fromSeconds(14.0),
                payload: .null
            ),
            Layer(
                name: "BGM 音軌",
                type: .audio,
                inPoint: .zero,
                outPoint: .fromSeconds(14.0),
                payload: .audio(assetID: UUID(), volumeDB: 0.0)
            )
        ]

        let amvComp = Composition(
            name: "主合成",
            width: 1080,
            height: 1920,
            fps: 60.0,
            duration: .fromSeconds(14.0),
            backgroundColor: RGBA(r: 0.04, g: 0.05, b: 0.07, a: 1.0),
            isMotionBlurEnabled: true,
            layers: amvLayers
        )

        let markers: [BeatMarker] = [
            BeatMarker(time: .fromSeconds(1.2), label: "Drop 1", isAutoDetected: true),
            BeatMarker(time: .fromSeconds(2.4), label: "Hit 2", isAutoDetected: true),
            BeatMarker(time: .fromSeconds(4.0), label: "Impact", isAutoDetected: false),
            BeatMarker(time: .fromSeconds(6.8), label: "Drop 2", isAutoDetected: true)
        ]

        let p1 = Project(
            name: "Football AMV",
            beatMarkers: markers,
            globalExportSettings: ExportSettings(
                width: 1080,
                height: 1920,
                fps: 60.0,
                upscaler: UpscalerConfig(
                    engine: .amdFSR1,
                    targetScale: 1.0,
                    rcasSharpness: 0.65,
                    splitCompareEnabled: false,
                    splitComparePosition: 0.5
                )
            ),
            compositions: [amvComp],
            activeCompositionID: amvComp.id
        )

        let comp2 = Composition(
            name: "主合成",
            width: 1080,
            height: 1080,
            fps: 60.0,
            duration: .fromSeconds(8.0),
            backgroundColor: RGBA(r: 0.06, g: 0.05, b: 0.09, a: 1.0),
            layers: [
                Layer(
                    name: "變速測試片段",
                    type: .solid,
                    inPoint: .zero,
                    outPoint: .fromSeconds(8.0),
                    payload: .solid(color: RGBA(r: 0.28, g: 0.16, b: 0.36, a: 1.0), width: 1080, height: 1080)
                )
            ]
        )
        let p2 = Project(
            name: "Velocity Test",
            globalExportSettings: ExportSettings(width: 1080, height: 1080, fps: 60.0),
            compositions: [comp2],
            activeCompositionID: comp2.id
        )

        let comp3 = Composition(
            name: "主合成",
            width: 3840,
            height: 2160,
            fps: 30.0,
            duration: .fromSeconds(22.0),
            backgroundColor: RGBA(r: 0.05, g: 0.06, b: 0.05, a: 1.0),
            layers: [
                Layer(
                    name: "Cine A-Roll",
                    type: .solid,
                    inPoint: .zero,
                    outPoint: .fromSeconds(12.0),
                    payload: .solid(color: RGBA(r: 0.10, g: 0.26, b: 0.24, a: 1.0), width: 3840, height: 2160)
                )
            ]
        )
        let p3 = Project(
            name: "Cine Reel 4K",
            globalExportSettings: ExportSettings(width: 3840, height: 2160, fps: 30.0),
            compositions: [comp3],
            activeCompositionID: comp3.id
        )

        return [p1, p2, p3]
    }
}
#endif
