import Foundation
import Photos
import CurveMath
import EditorCore
import EffectRegistry
import PresetArchive

#if canImport(Observation)
import Observation
#endif

#if canImport(Metal)
@preconcurrency import Metal
#endif

#if canImport(UIKit)
import UIKit
#endif

public enum ScaleSnapAxis: Sendable, Equatable, Hashable {
    case both
    case x
    case y
}

public enum InspectorTab: String, CaseIterable, Sendable {
    case properties = "屬性"
    case effects = "特效"
    case speed = "變速"
    case upscaler = "超分"
}

public enum TransformCurveChannel: String, CaseIterable, Identifiable, Hashable, Sendable {
    case positionX = "位置 X"
    case positionY = "位置 Y"
    case scale = "縮放"
    case scaleX = "縮放 X"
    case scaleY = "縮放 Y"
    case rotation = "旋轉"
    case anchorX = "旋轉錨點 X"
    case anchorY = "旋轉錨點 Y"
    case opacity = "不透明度"

    public var id: String { rawValue }
}

public enum EffectParameterComponent: String, Hashable, Sendable {
    case scalar
    case x
    case y
    case z
}

public enum GraphCurveTarget: Hashable, Sendable {
    case transform(TransformCurveChannel)
    case effectParameter(effectInstanceID: UUID, parameterKey: String, component: EffectParameterComponent)
}

public enum MaskKeyframeProperty: String, Hashable, Sendable {
    case opacity
    case feather
    case expansion
    case center
    case size
    case rotation
    case cornerRadius
}

public enum TimelineKeyframeOwner: Hashable, Sendable {
    case transform(channel: TransformCurveChannel, keyframeID: UUID)
    case effectParameter(effectInstanceID: UUID, parameterKey: String, keyframeID: UUID)
    case maskProperty(effectInstanceID: UUID?, maskID: UUID, property: MaskKeyframeProperty, keyframeID: UUID)
    case timeRemapKeyframe(keyframeID: UUID)
    case timeRemapSpeedPoint(pointID: UUID)

    fileprivate var canonicalKey: String {
        switch self {
        case let .transform(channel, keyframeID):
            return "t:\(channel.rawValue):\(keyframeID.uuidString)"
        case let .effectParameter(effectInstanceID, parameterKey, keyframeID):
            return "e:\(effectInstanceID.uuidString):\(parameterKey):\(keyframeID.uuidString)"
        case let .maskProperty(effectInstanceID, maskID, property, keyframeID):
            return "m:\(effectInstanceID?.uuidString ?? "layer"):\(maskID.uuidString):\(property.rawValue):\(keyframeID.uuidString)"
        case let .timeRemapKeyframe(keyframeID):
            return "rk:\(keyframeID.uuidString)"
        case let .timeRemapSpeedPoint(pointID):
            return "rs:\(pointID.uuidString)"
        }
    }
}

public struct TimelineKeyframeCluster: Identifiable, Equatable, Sendable {
    public let id: String
    public let layerID: UUID
    public let compositionTime: Double
    public let members: [TimelineKeyframeOwner]
    public let primaryGraphTarget: GraphCurveTarget?

    public init(
        id: String,
        layerID: UUID,
        compositionTime: Double,
        members: [TimelineKeyframeOwner],
        primaryGraphTarget: GraphCurveTarget?
    ) {
        self.id = id
        self.layerID = layerID
        self.compositionTime = compositionTime
        self.members = members
        self.primaryGraphTarget = primaryGraphTarget
    }
}

public enum ActiveEditorSheet: Identifiable, Sendable {
    case export
    case sharePresetZip
    case effectPicker
    case velocityEditor
    case graphEditor
    case canvasSettings

    public var id: String {
        switch self {
        case .export: return "export"
        case .sharePresetZip: return "sharePresetZip"
        case .effectPicker: return "effectPicker"
        case .velocityEditor: return "velocityEditor"
        case .graphEditor: return "graphEditor"
        case .canvasSettings: return "canvasSettings"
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
    public var sizeLabel: String
    public let sha256Short: String
    public var isDownloaded: Bool
    public var downloadProgress: Double
    public var isDownloading: Bool
    public var installedSizeBytes: Int64
    public var isVerifying: Bool
    public var downloadedBytes: Int64
    public var totalBytes: Int64
    public var errorMessage: String?

    public init(
        id: String,
        displayName: String,
        description: String,
        sizeLabel: String,
        sha256Short: String,
        isDownloaded: Bool = false,
        downloadProgress: Double = 0,
        isDownloading: Bool = false,
        installedSizeBytes: Int64 = 0,
        isVerifying: Bool = false,
        downloadedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.description = description
        self.sizeLabel = sizeLabel
        self.sha256Short = sha256Short
        self.isDownloaded = isDownloaded
        self.downloadProgress = downloadProgress
        self.isDownloading = isDownloading
        self.installedSizeBytes = installedSizeBytes
        self.isVerifying = isVerifying
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.errorMessage = errorMessage
    }
}

#if canImport(Observation)
@MainActor
@Observable
public final class EditorStore {
    // MARK: - Core Shared Contract Properties

    public var document: EditorDocument {
        didSet {
            documentRevision &+= 1
            if !isSuppressingAutoSave {
                syncCurrentProjectInLobby()
                scheduleAutoSave()
            }
        }
    }

    public var project: Project {
        _ = documentRevision
        return document.project
    }

    @ObservationIgnored private var layoutSnapshot: (revision: Int, compositions: [Composition])?
    @ObservationIgnored private var subtitleCache: [UUID: (text: TextLayerValues, width: Int, height: Int,
                                                           url: URL?, rect: CGRect)] = [:]

    // Give overlays, child layers, preview and export the same transient font metrics.
    var canvasCompositions: [Composition] {
        let revision = documentRevision
        if let snapshot = layoutSnapshot, snapshot.revision == revision { return snapshot.compositions }
        var result = document.project.compositions
        var active = Set<UUID>()
        for c in result.indices {
            let width = result[c].width, height = result[c].height
            for i in result[c].layers.indices {
                let layer = result[c].layers[i]
                guard let text = TextLayerValues(layer) else { continue }
                active.insert(layer.id)
                let url = text.style.fontAssetID.flatMap { resolvedAssetURL(for: $0) }
                let rect: CGRect
                if let entry = subtitleCache[layer.id], entry.text == text, entry.width == width,
                   entry.height == height, entry.url == url {
                    rect = entry.rect
                } else {
                    rect = LayerTextureGenerator.subtitleBounds(text, width: width, height: height, fontURL: url)
                    subtitleCache[layer.id] = (text, width, height, url, rect)
                }
                result[c].layers[i].subtitleLayout = SubtitleLayout(bounds: rect, width: width, height: height,
                                                                    crop: layer.transform.crop)
            }
        }
        subtitleCache = subtitleCache.filter { active.contains($0.key) }
        layoutSnapshot = (revision, result)
        return result
    }

    public var activeComposition: Composition {
        let compositions = canvasCompositions
        if let activeID = document.project.activeCompositionID,
           let match = compositions.first(where: { $0.id == activeID }) { return match }
        return compositions.first ?? Composition()
    }

    public var playheadTime: RationalTime
    public var isPlaying: Bool
    var pickerTarget: ColorPickerTarget? {
        didSet { sampleRequest = nil; samplePatch = []; pickedColor = nil }
    }
    var sampleRequest: CanvasSampleRequest?
    var samplePatch: [RGBA] = []
    var pickedColor: RGBA?
    var editingMask: MaskSelection? {
        didSet { if editingMask != nil { pickerTarget = nil } }
    }
    var showsTransparency = false

    public var selectedLayerID: UUID? {
        didSet {
            if selectedLayerID != oldValue {
                editingMask = nil
                pickerTarget = nil
                isActivelyRotating = false
                activeAnchorSnapPoint = nil
            }
            if selectedLayerID != selectedTimelineKeyframeLayerID {
                selectedTimelineKeyframeLayerID = nil
                selectedTimelineKeyframeMembers = []
            }
        }
    }
    public var selectedLayer: Layer? {
        _ = documentRevision
        guard let id = selectedLayerID else { return nil }
        return activeComposition.layers.first { $0.id == id }
    }
    public private(set) var copiedEffect: EffectParameterCopy?
    public var selectedEffectID: UUID?
    /// 預覽解析度倍率：預設 `0.5`，支援 `1.0` / `0.5` / `0.25`。
    public var previewScale: Double
    public var upscalerConfig: UpscalerConfig {
        didSet {
            if !isSuppressingAutoSave && upscalerConfig != oldValue {
                scheduleAutoSave()
            }
        }
    }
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

    // MARK: - Navigation, Lobby & Backend Pipeline State

    public var projects: [Project]
    public var isEditorPresented: Bool = false {
        didSet { if !isEditorPresented { exitTimelineMultiSelectMode(restoreSelection: false) } }
    }
    public private(set) var isTimelineMultiSelectMode = false
    public private(set) var selectedLayerIDs: Set<UUID> = []
    private var preMultiSelectLayerID: UUID?
    private var preMultiSelectEffectID: UUID?
    private var speedBase: Layer?
    private var speedDuration: RationalTime = .zero
    private var compositionNavigationStack: [(id: UUID, time: RationalTime, layer: UUID)] = []
    public var parentName: String? {
        guard let last = compositionNavigationStack.last else { return nil }
        return project.compositions.first { $0.id == last.id }?.name
    }
    public var expandedPropertyFilter: String?
    public var rifeModels: [RIFEModelItem]
    public private(set) var legacyModelIDs: [String: String] = [:]
    public var rifePolicy: RIFEPolicy {
        let ids = rifeModels.filter(\.isDownloaded).compactMap { RIFEModelVariant(rawValue: $0.id) }
        return .current(installed: Set(ids), aliases: legacyModelIDs)
    }
    public var prebakeCacheSizeGB: Double = 0.0
    public var prebakeCacheSizeBytes: Int64 = 0
    public var builtinPresets: [(manifest: ArchiveManifest, payload: PresetPayload)] = []
    public var lastExportedVideoURL: URL?
    public var saveExportsToPhotos = false
    public private(set) var photoMessage: String?
    public private(set) var savingPhoto = false
    public private(set) var savedPhotoURL: URL?

    public func saveVideoToPhotos(_ url: URL) async {
        guard !savingPhoto, savedPhotoURL != url else { return }
        savingPhoto = true
        defer { savingPhoto = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            photoMessage = "未取得新增照片權限。可在設定中允許，或使用分享功能。"
            return
        }
        do {
            // PhotoKit runs this block on its own queue. Never inherit EditorStore's MainActor.
            let changes: @Sendable () -> Void = { [url] in
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            try await PHPhotoLibrary.shared().performChanges(changes)
            savedPhotoURL = url
            photoMessage = "已儲存至相簿"
        } catch {
            photoMessage = "儲存失敗：" + error.localizedDescription
        }
    }
    public var lastExportError: String?
    public var exportETA: Double?
    public var isExportThermalThrottled: Bool = false
    public var bakeErrorByLayer: [UUID: String] = [:]
    public var lastMediaImportError: String?
    public var isAnalyzingAudio: Bool = false
    public var isStorageLoaded: Bool = false
    public var isCanvasSnapEnabled: Bool = true {
        didSet {
            if !isCanvasSnapEnabled {
                lastScalarSnapKey = nil
                activeAnchorSnapPoint = nil
                clearActiveSnapGuides()
            }
        }
    }
    public var canvasSnapThresholdPx: Double = 14.0
    public var activeSnapGuides: [ViewportSnapGuide] = []
    /// 解除旋轉錨點鎖定後，可於控制面板滑桿、手動輸入或畫布拖曳自訂旋轉錨點。
    public var isAnchorPointUnlocked: Bool = false {
        didSet {
            if !isAnchorPointUnlocked {
                activeAnchorSnapPoint = nil
            }
        }
    }
    /// 正在執行旋轉操作時為 true，用於在錨點鎖定狀態下暫時顯示旋轉錨點圖示。
    public var isActivelyRotating: Bool = false
    /// 目前旋轉錨點拖曳／滑桿調整所磁吸命中的九點基準點。
    public var activeAnchorSnapPoint: AnchorSnapPoint?
    public var inspectorOpenNonce: Int = 0
    /// 曲線編輯器目前指向的屬性目標（支援所有 Transform 通道與特效參數）。
    public var activeGraphTarget: GraphCurveTarget = .transform(.positionY)
    /// 時間軸全域磁吸開關（播放頭、片段移動、修剪、關鍵幀與迷你時間軸共用）。
    public var isTimelineSnapEnabled: Bool = true
    /// 時間軸目前選取的關鍵幀群集所屬圖層 ID。
    public var selectedTimelineKeyframeLayerID: UUID? = nil
    /// 時間軸目前選取的關鍵幀群集所有成員（以穩定 UUID 識別）。
    public var selectedTimelineKeyframeMembers: Set<TimelineKeyframeOwner> = []

    // MARK: - Shared Backend Actors

    public let storage: ProjectStorage
    public let rifeModelManager: RIFEModelManager
    public let bakeCacheManager: BakeCacheManager

    #if canImport(Metal)
    public let renderActor: RenderActor?
    public let layerTextureGenerator: LayerTextureGenerator?
    #endif

    #if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
    public let mediaDecoder: MediaDecodeActor?
    public let exportBakeActor: ExportBakeActor?
    #endif

    // MARK: - Internal Tracking

    /// 供 @Observable 追蹤參考型別 EditorDocument 內的 project 變動。
    private var documentRevision: Int = 0
    private var isSuppressingAutoSave: Bool = false
    private var hasExplicitInitialProject: Bool = false
    private var hasBootstrapped: Bool = false
    private var autoSaveWorkItem: DispatchWorkItem?
    private var pendingPresetPayload: PresetPayload?
    private var pendingImportedProject: Project?
    private var playbackTask: Task<Void, Never>?
    private var bakeTasks: [UUID: Task<Void, Never>] = [:]
    private var exportTask: Task<Void, Never>?
    private var modelDownloadTasks: [String: Task<Void, Never>] = [:]
    private var audioAnalysisTask: Task<Void, Never>?
    private var audioAnalysisToken: Int = 0
    private var lastSnapGuideKeys: Set<ViewportSnapGuide> = []
    private var lastScalarSnapKey: String?
    private var isTransformSliderEditing: Bool = false
    private var isEffectSliderEditing: Bool = false
    private var isLayerTrimming: Bool = false
    private var isLayerTimelineDragging: Bool = false

    // MARK: - Convenience Computed Properties

    public var primaryAudioLayer: Layer? {
        activeComposition.layers.first { $0.type == .audio }
    }

    public var hasAudioLayers: Bool {
        activeComposition.layers.contains { $0.type == .audio }
    }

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

    public var prebakeCacheSizeFormatted: String {
        Self.formatByteCount(prebakeCacheSizeBytes)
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

    public init(
        project: Project? = nil,
        storage: ProjectStorage = .shared,
        rifeModelManager: RIFEModelManager = .shared,
        bakeCacheManager: BakeCacheManager = .shared
    ) {
        self.storage = storage
        self.rifeModelManager = rifeModelManager
        self.bakeCacheManager = bakeCacheManager

        #if canImport(Metal)
        let device = MTLCreateSystemDefaultDevice()
        let initializedRenderActor = RenderActor(device: device)
        let initializedTexGen = LayerTextureGenerator(device: device)
        self.renderActor = initializedRenderActor
        self.layerTextureGenerator = initializedTexGen
        #if canImport(AVFoundation) && canImport(CoreVideo)
        let initializedDecoder = MediaDecodeActor(device: device)
        self.mediaDecoder = initializedDecoder
        if let initializedRenderActor {
            self.exportBakeActor = ExportBakeActor(
                renderActor: initializedRenderActor,
                mediaDecoder: initializedDecoder,
                interpolator: FrameInterpolatorEngine.shared,
                bakeCache: bakeCacheManager,
                textureGenerator: initializedTexGen,
                device: device
            )
        } else {
            self.exportBakeActor = nil
        }
        #endif
        #endif

        self.hasExplicitInitialProject = (project != nil)
        let activeProject = project ?? Self.makeStarterProject()
        self.isSuppressingAutoSave = true
        self.projects = project.map { [$0] } ?? [activeProject]
        self.document = EditorDocument(project: activeProject)
        self.playheadTime = .zero
        self.isPlaying = false
        self.selectedLayerID = activeProject.compositions.first?.layers.first?.id
        self.selectedEffectID = activeProject.compositions.first?.layers.first?.effects.last?.id
        self.previewScale = 0.5
        self.upscalerConfig = activeProject.globalExportSettings.upscaler
        self.inspectorTab = .properties
        self.activeSheet = nil
        self.pendingImportReport = nil
        self.pendingImportURL = nil
        self.pendingImportError = nil
        self.waveformPeaks = []
        self.isExporting = false
        self.exportProgress = 0.0
        self.bakeProgressByLayer = [:]
        self.copiedCurve = nil
        self.rifeModels = Self.makeRIFEModelItems()
        self.builtinPresets = storage.loadBundledPresets()
        self.isSuppressingAutoSave = false
        restoreNavigation()
        selectedLayerID = activeComposition.layers.first?.id
        selectedEffectID = selectedLayer?.effects.last?.id

        Task { @MainActor [weak self] in
            await self?.bootstrap()
        }
    }

    // MARK: - Startup & Backend Sync

    /// 啟動時載入持久化專案、Bundled 預設、RIFE 模型狀態與真實預烘焙快取容量。
    public func bootstrap() async {
        if hasBootstrapped {
            await refreshRIFEModelStatuses()
            await refreshPrebakeCacheSize()
            return
        }
        hasBootstrapped = true

        if builtinPresets.isEmpty {
            builtinPresets = storage.loadBundledPresets()
        }

        let persisted = await storage.loadAllProjects()
        if !persisted.isEmpty {
            if hasExplicitInitialProject {
                let currentID = document.project.id
                let others = persisted.filter { $0.id != currentID }
                projects = [document.project] + others
            } else {
                projects = persisted
                if !isEditorPresented {
                    loadDocumentSilently(persisted[0])
                }
            }
        } else if !projects.isEmpty {
            // 首次啟動磁碟尚無專案時，寫入預設起始專案以利後續編輯與重開
            for proj in projects {
                try? await storage.saveProject(proj)
            }
        }

        isStorageLoaded = true
        await refreshRIFEModelStatuses()
        await refreshPrebakeCacheSize()
        refreshAudioWaveformForCurrentProjectIfAvailable()
    }

    public func refreshPrebakeCacheSize() async {
        let bytes = await bakeCacheManager.totalCacheBytes()
        prebakeCacheSizeBytes = bytes
        prebakeCacheSizeGB = Double(bytes) / 1_000_000_000.0
    }

    public func resolvedAssetURLs(for targetProject: Project? = nil) -> [UUID: URL] {
        let proj = targetProject ?? project
        var map: [UUID: URL] = [:]
        for asset in proj.assets {
            map[asset.id] = storage.resolveAssetURL(for: asset, projectID: proj.id)
        }
        return map
    }

    public func resolvedAssetURL(for assetID: UUID) -> URL? {
        let proj = project
        guard let asset = proj.assets.first(where: { $0.id == assetID }) else { return nil }
        return storage.resolveAssetURL(for: asset, projectID: proj.id)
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

    // Match the expanded speed plot. The out point is exclusive.
    var graphPreviewRange: ClosedRange<Double> {
        let end = max(0, activeComposition.duration.seconds)
        guard activeSheet == .velocityEditor, let layer = selectedLayer else { return 0...end }
        let start = min(end, max(0, layer.inPoint.seconds))
        let tick = 1 / Double(RationalTime.defaultTimescale)
        return start...max(start, min(end, layer.outPoint.seconds) - tick)
    }

    func stepGraphPreview(_ frames: Int) {
        pause()
        let range = graphPreviewRange
        let target = playheadTime.seconds + Double(frames) / max(1, activeComposition.fps)
        seek(to: .fromSeconds(target.clamped(to: range)))
    }

    private func startPlayback() {
        isPlaying = true
        playbackTask?.cancel()

        let range = graphPreviewRange
        if playheadTime.seconds < range.lowerBound || playheadTime.seconds >= range.upperBound {
            playheadTime = .fromSeconds(range.lowerBound)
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
                let bounds = self.graphPreviewRange
                let nextSeconds = self.playheadTime.seconds + max(0, dt)
                if nextSeconds >= bounds.upperBound || nextSeconds < bounds.lowerBound {
                    self.playheadTime = .fromSeconds(bounds.lowerBound)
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
        endSpeedEdit()
        exitTimelineMultiSelectMode()
        let previous = activeComposition.id
        isTransformSliderEditing = false
        isEffectSliderEditing = false
        isLayerTrimming = false
        isLayerTimelineDragging = false
        lastScalarSnapKey = nil
        clearActiveSnapGuides()
        let previousDuration = activeComposition.duration
        if document.undo() {
            if activeComposition.id != previous { restoreNavigation() }
            else if activeComposition.duration != previousDuration {
                pause()
                seek(to: playheadTime)
            }
            documentRevision &+= 1
            syncSelectionAfterMutation()
            syncAudioWaveformStateAfterStateChange()
            scheduleAutoSave()
        }
    }

    public func redo() {
        endSpeedEdit()
        exitTimelineMultiSelectMode()
        let previous = activeComposition.id
        isTransformSliderEditing = false
        isEffectSliderEditing = false
        isLayerTrimming = false
        isLayerTimelineDragging = false
        lastScalarSnapKey = nil
        clearActiveSnapGuides()
        let previousDuration = activeComposition.duration
        if document.redo() {
            if activeComposition.id != previous { restoreNavigation() }
            else if activeComposition.duration != previousDuration {
                pause()
                seek(to: playheadTime)
            }
            documentRevision &+= 1
            syncSelectionAfterMutation()
            syncAudioWaveformStateAfterStateChange()
            scheduleAutoSave()
        }
    }

    // MARK: - Layer & Marker Editing

    public func addLayer(_ layer: Layer) {
        document.addLayer(layer)
        documentRevision &+= 1
        selectedLayerID = layer.id
        selectedEffectID = layer.effects.last?.id
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public var editingTextLayerID: UUID?

    public func addTextLayer() {
        pause()
        let layer = Layer.subtitle(in: activeComposition, at: playheadTime)
        addLayer(layer)
        seek(to: layer.inPoint)
        openInspector(tab: .properties)
    }

    public func editTextLayer(id: UUID, _ edit: (inout TextLayerValues) -> Void) {
        guard selectedLayerID == id else { return }
        if isPlaying { pause() }
        applyTransformSliderMutation(label: "編輯文字") { project in
            guard let c = Self.activeCompositionIndex(in: project),
                  let i = project.compositions[c].layers.firstIndex(where: { $0.id == id && !$0.isLocked }),
                  var values = TextLayerValues(project.compositions[c].layers[i]) else { return }
            edit(&values)
            values.apply(to: &project.compositions[c].layers[i])
        }
    }

    public func importProjectFont(from url: URL) async throws -> AssetReference {
        let projectID = project.id
        let (asset, localURL) = try await storage.importAssetFile(from: url, kind: .font, projectID: projectID)
        guard !Task.isCancelled, project.id == projectID else {
            try? FileManager.default.removeItem(at: localURL)
            throw CancellationError()
        }
        document.mutate(label: "匯入字體") { $0.assets.append(asset) }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
        return asset
    }

    public func splitSelectedLayer() {
        guard let layerID = selectedLayerID else { return }
        if let createdID = document.splitLayer(id: layerID, at: playheadTime) {
            documentRevision &+= 1
            selectedLayerID = createdID
            syncCurrentProjectInLobby()
            scheduleAutoSave()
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
        scheduleAutoSave()
    }

    public func updateAudioVolume(layerID: UUID, volumeDB: Double) {
        guard volumeDB.isFinite else { return }
        let clamped = volumeDB.clamped(to: -60.0...12.0)
        applyTransformSliderMutation(label: "調整音訊音量") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  case let .audio(assetID, _) = proj.compositions[cIdx].layers[lIdx].payload else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].payload = .audio(assetID: assetID, volumeDB: clamped)
        }
    }

    public func detectBeatsForAudioLayer(layerID: UUID) {
        guard let layer = activeComposition.layers.first(where: { $0.id == layerID }),
              case let .audio(assetID, _) = layer.payload,
              let localURL = resolvedAssetURL(for: assetID),
              FileManager.default.fileExists(atPath: localURL.path) else {
            lastMediaImportError = "找不到對應的音訊檔案，無法偵測節拍點。"
            return
        }
        lastMediaImportError = nil
        audioAnalysisTask?.cancel()
        audioAnalysisTask = Task { @MainActor [weak self] in
            await self?.analyzeAudioAsset(
                assetID: assetID,
                layerID: layerID,
                url: localURL,
                replaceAutoBeats: true
            )
        }
    }

    public func clearAutoBeatMarkers(forLayerID layerID: UUID? = nil) {
        let didChange = document.mutate(label: "清除節拍標記") { proj in
            if let layerID {
                proj.beatMarkers.removeAll { marker in
                    marker.sourceLayerID == layerID || (marker.isAutoDetected && marker.sourceLayerID == nil)
                }
            } else {
                proj.beatMarkers.removeAll { $0.isAutoDetected }
            }
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func clearAllBeatMarkers() {
        let didChange = document.mutate(label: "清除全部節拍標記") { proj in
            proj.beatMarkers.removeAll()
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func openInspector(tab: InspectorTab) {
        inspectorTab = tab
        inspectorOpenNonce &+= 1
    }

    public func deleteSelectedLayer() {
        guard let layerID = selectedLayerID else { return }
        deleteLayer(id: layerID)
    }

    public func deleteLayer(id layerID: UUID) {
        let currentLayers = activeComposition.layers
        guard let removedIdx = currentLayers.firstIndex(where: { $0.id == layerID }) else { return }
        let removedLayer = currentLayers[removedIdx]
        let wasSelected = (selectedLayerID == layerID)
        let wasAudioLayer = (removedLayer.type == .audio)

        if wasAudioLayer {
            audioAnalysisToken &+= 1
            audioAnalysisTask?.cancel()
            audioAnalysisTask = nil
            isAnalyzingAudio = false
        }

        invalidatePrebakeUIState(for: layerID)
        document.mutate(label: "刪除圖層") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj) else { return }
            proj.compositions[cIdx].layers.removeAll { $0.id == layerID }
            for i in proj.compositions[cIdx].layers.indices {
                if proj.compositions[cIdx].layers[i].parentID == layerID {
                    proj.compositions[cIdx].layers[i].parentID = nil
                }
            }
            proj.beatMarkers.removeAll { $0.sourceLayerID == layerID }
            let hasRemainingAudio = proj.compositions[cIdx].layers.contains { $0.type == .audio }
            if !hasRemainingAudio {
                proj.beatMarkers.removeAll { $0.isAutoDetected }
            }
        }
        documentRevision &+= 1

        if selectedTimelineKeyframeLayerID == layerID {
            selectedTimelineKeyframeLayerID = nil
            selectedTimelineKeyframeMembers = []
        }

        if wasSelected {
            let remaining = activeComposition.layers
            if remaining.isEmpty {
                selectedLayerID = nil
                selectedEffectID = nil
            } else {
                let nextIdx = min(removedIdx, remaining.count - 1)
                selectedLayerID = remaining[nextIdx].id
                selectedEffectID = remaining[nextIdx].effects.last?.id
            }
        }

        if !hasAudioLayers {
            waveformPeaks = []
        } else if wasAudioLayer || waveformPeaks.isEmpty {
            refreshAudioWaveformForCurrentProjectIfAvailable()
        }

        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func toggleLayerEnabled(layerID: UUID) {
        document.mutate(label: "切換圖層顯示") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].isEnabled.toggle()
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func toggleFlipHorizontal(layerID: UUID) {
        document.mutate(label: "水平反轉") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].transform.flipHorizontal.toggle()
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func toggleFlipVertical(layerID: UUID) {
        document.mutate(label: "垂直反轉") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].transform.flipVertical.toggle()
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func toggleReverseLayer(layerID: UUID) {
        guard selectedLayer?.id == layerID, selectedLayer?.supportsReverse == true else { return }
        editSpeed(layerID, label: "切換片段倒放") { $0.isReversed.toggle() }
    }

    public func enterTimelineMultiSelectMode() {
        guard !isTimelineMultiSelectMode else { return }
        preMultiSelectLayerID = selectedLayerID
        preMultiSelectEffectID = selectedEffectID
        pause()
        endSpeedEdit()
        clearSelectedTimelineKeyframes()
        selectedLayerIDs.removeAll()
        selectedLayerID = nil
        selectedEffectID = nil
        isTimelineMultiSelectMode = true
    }

    public func exitTimelineMultiSelectMode(restoreSelection: Bool = true) {
        let wasMultiSelect = isTimelineMultiSelectMode
        let savedLayerID = preMultiSelectLayerID
        let savedEffectID = preMultiSelectEffectID
        isTimelineMultiSelectMode = false
        selectedLayerIDs.removeAll()
        preMultiSelectLayerID = nil
        preMultiSelectEffectID = nil
        guard wasMultiSelect, restoreSelection else { return }
        if let savedLayerID,
           let restored = activeComposition.layers.first(where: { $0.id == savedLayerID }) {
            selectedLayerID = restored.id
            if let savedEffectID, restored.effects.contains(where: { $0.id == savedEffectID }) {
                selectedEffectID = savedEffectID
            } else {
                selectedEffectID = nil
            }
        } else if selectedLayerID == nil {
            selectedLayerID = activeComposition.layers.first?.id
            selectedEffectID = nil
        }
    }

    public func toggleLayerMultiSelection(_ id: UUID) {
        guard isTimelineMultiSelectMode, activeComposition.layers.contains(where: { $0.id == id }) else { return }
        if !selectedLayerIDs.insert(id).inserted { selectedLayerIDs.remove(id) }
    }

    public var canCreateCompoundClip: Bool { isTimelineMultiSelectMode && selectedLayerIDs.count >= 2 }

    public func createCompoundClipFromSelection() {
        guard canCreateCompoundClip else { return }
        let ids = selectedLayerIDs
        var wrapper: UUID?
        document.mutate(label: "建立複合片段") { wrapper = $0.createCompoundClip(selected: ids) }
        guard let wrapper else { return }
        for id in ids { invalidatePrebakeUIState(for: id) }
        exitTimelineMultiSelectMode(restoreSelection: false)
        documentRevision &+= 1
        selectedLayerID = wrapper
        selectedEffectID = nil
        syncAudioWaveformStateAfterStateChange()
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func enterCompound(_ layer: Layer) {
        guard !isTimelineMultiSelectMode, case let .precomp(id) = layer.payload,
              id != activeComposition.id, !compositionNavigationStack.contains(where: { $0.id == id }),
              let child = project.compositions.first(where: { $0.id == id }) else { return }
        let time = ClipTimeMap(layer, duration: child.duration.seconds).childTime(at: playheadTime)
        compositionNavigationStack.append((activeComposition.id, playheadTime, layer.id))
        navigate(id, time: time, selection: child.layers.first?.id)
    }

    public func leaveCompound() {
        guard let previous = compositionNavigationStack.popLast() else { return }
        navigate(previous.id, time: previous.time, selection: previous.layer)
    }

    private func navigate(_ id: UUID, time: RationalTime, selection: UUID?) {
        pause()
        endSpeedEdit()
        exitTimelineMultiSelectMode(restoreSelection: false)
        document.activateComposition(id)
        documentRevision &+= 1
        clearSelectedTimelineKeyframes()
        selectedLayerID = selection
        selectedEffectID = nil
        seek(to: time)
        waveformPeaks = []
        syncAudioWaveformStateAfterStateChange()
    }

    private func restoreNavigation() {
        exitTimelineMultiSelectMode()
        compositionNavigationStack.removeAll()
        var target = activeComposition.id
        var seen: Set<UUID> = [target]
        while let parent = project.compositions.first(where: { c in
            !seen.contains(c.id) && c.layers.contains { $0.payload == .precomp(compositionID: target) }
        }), let wrapper = parent.layers.first(where: { $0.payload == .precomp(compositionID: target) }) {
            compositionNavigationStack.insert((parent.id, wrapper.inPoint, wrapper.id), at: 0)
            target = parent.id
            seen.insert(target)
        }
        seek(to: playheadTime)
    }

    public func waveform(for layer: Layer) -> [Float] {
        guard case let .audio(id, _) = layer.payload, !waveformPeaks.isEmpty else { return [] }
        let window = layer.sourceWindow
        let duration = project.assets.first { $0.id == id }?.duration?.seconds ?? (window.head + window.span)
        guard duration > 0 else { return [] }
        let map = ClipTimeMap(layer, duration: duration)
        let peaks = waveformPeaks
        return peaks.indices.map { i in
            let u = Double(i) / Double(max(1, peaks.count - 1))
            let source = map.source(at: layer.inPoint.seconds + u * layer.outputSpan)
            return peaks[min(peaks.count - 1, Int(source / duration * Double(peaks.count - 1)))]
        }
    }

    public func resetTransform(layerID: UUID) {
        let localPlayhead = playheadTime
        document.mutate(label: "重置幾何變換") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let localTime = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
            proj.compositions[cIdx].layers[lIdx].transform.position.staticValue = Vec2(x: 0, y: 0)
            proj.compositions[cIdx].layers[lIdx].transform.positionX.staticValue = 0
            proj.compositions[cIdx].layers[lIdx].transform.positionY.staticValue = 0
            proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = nil
            Self.applyAnchorPoint(Vec2(x: 0, y: 0), to: &proj.compositions[cIdx].layers[lIdx].transform, localTime: localTime)
            proj.compositions[cIdx].layers[lIdx].transform.scale.staticValue = Vec2(x: 100, y: 100)
            proj.compositions[cIdx].layers[lIdx].transform.scaleX.staticValue = 100
            proj.compositions[cIdx].layers[lIdx].transform.scaleY.staticValue = 100
            proj.compositions[cIdx].layers[lIdx].transform.rotation.staticValue = 0
            proj.compositions[cIdx].layers[lIdx].transform.opacity.staticValue = 100
        }
        lastScalarSnapKey = nil
        activeAnchorSnapPoint = nil
        clearActiveSnapGuides()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func resetCrop(layerID: UUID) {
        document.mutate(label: "重置素材裁切") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].transform.crop = .zero
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func centerLayerInCanvas(layerID: UUID) {
        let comp = activeComposition
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let time = playheadTime
        guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }

        let bounds = LayerTransformResolver.worldBounds(
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions,
            at: time
        )
        let worldDelta = Vec2(
            x: Double(comp.width) * 0.5 - bounds.centerX,
            y: Double(comp.height) * 0.5 - bounds.centerY
        )
        let localDelta = LayerTransformResolver.worldDeltaToLocalDelta(
            worldDelta,
            for: layer,
            in: comp.layers,
            at: time
        )
        let localTime = time - layer.startTime
        let curPos = layer.transform.evaluatedPosition(at: localTime)
        let targetPos = Vec2(x: curPos.x + localDelta.x, y: curPos.y + localDelta.y)

        document.mutate(label: "圖層置中") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            Self.applyPosition(targetPos, to: &proj.compositions[cIdx].layers[lIdx].transform, localTime: localTime)
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func fitLayerToCanvas(layerID: UUID, fill: Bool = false) {
        let comp = activeComposition
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let time = playheadTime
        guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }
        let selection = layer.subtitleLayout?.bounds

        let baseSize = LayerTransformResolver.baseFittedSize(
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions
        )
        let crop = layer.transform.crop
        let visible = selection?.intersection(CGRect(x: crop.left, y: crop.top,
                                                     width: 1 - crop.left - crop.right, height: 1 - crop.top - crop.bottom))
        let visibleW = max(1.0, baseSize.x * (visible?.width ?? max(0.05, 1.0 - crop.left - crop.right)))
        let visibleH = max(1.0, baseSize.y * (visible?.height ?? max(0.05, 1.0 - crop.top - crop.bottom)))

        let scaleX = Double(comp.width) / visibleW
        let scaleY = Double(comp.height) / visibleH
        let targetRatio = fill ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let targetPercent = (targetRatio * 100.0).clamped(to: 1.0...500.0)

        document.mutate(label: fill ? "填滿畫布" : "貼合畫布") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let localTime = time - proj.compositions[cIdx].layers[lIdx].startTime
            if !proj.compositions[cIdx].layers[lIdx].transform.separateScaleDimensions {
                proj.compositions[cIdx].layers[lIdx].transform.uniformScaleLocked = true
            }
            Self.applyScale(
                targetPercent,
                axis: .both,
                to: &proj.compositions[cIdx].layers[lIdx].transform,
                localTime: localTime
            )
            proj.compositions[cIdx].layers[lIdx].transform.rotation.staticValue = 0
            if let rotIdx = proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes.firstIndex(
                where: { abs($0.time.seconds - localTime.seconds) < 0.005 }
            ) {
                proj.compositions[cIdx].layers[lIdx].transform.rotation.keyframes[rotIdx].value = 0
            }

            var updatedComp = comp
            updatedComp.layers[lIdx].transform = proj.compositions[cIdx].layers[lIdx].transform
            let updatedLayer = updatedComp.layers[lIdx]
            let bounds = LayerTransformResolver.worldBounds(
                for: updatedLayer,
                in: updatedComp,
                assetsByID: assetsByID,
                allCompositions: proj.compositions,
                at: time
            )
            let worldDelta = Vec2(
                x: Double(updatedComp.width) * 0.5 - bounds.centerX,
                y: Double(updatedComp.height) * 0.5 - bounds.centerY
            )
            let localDelta = LayerTransformResolver.worldDeltaToLocalDelta(
                worldDelta,
                for: updatedLayer,
                in: updatedComp.layers,
                at: time
            )
            let curPos = updatedLayer.transform.evaluatedPosition(at: localTime)
            let targetPos = Vec2(x: curPos.x + localDelta.x, y: curPos.y + localDelta.y)
            Self.applyPosition(targetPos, to: &proj.compositions[cIdx].layers[lIdx].transform, localTime: localTime)
        }
        lastScalarSnapKey = nil
        clearActiveSnapGuides()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    // MARK: - Live Snap Guides & Transform Slider Snapping

    public func setActiveSnapGuides(_ guides: [ViewportSnapGuide], triggerHapticOnNew: Bool = true) {
        let nextSet = Set(guides)
        if triggerHapticOnNew && !nextSet.isEmpty && !nextSet.isSubset(of: lastSnapGuideKeys) {
            triggerLightSnapHaptic()
        }
        lastSnapGuideKeys = nextSet
        if activeSnapGuides != guides {
            activeSnapGuides = guides
        }
    }

    public func clearActiveSnapGuides() {
        lastSnapGuideKeys = []
        if !activeSnapGuides.isEmpty {
            activeSnapGuides = []
        }
    }

    public func beginTransformSliderEdit(label: String) {
        isTransformSliderEditing = true
        lastScalarSnapKey = nil
        document.beginContinuousEdit(label: label)
    }

    public func endTransformSliderEdit() {
        clearActiveSnapGuides()
        lastScalarSnapKey = nil
        activeAnchorSnapPoint = nil
        isActivelyRotating = false
        isTransformSliderEditing = false
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func updatePositionAxisWithSnap(layerID: UUID, isY: Bool, rawValue: Double) {
        guard rawValue.isFinite else { return }
        let comp = activeComposition
        guard let lIdx = comp.layers.firstIndex(where: { $0.id == layerID }) else { return }

        let time = playheadTime
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        var candidateComp = comp
        let localTime = time - candidateComp.layers[lIdx].startTime
        let curPos = candidateComp.layers[lIdx].transform.evaluatedPosition(at: localTime)
        let rawPos = Vec2(x: isY ? curPos.x : rawValue, y: isY ? rawValue : curPos.y)
        Self.applyPositionAxis(
            rawValue,
            isY: isY,
            to: &candidateComp.layers[lIdx].transform,
            localTime: localTime
        )

        var finalPos = rawPos
        var didModifyBothAxes = false

        if isCanvasSnapEnabled {
            let compW = max(1.0, Double(comp.width))
            let compH = max(1.0, Double(comp.height))
            let candidateBounds = LayerTransformResolver.worldBounds(
                for: candidateComp.layers[lIdx],
                in: candidateComp,
                assetsByID: assetsByID,
                allCompositions: project.compositions,
                at: time
            )
            let threshold = max(22.0, (isY ? compH : compW) * 0.018)
            let snapResult = ViewportSnapEngine.snap(
                bounds: candidateBounds,
                compositionWidth: compW,
                compositionHeight: compH,
                threshold: threshold
            )
            let axisWorldDelta = isY
                ? Vec2(x: 0.0, y: snapResult.deltaY)
                : Vec2(x: snapResult.deltaX, y: 0.0)
            let axisGuides = snapResult.activeGuides.filter {
                isY ? ($0.axis == .horizontal) : ($0.axis == .vertical)
            }
            if axisWorldDelta.x != 0.0 || axisWorldDelta.y != 0.0 {
                let localDelta = LayerTransformResolver.worldDeltaToLocalDelta(
                    axisWorldDelta,
                    for: candidateComp.layers[lIdx],
                    in: candidateComp.layers,
                    at: time
                )
                finalPos = Vec2(x: rawPos.x + localDelta.x, y: rawPos.y + localDelta.y)
                didModifyBothAxes = isY ? (abs(localDelta.x) > 1e-9) : (abs(localDelta.y) > 1e-9)
            }
            lastScalarSnapKey = nil
            setActiveSnapGuides(axisGuides)
        } else {
            lastScalarSnapKey = nil
            clearActiveSnapGuides()
        }

        applyTransformSliderMutation(label: isY ? "調整位置 Y" : "調整位置 X") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let idx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let lt = time - proj.compositions[cIdx].layers[idx].startTime
            if didModifyBothAxes {
                Self.applyPosition(finalPos, to: &proj.compositions[cIdx].layers[idx].transform, localTime: lt)
            } else {
                Self.applyPositionAxis(
                    isY ? finalPos.y : finalPos.x,
                    isY: isY,
                    to: &proj.compositions[cIdx].layers[idx].transform,
                    localTime: lt
                )
            }
        }
    }

    public func updateScaleWithSnap(layerID: UUID, axis: ScaleSnapAxis, rawPercent: Double) {
        guard rawPercent.isFinite else { return }
        let clampedRaw = rawPercent.clamped(to: 0.0...500.0)
        let comp = activeComposition
        guard let lIdx = comp.layers.firstIndex(where: { $0.id == layerID }) else { return }

        let time = playheadTime
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let allComps = project.compositions
        let baseLayer = comp.layers[lIdx]
        let localTime = time - baseLayer.startTime

        var finalPercent = clampedRaw

        if isCanvasSnapEnabled {
            let compW = max(1.0, Double(comp.width))
            let compH = max(1.0, Double(comp.height))
            let threshX = max(22.0, compW * 0.018)
            let threshY = max(22.0, compH * 0.018)

            func boundsForScale(_ pct: Double) -> LayerBounds {
                var candidateComp = comp
                Self.applyScale(
                    pct,
                    axis: axis,
                    to: &candidateComp.layers[lIdx].transform,
                    localTime: localTime
                )
                return LayerTransformResolver.worldBounds(
                    for: candidateComp.layers[lIdx],
                    in: candidateComp,
                    assetsByID: assetsByID,
                    allCompositions: allComps,
                    at: time
                )
            }

            let probePct = clampedRaw >= 499.0 ? max(0.0, clampedRaw - 1.0) : min(500.0, clampedRaw + 1.0)
            let deltaPct = probePct - clampedRaw
            let b0 = boundsForScale(clampedRaw)
            let b1 = boundsForScale(probePct)

            var edgeChecks: [(edge0: Double, edge1: Double, target: Double, thresholdPx: Double)] = []
            if axis == .x || axis == .both {
                edgeChecks.append((b0.minX, b1.minX, 0.0, threshX))
                edgeChecks.append((b0.maxX, b1.maxX, compW, threshX))
            }
            if axis == .y || axis == .both {
                edgeChecks.append((b0.minY, b1.minY, 0.0, threshY))
                edgeChecks.append((b0.maxY, b1.maxY, compH, threshY))
            }

            var bestEdgePct: Double?
            var bestPctDiff = Double.greatestFiniteMagnitude
            if abs(deltaPct) > 1e-6 {
                for check in edgeChecks {
                    guard abs(check.target - check.edge0) <= check.thresholdPx else { continue }
                    let deriv = (check.edge1 - check.edge0) / deltaPct
                    guard abs(deriv) > 1e-4 else { continue }
                    let exactPct = (clampedRaw + (check.target - check.edge0) / deriv).clamped(to: 0.0...500.0)
                    let pctDiff = abs(exactPct - clampedRaw)
                    if pctDiff <= 8.0 && pctDiff < bestPctDiff {
                        bestPctDiff = pctDiff
                        bestEdgePct = exactPct
                    }
                }
            }

            var didSnapEdge = false
            if let candidatePct = bestEdgePct {
                let snappedBounds = boundsForScale(candidatePct)
                let snapCheck = ViewportSnapEngine.snap(
                    bounds: snappedBounds,
                    compositionWidth: compW,
                    compositionHeight: compH,
                    threshold: 1.5
                )
                let allowedKinds: Set<ViewportSnapGuide.Kind>
                switch axis {
                case .x:
                    allowedKinds = [.leftEdge, .rightEdge]
                case .y:
                    allowedKinds = [.topEdge, .bottomEdge]
                case .both:
                    allowedKinds = [.leftEdge, .rightEdge, .topEdge, .bottomEdge]
                }
                let edgeGuides = snapCheck.activeGuides.filter { allowedKinds.contains($0.kind) }
                if !edgeGuides.isEmpty {
                    finalPercent = candidatePct
                    lastScalarSnapKey = nil
                    setActiveSnapGuides(edgeGuides)
                    didSnapEdge = true
                }
            }

            if !didSnapEdge {
                if abs(clampedRaw - 100.0) <= 2.5 {
                    finalPercent = 100.0
                    let axisSuffix: String
                    switch axis {
                    case .both: axisSuffix = "both"
                    case .x: axisSuffix = "x"
                    case .y: axisSuffix = "y"
                    }
                    let key = "scale100_\(axisSuffix)"
                    if lastScalarSnapKey != key {
                        triggerLightSnapHaptic()
                        lastScalarSnapKey = key
                    }
                    clearActiveSnapGuides()
                } else {
                    lastScalarSnapKey = nil
                    clearActiveSnapGuides()
                }
            }
        } else {
            lastScalarSnapKey = nil
            clearActiveSnapGuides()
        }

        let label: String
        switch axis {
        case .both: label = "調整縮放"
        case .x: label = "調整縮放 X"
        case .y: label = "調整縮放 Y"
        }

        applyTransformSliderMutation(label: label) { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let idx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let lt = time - proj.compositions[cIdx].layers[idx].startTime
            Self.applyScale(
                finalPercent,
                axis: axis,
                to: &proj.compositions[cIdx].layers[idx].transform,
                localTime: lt
            )
        }
    }

    public func updateRotationWithSnap(layerID: UUID, rawDegrees: Double) {
        guard rawDegrees.isFinite else { return }
        let time = playheadTime
        clearActiveSnapGuides()

        var finalDegrees = rawDegrees
        if isCanvasSnapEnabled {
            let nearestStep = (rawDegrees / 45.0).rounded() * 45.0
            if nearestStep >= -360.0 && nearestStep <= 360.0 && abs(rawDegrees - nearestStep) <= 4.0 {
                finalDegrees = nearestStep
                let key = "rot_\(Int(nearestStep.rounded()))"
                if lastScalarSnapKey != key {
                    triggerLightSnapHaptic()
                    lastScalarSnapKey = key
                }
            } else {
                lastScalarSnapKey = nil
            }
        } else {
            lastScalarSnapKey = nil
        }

        applyTransformSliderMutation(label: "調整旋轉") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let idx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let lt = time - proj.compositions[cIdx].layers[idx].startTime
            if proj.compositions[cIdx].layers[idx].transform.rotation.keyframes.isEmpty {
                proj.compositions[cIdx].layers[idx].transform.rotation.staticValue = finalDegrees
            } else if let kfIdx = proj.compositions[cIdx].layers[idx].transform.rotation.keyframes.firstIndex(
                where: { abs($0.time.seconds - lt.seconds) < 0.005 }
            ) {
                proj.compositions[cIdx].layers[idx].transform.rotation.keyframes[kfIdx].value = finalDegrees
                proj.compositions[cIdx].layers[idx].transform.rotation.staticValue = finalDegrees
            } else {
                let newKf = Keyframe(time: lt, value: finalDegrees, interpolation: .bezier)
                proj.compositions[cIdx].layers[idx].transform.rotation.upsertKeyframe(newKf)
                proj.compositions[cIdx].layers[idx].transform.rotation.staticValue = finalDegrees
            }
        }
    }

    public func beginLayerPositionDrag(layerID: UUID) {
        _ = layerID
        document.beginContinuousEdit(label: "拖曳圖層位置")
    }

    public func updateLayerPositionDuringDrag(layerID: UUID, newPosition: Vec2) {
        let localPlayhead = playheadTime
        document.applyContinuousEdit { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let localTime = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
            Self.applyPosition(newPosition, to: &proj.compositions[cIdx].layers[lIdx].transform, localTime: localTime)
        }
        documentRevision &+= 1
    }

    public func endLayerPositionDrag() {
        clearActiveSnapGuides()
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    // MARK: - Rotation Anchor Point (Customizable with 9-Point Snap & Viewport Clamping)

    public func rotationAnchorInCanvas(for layer: Layer) -> Vec2 {
        let comp = activeComposition
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let worldPt = LayerTransformResolver.rotationAnchorInWorld(
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions,
            at: playheadTime
        )
        return LayerTransformResolver.clampedAnchorToComposition(
            worldPt,
            compositionWidth: Double(comp.width),
            compositionHeight: Double(comp.height)
        )
    }

    public func mediaAnchorSnapPoints(for layer: Layer) -> [AnchorSnapPoint] {
        let comp = activeComposition
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        return LayerTransformResolver.mediaAnchorSnapPoints(
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions,
            at: playheadTime
        )
    }

    public func isRotationAnchorAtMediaCenter(for layer: Layer) -> Bool {
        let localTime = playheadTime - layer.startTime
        if layer.type == .text { return layer.followsSubtitleCenter }
        let anchor = layer.transform.anchorPoint.evaluate(at: localTime)
        return abs(anchor.x) < 1e-2 && abs(anchor.y) < 1e-2
    }

    public func beginAnchorPointDrag(layerID: UUID) {
        _ = layerID
        lastScalarSnapKey = nil
        activeAnchorSnapPoint = nil
        document.beginContinuousEdit(label: "調整旋轉錨點")
    }

    public func updateAnchorPointDuringDrag(
        layerID: UUID,
        rawCanvasPoint: Vec2,
        snapThresholdCompPx: Double
    ) {
        let comp = activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let localPlayhead = playheadTime
        guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }

        let targetPoint: Vec2
        if isCanvasSnapEnabled {
            let targets = LayerTransformResolver.mediaAnchorSnapPoints(
                for: layer,
                in: comp,
                assetsByID: assetsByID,
                allCompositions: project.compositions,
                at: localPlayhead
            )
            let snapResult = AnchorSnapEngine.snap2D(
                point: rawCanvasPoint,
                targets: targets,
                compositionWidth: compW,
                compositionHeight: compH,
                threshold: snapThresholdCompPx
            )
            targetPoint = snapResult.point
            if let snapped = snapResult.snappedTarget {
                let key = "anchor_\(snapped.kind.rawValue)"
                if lastScalarSnapKey != key {
                    triggerLightSnapHaptic()
                    lastScalarSnapKey = key
                }
                activeAnchorSnapPoint = snapped
            } else {
                lastScalarSnapKey = nil
                activeAnchorSnapPoint = nil
            }
        } else {
            targetPoint = LayerTransformResolver.clampedAnchorToComposition(
                rawCanvasPoint,
                compositionWidth: compW,
                compositionHeight: compH
            )
            lastScalarSnapKey = nil
            activeAnchorSnapPoint = nil
        }

        let resolved = LayerTransformResolver.resolveAnchorMove(
            toWorldPoint: targetPoint,
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions,
            at: localPlayhead
        )
        let rotDeg = layer.transform.rotation.evaluate(at: localPlayhead - layer.startTime)
        let needsPositionComp = abs(rotDeg) >= 1e-6 || layer.type == .text

        document.applyContinuousEdit { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let localTime = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
            if layer.type == .text { proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = true }
            Self.applyAnchorPoint(
                resolved.anchorPoint,
                to: &proj.compositions[cIdx].layers[lIdx].transform,
                localTime: localTime
            )
            if needsPositionComp {
                Self.applyPosition(
                    resolved.position,
                    to: &proj.compositions[cIdx].layers[lIdx].transform,
                    localTime: localTime
                )
            }
        }
        documentRevision &+= 1
    }

    public func endAnchorPointDrag() {
        activeAnchorSnapPoint = nil
        lastScalarSnapKey = nil
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func updateRotationAnchorAxisWithSnap(
        layerID: UUID,
        isY: Bool,
        rawValue: Double
    ) {
        guard rawValue.isFinite else { return }
        let comp = activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let localPlayhead = playheadTime
        guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }

        let currentCanvas = rotationAnchorInCanvas(for: layer)
        let targetPoint: Vec2
        if isCanvasSnapEnabled {
            let targets = LayerTransformResolver.mediaAnchorSnapPoints(
                for: layer,
                in: comp,
                assetsByID: assetsByID,
                allCompositions: project.compositions,
                at: localPlayhead
            )
            let threshold = max(6.0, (isY ? compH : compW) * 0.014)
            let snapResult = AnchorSnapEngine.snapAxis(
                currentPoint: currentCanvas,
                isY: isY,
                rawValue: rawValue,
                targets: targets,
                compositionWidth: compW,
                compositionHeight: compH,
                threshold: threshold
            )
            targetPoint = snapResult.point
            if let snapped = snapResult.snappedTarget {
                let key = "anchor_axis_\(isY ? "y" : "x")_\(snapped.kind.rawValue)"
                if lastScalarSnapKey != key {
                    triggerLightSnapHaptic()
                    lastScalarSnapKey = key
                }
                activeAnchorSnapPoint = snapped
            } else {
                lastScalarSnapKey = nil
                activeAnchorSnapPoint = nil
            }
        } else {
            let candidate = isY
                ? Vec2(x: currentCanvas.x, y: rawValue)
                : Vec2(x: rawValue, y: currentCanvas.y)
            targetPoint = LayerTransformResolver.clampedAnchorToComposition(
                candidate,
                compositionWidth: compW,
                compositionHeight: compH
            )
            lastScalarSnapKey = nil
            activeAnchorSnapPoint = nil
        }

        let resolved = LayerTransformResolver.resolveAnchorMove(
            toWorldPoint: targetPoint,
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions,
            at: localPlayhead
        )
        let rotDeg = layer.transform.rotation.evaluate(at: localPlayhead - layer.startTime)
        let needsPositionComp = abs(rotDeg) >= 1e-6 || layer.type == .text

        applyTransformSliderMutation(label: isY ? "調整旋轉錨點 Y" : "調整旋轉錨點 X") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let localTime = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
            if layer.type == .text { proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = true }
            Self.applyAnchorPoint(
                resolved.anchorPoint,
                to: &proj.compositions[cIdx].layers[lIdx].transform,
                localTime: localTime
            )
            if needsPositionComp {
                Self.applyPosition(
                    resolved.position,
                    to: &proj.compositions[cIdx].layers[lIdx].transform,
                    localTime: localTime
                )
            }
        }
    }

    public func setRotationAnchorManual(layerID: UUID, x: Double?, y: Double?) {
        let comp = activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let localPlayhead = playheadTime
        guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }

        let currentCanvas = rotationAnchorInCanvas(for: layer)
        let nextX = (x?.isFinite == true ? x! : currentCanvas.x).clamped(to: 0.0...compW)
        let nextY = (y?.isFinite == true ? y! : currentCanvas.y).clamped(to: 0.0...compH)
        let targetPoint = Vec2(x: nextX, y: nextY)

        let resolved = LayerTransformResolver.resolveAnchorMove(
            toWorldPoint: targetPoint,
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: project.compositions,
            at: localPlayhead
        )
        let rotDeg = layer.transform.rotation.evaluate(at: localPlayhead - layer.startTime)
        let needsPositionComp = abs(rotDeg) >= 1e-6 || layer.type == .text

        document.mutate(label: "手動設定旋轉錨點") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let localTime = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
            if layer.type == .text { proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = true }
            Self.applyAnchorPoint(
                resolved.anchorPoint,
                to: &proj.compositions[cIdx].layers[lIdx].transform,
                localTime: localTime
            )
            if needsPositionComp {
                Self.applyPosition(
                    resolved.position,
                    to: &proj.compositions[cIdx].layers[lIdx].transform,
                    localTime: localTime
                )
            }
        }
        activeAnchorSnapPoint = nil
        lastScalarSnapKey = nil
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func resetRotationAnchor(layerID: UUID) {
        let comp = activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
        let localPlayhead = playheadTime
        guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }

        let localTime = localPlayhead - layer.startTime
        let rotDeg = layer.transform.rotation.evaluate(at: localTime)

        if let center = layer.subtitleLayout?.center {
            let mapped = LayerTransformResolver.localMatrix(for: layer, at: localPlayhead).transformPoint(center)
            let position = Vec2(x: mapped.x - center.x, y: mapped.y - center.y)
            document.mutate(label: "重置文字錨點") { proj in
                guard let c = Self.activeCompositionIndex(in: proj),
                      let i = proj.compositions[c].layers.firstIndex(where: { $0.id == layerID }) else { return }
                var transform = proj.compositions[c].layers[i].transform
                transform.customTextAnchor = nil
                Self.applyAnchorPoint(transform.anchorPoint.keyframes.isEmpty ? Vec2(x: 0, y: 0) : center,
                                      to: &transform, localTime: localTime)
                Self.applyPosition(position, to: &transform, localTime: localTime)
                proj.compositions[c].layers[i].transform = transform
            }
        } else if abs(rotDeg) < 1e-6 {
            document.mutate(label: "重置旋轉錨點") { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj),
                      let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                    return
                }
                let lt = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
                Self.applyAnchorPoint(Vec2(x: 0, y: 0), to: &proj.compositions[cIdx].layers[lIdx].transform, localTime: lt)
            }
        } else {
            let sourceSize = LayerTransformResolver.logicalSize(
                for: layer,
                in: comp,
                assetsByID: assetsByID,
                allCompositions: project.compositions
            )
            let contentMatrix = LayerTransformResolver.contentToWorldMatrix(
                for: layer,
                in: comp,
                sourceSize: sourceSize,
                at: localPlayhead
            )
            let uncroppedCenter = contentMatrix.transformPoint(
                Vec2(x: sourceSize.x * 0.5, y: sourceSize.y * 0.5)
            )
            let clampedCenter = LayerTransformResolver.clampedAnchorToComposition(
                uncroppedCenter,
                compositionWidth: compW,
                compositionHeight: compH
            )
            let resolved = LayerTransformResolver.resolveAnchorMove(
                toWorldPoint: clampedCenter,
                for: layer,
                in: comp,
                assetsByID: assetsByID,
                allCompositions: project.compositions,
                at: localPlayhead
            )
            document.mutate(label: "重置旋轉錨點") { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj),
                      let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                    return
                }
                let lt = localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime
                Self.applyAnchorPoint(
                    resolved.anchorPoint,
                    to: &proj.compositions[cIdx].layers[lIdx].transform,
                    localTime: lt
                )
                Self.applyPosition(
                    resolved.position,
                    to: &proj.compositions[cIdx].layers[lIdx].transform,
                    localTime: lt
                )
            }
        }
        activeAnchorSnapPoint = nil
        lastScalarSnapKey = nil
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func beginLayerTimelineDrag(layerID: UUID) {
        invalidatePrebakeUIState(for: layerID)
        isLayerTimelineDragging = true
        document.beginContinuousEdit(label: "移動素材片段")
    }

    public func updateLayerTimelineTiming(
        layerID: UUID,
        inPoint: RationalTime,
        outPoint: RationalTime,
        startTime: RationalTime
    ) {
        guard outPoint > inPoint else { return }
        document.applyContinuousEdit { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let delta = startTime - proj.compositions[cIdx].layers[lIdx].startTime
            proj.compositions[cIdx].layers[lIdx].shiftClip(by: delta)
            proj.compositions[cIdx].layers[lIdx].inPoint = inPoint
            proj.compositions[cIdx].layers[lIdx].outPoint = outPoint
            if outPoint > proj.compositions[cIdx].duration {
                proj.compositions[cIdx].duration = outPoint
            }
        }
        documentRevision &+= 1
    }

    public func endLayerTimelineDrag(layerID: UUID, rowDelta: Int = 0) {
        isLayerTimelineDragging = false
        if rowDelta != 0 {
            document.applyContinuousEdit { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj),
                      let currentIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                    return
                }
                let count = proj.compositions[cIdx].layers.count
                let targetIdx = min(max(0, currentIdx + rowDelta), count - 1)
                guard targetIdx != currentIdx else { return }
                let moved = proj.compositions[cIdx].layers.remove(at: currentIdx)
                proj.compositions[cIdx].layers.insert(moved, at: targetIdx)
            }
        }
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    // MARK: - Layer Trim, Timing & Composition Duration

    public func trimBounds(for layer: Layer) -> (minIn: Double, maxOut: Double?) {
        Self.trimBounds(for: layer, assets: project.assets)
    }

    public func beginLayerTrim(layerID: UUID) {
        invalidatePrebakeUIState(for: layerID)
        isLayerTrimming = true
        document.beginContinuousEdit(label: "調整素材長度")
    }

    public func updateLayerTrimDuringDrag(
        layerID: UUID,
        inPoint: RationalTime,
        outPoint: RationalTime,
        allowExtendComposition: Bool = true
    ) {
        var didInvalidatePrebake = false
        if isLayerTrimming {
            document.applyContinuousEdit { proj in
                didInvalidatePrebake = Self.applyClampedLayerTiming(
                    in: &proj,
                    layerID: layerID,
                    inPoint: inPoint,
                    outPoint: outPoint,
                    allowExtendComposition: allowExtendComposition
                )
            }
            if didInvalidatePrebake {
                invalidatePrebakeUIState(for: layerID)
            }
            documentRevision &+= 1
        } else {
            let didChange = document.mutate(label: "調整素材長度") { proj in
                didInvalidatePrebake = Self.applyClampedLayerTiming(
                    in: &proj,
                    layerID: layerID,
                    inPoint: inPoint,
                    outPoint: outPoint,
                    allowExtendComposition: allowExtendComposition
                )
            }
            if didInvalidatePrebake {
                invalidatePrebakeUIState(for: layerID)
            }
            if didChange {
                documentRevision &+= 1
                syncCurrentProjectInLobby()
                scheduleAutoSave()
            }
        }
    }

    public func endLayerTrim(layerID: UUID) {
        _ = layerID
        isLayerTrimming = false
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func setLayerTiming(
        layerID: UUID,
        inPoint: RationalTime,
        outPoint: RationalTime,
        label: String = "調整圖層長度"
    ) {
        var didInvalidatePrebake = false
        let didChange = document.mutate(label: label) { proj in
            didInvalidatePrebake = Self.applyClampedLayerTiming(
                in: &proj,
                layerID: layerID,
                inPoint: inPoint,
                outPoint: outPoint,
                allowExtendComposition: true
            )
        }
        if didInvalidatePrebake {
            invalidatePrebakeUIState(for: layerID)
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func matchLayerToCompositionDuration(layerID: UUID) {
        var didInvalidatePrebake = false
        let didChange = document.mutate(label: "貼齊合成全長") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let layerType = proj.compositions[cIdx].layers[lIdx].type
            switch layerType {
            case .solid, .image, .shape, .text, .adjustment, .null:
                proj.compositions[cIdx].layers[lIdx].startTime = .zero
            case .video, .audio, .precomp:
                break
            }
            let compDuration = proj.compositions[cIdx].duration
            didInvalidatePrebake = Self.applyClampedLayerTiming(
                in: &proj,
                layerID: layerID,
                inPoint: .zero,
                outPoint: compDuration,
                allowExtendComposition: false
            )
        }
        if didInvalidatePrebake {
            invalidatePrebakeUIState(for: layerID)
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func matchLayerToContentEnd(layerID: UUID) {
        var didInvalidatePrebake = false
        let didChange = document.mutate(label: "對齊片段尾端") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let comp = proj.compositions[cIdx]
            let layer = comp.layers[lIdx]
            let otherMaxOut = comp.layers
                .filter { $0.id != layerID }
                .map(\.outPoint)
                .max()
            let targetEnd = otherMaxOut ?? comp.duration
            if targetEnd > proj.compositions[cIdx].duration {
                proj.compositions[cIdx].duration = targetEnd
            }
            let minDuration = max(0.05, 1.0 / max(1.0, comp.fps))
            let targetIn: RationalTime = (layer.inPoint.seconds + minDuration <= targetEnd.seconds)
                ? layer.inPoint
                : .zero
            didInvalidatePrebake = Self.applyClampedLayerTiming(
                in: &proj,
                layerID: layerID,
                inPoint: targetIn,
                outPoint: targetEnd,
                allowExtendComposition: true
            )
        }
        if didInvalidatePrebake {
            invalidatePrebakeUIState(for: layerID)
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func updateCompositionDuration(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let clamped = seconds.clamped(to: TimelineSnapEngine.durationRange)
        let newDuration = RationalTime.fromSeconds(clamped)
        guard newDuration != activeComposition.duration else { return }
        pause()
        let didChange = document.mutate(label: "調整合成時長") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj) else { return }
            proj.compositions[cIdx].duration = newDuration
        }
        if playheadTime > newDuration {
            playheadTime = newDuration
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func updateExportSettings(_ update: (inout ExportSettings) -> Void) {
        document.mutate(label: "更新匯出設定") { proj in
            update(&proj.globalExportSettings)
            let clamped = min(
                max(proj.globalExportSettings.customBitrateKbps, ExportSettings.minVideoBitrateKbps),
                ExportSettings.maxVideoBitrateKbps
            )
            proj.globalExportSettings.customBitrateKbps = clamped
            proj.globalExportSettings.bitrateMbps = Double(clamped) / 1000.0
            proj.globalExportSettings.codec = proj.globalExportSettings.codec.normalizedForMP4
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    func triggerLightSnapHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    private func applyTransformSliderMutation(label: String, _ mutation: (inout Project) -> Void) {
        if isTransformSliderEditing {
            document.applyContinuousEdit(mutation)
            documentRevision &+= 1
        } else {
            let didChange = document.mutate(label: label, mutation)
            if didChange {
                documentRevision &+= 1
                syncCurrentProjectInLobby()
                scheduleAutoSave()
            }
        }
    }

    private static func trimBounds(for layer: Layer, assets: [AssetReference]) -> (minIn: Double, maxOut: Double?) {
        switch layer.payload {
        case let .video(_, sourceDuration):
            if layer.timeRemap == nil || layer.timeRemap?.mode == .disabled {
                let stretch = max(1e-4, abs(layer.stretch))
                let start = layer.startTime.seconds
                let dur = max(0.05, sourceDuration.seconds)
                let minIn = max(0.0, start)
                let maxOut = max(minIn + 0.05, start + dur * stretch)
                return (minIn: minIn, maxOut: maxOut)
            }
            return (minIn: 0.0, maxOut: nil)

        case let .audio(assetID, _):
            if !layer.usesCurve, let assetDur = assets.first(where: { $0.id == assetID })?.duration, assetDur.seconds > 0.05 {
                let stretch = max(1e-4, abs(layer.stretch))
                let start = layer.startTime.seconds
                let minIn = max(0.0, start)
                let maxOut = max(minIn + 0.05, start + assetDur.seconds * stretch)
                return (minIn: minIn, maxOut: maxOut)
            }
            return (minIn: 0.0, maxOut: nil)

        case .solid, .image, .shape, .text, .adjustment, .null, .precomp:
            return (minIn: 0.0, maxOut: nil)
        }
    }

    private static func applyClampedLayerTiming(
        in proj: inout Project,
        layerID: UUID,
        inPoint: RationalTime,
        outPoint: RationalTime,
        allowExtendComposition: Bool
    ) -> Bool {
        guard inPoint.seconds.isFinite && outPoint.seconds.isFinite,
              let cIdx = Self.activeCompositionIndex(in: proj),
              let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
            return false
        }

        let comp = proj.compositions[cIdx]
        let layer = comp.layers[lIdx]
        let minDuration = max(0.05, 1.0 / max(1.0, comp.fps))
        let bounds = Self.trimBounds(for: layer, assets: proj.assets)
        let upperLimit = bounds.maxOut ?? max(600.0, comp.duration.seconds, layer.outPoint.seconds)

        var clampedIn = max(bounds.minIn, inPoint.seconds)
        var clampedOut = min(upperLimit, outPoint.seconds)

        if clampedOut < clampedIn + minDuration {
            let inDelta = abs(inPoint.seconds - layer.inPoint.seconds)
            let outDelta = abs(outPoint.seconds - layer.outPoint.seconds)
            if inDelta > outDelta {
                clampedIn = max(bounds.minIn, clampedOut - minDuration)
                if clampedOut < clampedIn + minDuration {
                    clampedOut = min(upperLimit, clampedIn + minDuration)
                }
            } else {
                clampedOut = min(upperLimit, clampedIn + minDuration)
                if clampedOut < clampedIn + minDuration {
                    clampedIn = max(bounds.minIn, clampedOut - minDuration)
                }
            }
        }

        let newIn = RationalTime.fromSeconds(clampedIn)
        let newOut = RationalTime.fromSeconds(clampedOut)
        guard newOut > newIn else { return false }

        let timingChanged = (newIn != layer.inPoint || newOut != layer.outPoint)
        if layer.usesCurve {
            let w = layer.sourceWindow
            let rate = w.span / layer.outputSpan
            let offset = layer.isReversed ? layer.outPoint - newOut : newIn - layer.inPoint
            proj.compositions[cIdx].layers[lIdx].timeRemap?.sourceHead = max(0, w.head + offset.seconds * rate)
            proj.compositions[cIdx].layers[lIdx].timeRemap?.sourceSpan = (newOut - newIn).seconds * rate
        }
        proj.compositions[cIdx].layers[lIdx].inPoint = newIn
        proj.compositions[cIdx].layers[lIdx].outPoint = newOut
        if allowExtendComposition && newOut > proj.compositions[cIdx].duration {
            proj.compositions[cIdx].duration = newOut
        }

        if timingChanged,
           proj.compositions[cIdx].layers[lIdx].type == .video,
           proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey != nil {
            proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
            return true
        }
        return false
    }

    private static func closestKeyframeIndex<T>(
        in keyframes: [Keyframe<T>],
        to localTime: RationalTime,
        tolerance: Double
    ) -> Int? {
        var bestIdx: Int?
        var bestDist = tolerance
        let targetSec = localTime.seconds
        for (idx, kf) in keyframes.enumerated() {
            let dist = abs(kf.time.seconds - targetSec)
            if dist <= bestDist {
                bestDist = dist
                bestIdx = idx
            }
        }
        return bestIdx
    }

    private static func applyAnchorPoint(
        _ newAnchor: Vec2,
        to transform: inout TransformState,
        localTime: RationalTime,
        tolerance: Double = 0.005
    ) {
        if transform.anchorPoint.keyframes.isEmpty {
            transform.anchorPoint.staticValue = newAnchor
        } else if let idx = closestKeyframeIndex(in: transform.anchorPoint.keyframes, to: localTime, tolerance: tolerance) {
            transform.anchorPoint.keyframes[idx].value = newAnchor
            transform.anchorPoint.staticValue = newAnchor
        } else {
            transform.anchorPoint.upsertKeyframe(Keyframe(time: localTime, value: newAnchor, interpolation: .bezier))
            transform.anchorPoint.staticValue = newAnchor
        }
    }

    private static func applyPosition(
        _ newPos: Vec2,
        to transform: inout TransformState,
        localTime: RationalTime,
        tolerance: Double = 0.005
    ) {
        applyPositionAxis(newPos.x, isY: false, to: &transform, localTime: localTime, tolerance: tolerance)
        applyPositionAxis(newPos.y, isY: true, to: &transform, localTime: localTime, tolerance: tolerance)
    }

    private static func applyPositionAxis(
        _ value: Double,
        isY: Bool,
        to transform: inout TransformState,
        localTime: RationalTime,
        tolerance: Double = 0.005
    ) {
        if transform.separateDimensions {
            if isY {
                if transform.positionY.keyframes.isEmpty {
                    transform.positionY.staticValue = value
                } else if let idx = closestKeyframeIndex(in: transform.positionY.keyframes, to: localTime, tolerance: tolerance) {
                    transform.positionY.keyframes[idx].value = value
                    transform.positionY.staticValue = value
                } else {
                    transform.positionY.upsertKeyframe(Keyframe(time: localTime, value: value, interpolation: .bezier))
                    transform.positionY.staticValue = value
                }
            } else {
                if transform.positionX.keyframes.isEmpty {
                    transform.positionX.staticValue = value
                } else if let idx = closestKeyframeIndex(in: transform.positionX.keyframes, to: localTime, tolerance: tolerance) {
                    transform.positionX.keyframes[idx].value = value
                    transform.positionX.staticValue = value
                } else {
                    transform.positionX.upsertKeyframe(Keyframe(time: localTime, value: value, interpolation: .bezier))
                    transform.positionX.staticValue = value
                }
            }
        } else {
            if transform.position.keyframes.isEmpty {
                if isY {
                    transform.position.staticValue.y = value
                } else {
                    transform.position.staticValue.x = value
                }
            } else if let idx = closestKeyframeIndex(in: transform.position.keyframes, to: localTime, tolerance: tolerance) {
                if isY {
                    transform.position.keyframes[idx].value.y = value
                    transform.position.staticValue.y = value
                } else {
                    transform.position.keyframes[idx].value.x = value
                    transform.position.staticValue.x = value
                }
            } else {
                var currentVec = transform.position.evaluate(at: localTime)
                if isY {
                    currentVec.y = value
                    transform.position.staticValue.y = value
                } else {
                    currentVec.x = value
                    transform.position.staticValue.x = value
                }
                transform.position.upsertKeyframe(Keyframe(time: localTime, value: currentVec, interpolation: .bezier))
            }
        }
    }

    private static func applyScale(
        _ percent: Double,
        axis: ScaleSnapAxis,
        to transform: inout TransformState,
        localTime: RationalTime,
        tolerance: Double = 0.005
    ) {
        let clamped = percent.clamped(to: 0.0...500.0)
        switch axis {
        case .both:
            let vec = Vec2(x: clamped, y: clamped)
            if transform.scale.keyframes.isEmpty {
                transform.scale.staticValue = vec
            } else if let idx = closestKeyframeIndex(in: transform.scale.keyframes, to: localTime, tolerance: tolerance) {
                transform.scale.keyframes[idx].value = vec
                transform.scale.staticValue = vec
            } else {
                transform.scale.upsertKeyframe(Keyframe(time: localTime, value: vec, interpolation: .bezier))
                transform.scale.staticValue = vec
            }
            transform.scaleX.staticValue = clamped
            transform.scaleY.staticValue = clamped
            if transform.separateScaleDimensions {
                if let idx = closestKeyframeIndex(in: transform.scaleX.keyframes, to: localTime, tolerance: tolerance) {
                    transform.scaleX.keyframes[idx].value = clamped
                } else if !transform.scaleX.keyframes.isEmpty {
                    transform.scaleX.upsertKeyframe(Keyframe(time: localTime, value: clamped, interpolation: .bezier))
                }
                if let idx = closestKeyframeIndex(in: transform.scaleY.keyframes, to: localTime, tolerance: tolerance) {
                    transform.scaleY.keyframes[idx].value = clamped
                } else if !transform.scaleY.keyframes.isEmpty {
                    transform.scaleY.upsertKeyframe(Keyframe(time: localTime, value: clamped, interpolation: .bezier))
                }
            }

        case .x:
            if transform.scaleX.keyframes.isEmpty {
                transform.scaleX.staticValue = clamped
            } else if let idx = closestKeyframeIndex(in: transform.scaleX.keyframes, to: localTime, tolerance: tolerance) {
                transform.scaleX.keyframes[idx].value = clamped
                transform.scaleX.staticValue = clamped
            } else {
                transform.scaleX.upsertKeyframe(Keyframe(time: localTime, value: clamped, interpolation: .bezier))
                transform.scaleX.staticValue = clamped
            }
            transform.scale.staticValue.x = clamped
            if !transform.separateScaleDimensions {
                if let idx = closestKeyframeIndex(in: transform.scale.keyframes, to: localTime, tolerance: tolerance) {
                    transform.scale.keyframes[idx].value.x = clamped
                } else if !transform.scale.keyframes.isEmpty {
                    var currentVec = transform.scale.evaluate(at: localTime)
                    currentVec.x = clamped
                    transform.scale.upsertKeyframe(Keyframe(time: localTime, value: currentVec, interpolation: .bezier))
                }
            }

        case .y:
            if transform.scaleY.keyframes.isEmpty {
                transform.scaleY.staticValue = clamped
            } else if let idx = closestKeyframeIndex(in: transform.scaleY.keyframes, to: localTime, tolerance: tolerance) {
                transform.scaleY.keyframes[idx].value = clamped
                transform.scaleY.staticValue = clamped
            } else {
                transform.scaleY.upsertKeyframe(Keyframe(time: localTime, value: clamped, interpolation: .bezier))
                transform.scaleY.staticValue = clamped
            }
            transform.scale.staticValue.y = clamped
            if !transform.separateScaleDimensions {
                if let idx = closestKeyframeIndex(in: transform.scale.keyframes, to: localTime, tolerance: tolerance) {
                    transform.scale.keyframes[idx].value.y = clamped
                } else if !transform.scale.keyframes.isEmpty {
                    var currentVec = transform.scale.evaluate(at: localTime)
                    currentVec.y = clamped
                    transform.scale.upsertKeyframe(Keyframe(time: localTime, value: currentVec, interpolation: .bezier))
                }
            }
        }
    }

    // MARK: - Media & LUT Import

    /// 匯入真實媒體檔案（影片/圖片/音訊/LUT/字體）至本地專案儲存並自動建立對應圖層；音訊檔預設僅分析波形與時長（節拍標記由使用者手動觸發）。
    public func importMedia(from url: URL, kind: AssetKind, extractAudio: Bool = false) async throws {
        if kind == .lut {
            importLUT(from: url)
            return
        }

        lastMediaImportError = nil
        let targetProjectID = project.id
        let targetCompositionID = activeComposition.id
        let compDuration = activeComposition.duration
        let asset: AssetReference
        let localURL: URL
        try Task.checkCancellation()
        if extractAudio {
            (asset, localURL) = try await storage.importSoundtrack(from: url, projectID: targetProjectID)
        } else {
            (asset, localURL) = try await storage.importAssetFile(from: url, kind: kind, projectID: targetProjectID)
        }
        guard !Task.isCancelled, project.id == targetProjectID, activeComposition.id == targetCompositionID else {
            try? FileManager.default.removeItem(at: localURL)
            throw CancellationError()
        }

        let displayName = (asset.originalFilename as NSString).deletingPathExtension
        let clipDuration: RationalTime = {
            if let d = asset.duration, d.seconds > 0 {
                return d
            }
            return min(max(compDuration, .fromSeconds(5.0)), .fromSeconds(10.0))
        }()

        var createdLayer: Layer?
        self.document.mutate(label: extractAudio ? "從影片提取音訊" : "匯入素材") { proj in
            proj.assets.append(asset)
            guard let cIdx = Self.activeCompositionIndex(in: proj) else { return }

            switch asset.kind {
            case .video:
                let layer = Layer(
                    name: displayName.isEmpty ? "影片圖層" : displayName,
                    type: .video,
                    inPoint: .zero,
                    outPoint: clipDuration,
                    isMotionBlurEnabled: true,
                    payload: .video(assetID: asset.id, sourceDuration: clipDuration)
                )
                proj.compositions[cIdx].layers.append(layer)
                if clipDuration > proj.compositions[cIdx].duration {
                    proj.compositions[cIdx].duration = clipDuration
                }
                createdLayer = layer

            case .image:
                let dur = min(max(proj.compositions[cIdx].duration, .fromSeconds(1.0)), .fromSeconds(5.0))
                let layer = Layer(
                    name: displayName.isEmpty ? "圖片圖層" : displayName,
                    type: .image,
                    inPoint: .zero,
                    outPoint: dur,
                    payload: .image(assetID: asset.id)
                )
                proj.compositions[cIdx].layers.append(layer)
                createdLayer = layer

            case .audio:
                let layer = Layer(
                    name: displayName.isEmpty ? "音訊軌" : displayName,
                    type: .audio,
                    inPoint: .zero,
                    outPoint: clipDuration,
                    payload: .audio(assetID: asset.id, volumeDB: 0.0)
                )
                proj.compositions[cIdx].layers.append(layer)
                if clipDuration > proj.compositions[cIdx].duration {
                    proj.compositions[cIdx].duration = clipDuration
                }
                createdLayer = layer

            case .lut, .font:
                break
            }
        }
        self.documentRevision &+= 1
        if let createdLayer {
            self.selectedLayerID = createdLayer.id
            self.selectedEffectID = createdLayer.effects.last?.id
        }
        self.syncCurrentProjectInLobby()
        self.scheduleAutoSave()

        if asset.kind == .audio {
            let createdLayerID = createdLayer?.id
            self.audioAnalysisTask?.cancel()
            self.audioAnalysisTask = Task { @MainActor [weak self] in
                await self?.analyzeAudioAsset(
                    assetID: asset.id,
                    layerID: createdLayerID,
                    url: localURL,
                    replaceAutoBeats: false
                )
            }
        }
    }

    /// 匯入 `.cube` 3D LUT，驗證格式後存入專案素材並自動掛載 `color.lut` 特效。
    public func importLUT(from url: URL) {
        lastMediaImportError = nil
        let targetProjectID = project.id
        let targetLayerID = selectedLayerID

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let (asset, localURL) = try await self.storage.importAssetFile(
                    from: url,
                    kind: .lut,
                    projectID: targetProjectID
                )

                #if canImport(Metal)
                _ = try LayerTextureGenerator.parseCubeLUT(at: localURL)
                #endif

                guard self.project.id == targetProjectID else { return }

                let lutName = (asset.originalFilename as NSString).deletingPathExtension
                var fxInstance = EffectRegistry.shared.makeDefaultInstance(effectID: "color.lut")
                    ?? EffectInstance(effectID: "color.lut", displayName: lutName)
                fxInstance.displayName = lutName.isEmpty ? "LUT 色彩查找表" : lutName
                fxInstance.parameters["lutAssetID"] = AnimatableProperty(staticValue: .resourceRef(asset.id.uuidString))

                var resultingLayerID = targetLayerID
                self.document.mutate(label: "匯入 LUT") { proj in
                    proj.assets.append(asset)
                    guard let cIdx = Self.activeCompositionIndex(in: proj) else { return }
                    if let targetLayerID,
                       let lIdx = proj.compositions[cIdx].layers.firstIndex(where: {
                           $0.id == targetLayerID && $0.type != .audio && $0.type != .null
                       }) {
                        proj.compositions[cIdx].layers[lIdx].effects.append(fxInstance)
                    } else {
                        let adj = Layer(
                            name: "LUT: \(lutName.isEmpty ? "調色" : lutName)",
                            type: .adjustment,
                            inPoint: .zero,
                            outPoint: proj.compositions[cIdx].duration,
                            effects: [fxInstance],
                            payload: .adjustment
                        )
                        proj.compositions[cIdx].layers.append(adj)
                        resultingLayerID = adj.id
                    }
                }
                self.documentRevision &+= 1
                self.selectedLayerID = resultingLayerID
                self.selectedEffectID = fxInstance.id
                self.inspectorTab = .effects
                self.syncCurrentProjectInLobby()
                self.scheduleAutoSave()
            } catch {
                self.lastMediaImportError = "匯入 LUT 失敗：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - Effects & Parameters

    public func addEffect(effectID: String) {
        guard var instance = EffectRegistry.shared.makeDefaultInstance(effectID: effectID) else { return }
        guard instance.canAttachSource(to: selectedLayer) else { return }
        if instance.hasAutomaticProgress {
            guard let layer = selectedLayer, layer.canTransition else { return }
            instance.parameters["progress"] = layer.transitionProgress(
                from: layer.inPoint, to: min(layer.outPoint, layer.inPoint + .fromSeconds(0.5)))
        }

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
            if instance.usesSourceFrames {
                proj.compositions[cIdx].layers[lIdx].effects.insert(instance, at: 0)
            } else {
                proj.compositions[cIdx].layers[lIdx].effects.append(instance)
            }
        }
        documentRevision &+= 1
        selectedEffectID = instance.id
        syncCurrentProjectInLobby()
        scheduleAutoSave()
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
        scheduleAutoSave()
    }

    public func openGraphEditor(for target: GraphCurveTarget) {
        activeGraphTarget = target
        activeSheet = .graphEditor
    }

    public func beginEffectParameterEdit(label: String) {
        isEffectSliderEditing = true
        document.beginContinuousEdit(label: label)
    }

    public func endEffectParameterEdit() {
        guard isEffectSliderEditing else { return }
        isEffectSliderEditing = false
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    private func applyEffectSliderMutation(label: String, _ mutation: (inout Project) -> Void) {
        if isEffectSliderEditing {
            document.applyContinuousEdit(mutation)
            documentRevision &+= 1
        } else {
            document.mutate(label: label, mutation)
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    func editMasks(_ id: UUID, _ update: (inout Layer) -> Void) {
        applyEffectSliderMutation(label: "編輯蒙版") { project in
            guard let c = Self.activeCompositionIndex(in: project),
                  let i = project.compositions[c].layers.firstIndex(where: { $0.id == id && !$0.isLocked }) else { return }
            update(&project.compositions[c].layers[i])
        }
    }

    public func updateEffectParameter(layerID: UUID, effectID: UUID, key: String, value: PropertyValue) {
        let localPlayhead = playheadTime
        applyEffectSliderMutation(label: "調整特效參數") { proj in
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
                let localTime = max(.zero, localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime)
                if let kfIdx = property.keyframes.firstIndex(where: { abs($0.time.seconds - localTime.seconds) < 0.005 }) {
                    property.keyframes[kfIdx].value = value
                    property.staticValue = value
                } else {
                    property.upsertKeyframe(Keyframe(time: localTime, value: value, interpolation: .bezier))
                    property.staticValue = value
                }
            }
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = property
        }
    }

    public func toggleEffectParameterAnimation(layerID: UUID, effectID: UUID, key: String, defaultValue: PropertyValue) {
        let localPlayhead = playheadTime
        document.mutate(label: "切換特效關鍵幀動畫") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectID }) else {
                return
            }
            let localTime = max(.zero, localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime)
            var property = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key]
                ?? AnimatableProperty(staticValue: defaultValue)
            if property.keyframes.isEmpty {
                let currentVal = property.staticValue
                property.upsertKeyframe(Keyframe(time: localTime, value: currentVal, interpolation: .bezier))
            } else {
                property.staticValue = property.evaluate(at: localTime)
                property.keyframes = []
            }
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = property
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func toggleEffectParameterKeyframe(layerID: UUID, effectID: UUID, key: String, defaultValue: PropertyValue) {
        let localPlayhead = playheadTime
        document.mutate(label: "新增／移除特效關鍵幀") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectID }) else {
                return
            }
            let localTime = max(.zero, localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime)
            var property = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key]
                ?? AnimatableProperty(staticValue: defaultValue)
            if let kfIdx = Self.closestKeyframeIndex(in: property.keyframes, to: localTime, tolerance: 0.015) {
                let removed = property.keyframes.remove(at: kfIdx)
                if property.keyframes.isEmpty {
                    property.staticValue = removed.value
                }
            } else {
                let currentVal = property.evaluate(at: localTime)
                let interp: KeyframeInterpolation = {
                    switch currentVal {
                    case .bool, .enumIndex, .path, .resourceRef: return .hold
                    default: return .bezier
                    }
                }()
                property.upsertKeyframe(Keyframe(time: localTime, value: currentVal, interpolation: interp))
            }
            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[key] = property
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func stepToEffectParameterKeyframe(layerID: UUID, effectID: UUID, key: String, next: Bool) {
        guard let layer = activeComposition.layers.first(where: { $0.id == layerID }),
              let effect = layer.effects.first(where: { $0.id == effectID }),
              let property = effect.parameters[key],
              !property.keyframes.isEmpty else {
            return
        }
        let localSec = (playheadTime - layer.startTime).seconds
        let sorted = property.keyframes.sorted { $0.time < $1.time }
        let target: Keyframe<PropertyValue>?
        if next {
            target = sorted.first { $0.time.seconds > localSec + 0.005 }
        } else {
            target = sorted.last { $0.time.seconds < localSec - 0.005 }
        }
        if let target {
            playheadTime = max(.zero, layer.startTime + target.time)
        }
    }

    public func resetEffectParameter(layerID: UUID, effectID: UUID, key: String, defaultValue: PropertyValue) {
        updateEffectParameter(layerID: layerID, effectID: effectID, key: key, value: defaultValue)
    }

    public func removeEffect(layerID: UUID, effectID: UUID) {
        document.mutate(label: "刪除特效") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].effects.removeAll { $0.id == effectID }
        }
        if selectedEffectID == effectID {
            selectedEffectID = selectedLayer?.effects.last?.id
        }
        if case .effectParameter(let targetFX, _, _) = activeGraphTarget, targetFX == effectID {
            activeGraphTarget = .transform(.positionY)
        }
        if selectedTimelineKeyframeLayerID == layerID {
            selectedTimelineKeyframeMembers = selectedTimelineKeyframeMembers.filter { owner in
                if case .effectParameter(let fxID, _, _) = owner, fxID == effectID {
                    return false
                }
                return true
            }
            if selectedTimelineKeyframeMembers.isEmpty {
                selectedTimelineKeyframeLayerID = nil
            }
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    func copyEffectParameters(layerID: UUID, effectID: UUID) {
        guard let layer = selectedLayer, layer.id == layerID,
              let effect = layer.effects.first(where: { $0.id == effectID }) else { return }
        copiedEffect = EffectParameterCopy(effect: effect, layer: layer)
    }

    func pasteEffectParameters(layerID: UUID, replacing id: UUID? = nil) {
        guard let copiedEffect, var layer = selectedLayer, layer.id == layerID,
              let pastedID = copiedEffect.paste(on: &layer, replacing: id) else { return }
        document.mutate(label: id == nil ? "貼上特效" : "貼上特效參數") { proj in
            guard let c = Self.activeCompositionIndex(in: proj),
                  let l = proj.compositions[c].layers.firstIndex(where: { $0.id == layerID }) else { return }
            proj.compositions[c].layers[l].effects = layer.effects
        }
        documentRevision &+= 1
        if id != nil { clearSelectedTimelineKeyframes() }
        selectedEffectID = pastedID
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func duplicateEffect(layerID: UUID, effectID: UUID) {
        var newEffectID: UUID?
        document.mutate(label: "複製特效") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectID }) else {
                return
            }
            let src = proj.compositions[cIdx].layers[lIdx].effects[eIdx]
            guard !src.usesSourceFrames else { return }
            let copy = EffectInstance(
                id: UUID(),
                effectID: src.effectID,
                displayName: src.displayName,
                isEnabled: src.isEnabled,
                parameters: src.parameters,
                isEffectMaskEnabled: src.isEffectMaskEnabled,
                effectMasks: src.effectMasks,
                effectOpacity: src.effectOpacity,
                linkedLayerMaskIDs: src.linkedLayerMaskIDs
            )
            newEffectID = copy.id
            proj.compositions[cIdx].layers[lIdx].effects.insert(copy, at: eIdx + 1)
        }
        if let newEffectID {
            selectedEffectID = newEffectID
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func moveEffect(layerID: UUID, effectID: UUID, offset: Int) {
        guard offset != 0 else { return }
        document.mutate(label: "調整特效順序") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            var list = proj.compositions[cIdx].layers[lIdx].effects
            guard let srcIdx = list.firstIndex(where: { $0.id == effectID }) else { return }
            let dstIdx = max(0, min(max(0, list.count - 1), srcIdx + offset))
            guard dstIdx != srcIdx, !list[srcIdx].usesSourceFrames, !list[dstIdx].usesSourceFrames else { return }
            let item = list.remove(at: srcIdx)
            list.insert(item, at: dstIdx)
            proj.compositions[cIdx].layers[lIdx].effects = list
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func resetEffect(layerID: UUID, effectID: UUID) {
        document.mutate(label: "重置特效參數") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                  let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectID }) else {
                return
            }
            let fxID = proj.compositions[cIdx].layers[lIdx].effects[eIdx].effectID
            if var defaults = EffectRegistry.shared.makeDefaultInstance(effectID: fxID) {
                if defaults.hasAutomaticProgress {
                    let layer = proj.compositions[cIdx].layers[lIdx]
                    defaults.parameters["progress"] = layer.transitionProgress(
                        from: layer.inPoint, to: min(layer.outPoint, layer.inPoint + .fromSeconds(0.5)))
                }
                proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters = defaults.parameters
            }
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    // MARK: - Transform Keyframes & Opacity (AE Parity)

    public func updateOpacity(layerID: UUID, value: Double) {
        let clamped = value.clamped(to: 0.0...100.0)
        let localPlayhead = playheadTime
        applyTransformSliderMutation(label: "調整不透明度") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let lt = max(.zero, localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime)
            if proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes.isEmpty {
                proj.compositions[cIdx].layers[lIdx].transform.opacity.staticValue = clamped
            } else if let idx = proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes.firstIndex(where: { abs($0.time.seconds - lt.seconds) < 0.005 }) {
                proj.compositions[cIdx].layers[lIdx].transform.opacity.keyframes[idx].value = clamped
                proj.compositions[cIdx].layers[lIdx].transform.opacity.staticValue = clamped
            } else {
                proj.compositions[cIdx].layers[lIdx].transform.opacity.upsertKeyframe(Keyframe(time: lt, value: clamped, interpolation: .bezier))
                proj.compositions[cIdx].layers[lIdx].transform.opacity.staticValue = clamped
            }
        }
    }

    public func toggleTransformAnimation(layerID: UUID, channel: TransformCurveChannel) {
        if channel == .positionX || channel == .positionY {
            setSeparateDimensions(layerID: layerID, enabled: true)
        } else if channel == .scaleX || channel == .scaleY {
            setSeparateScaleDimensions(layerID: layerID, enabled: true)
        }
        let initialAnchor = (channel == .anchorX || channel == .anchorY)
            ? activeComposition.layers.first(where: { $0.id == layerID && $0.followsSubtitleCenter })?.subtitleLayout?.center
            : nil
        let localPlayhead = playheadTime
        document.mutate(label: "切換屬性關鍵幀動畫") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let lt = max(.zero, localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime)
            if let initialAnchor {
                proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.staticValue = initialAnchor
                proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = true
            }
            Self.toggleTransformPropertyAnimation(&proj.compositions[cIdx].layers[lIdx].transform, channel: channel, at: lt)
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func toggleTransformKeyframe(layerID: UUID, channel: TransformCurveChannel) {
        if channel == .positionX || channel == .positionY {
            setSeparateDimensions(layerID: layerID, enabled: true)
        } else if channel == .scaleX || channel == .scaleY {
            setSeparateScaleDimensions(layerID: layerID, enabled: true)
        }
        let initialAnchor = (channel == .anchorX || channel == .anchorY)
            ? activeComposition.layers.first(where: { $0.id == layerID && $0.followsSubtitleCenter })?.subtitleLayout?.center
            : nil
        let localPlayhead = playheadTime
        document.mutate(label: "新增／移除屬性關鍵幀") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let lt = max(.zero, localPlayhead - proj.compositions[cIdx].layers[lIdx].startTime)
            if let initialAnchor {
                proj.compositions[cIdx].layers[lIdx].transform.anchorPoint.staticValue = initialAnchor
                proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = true
            }
            Self.toggleTransformPropertyKeyframe(&proj.compositions[cIdx].layers[lIdx].transform, channel: channel, at: lt)
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func stepToTransformKeyframe(layerID: UUID, channel: TransformCurveChannel, next: Bool) {
        guard let layer = activeComposition.layers.first(where: { $0.id == layerID }) else { return }
        let times = Self.effectiveTransformKeyframeTimes(in: layer.transform, channel: channel).sorted()
        guard !times.isEmpty else { return }
        let localSec = (playheadTime - layer.startTime).seconds
        let targetSec = next
            ? times.first(where: { $0 > localSec + 0.005 })
            : times.last(where: { $0 < localSec - 0.005 })
        if let targetSec {
            playheadTime = max(.zero, layer.startTime + RationalTime.fromSeconds(targetSec))
        }
    }

    public static func transformKeyframeTimes(in transform: TransformState, channel: TransformCurveChannel) -> [Double] {
        switch channel {
        case .positionX: return transform.positionX.keyframes.map { $0.time.seconds }
        case .positionY: return transform.positionY.keyframes.map { $0.time.seconds }
        case .scale: return transform.scale.keyframes.map { $0.time.seconds }
        case .scaleX: return transform.scaleX.keyframes.map { $0.time.seconds }
        case .scaleY: return transform.scaleY.keyframes.map { $0.time.seconds }
        case .rotation: return transform.rotation.keyframes.map { $0.time.seconds }
        case .anchorX, .anchorY: return transform.anchorPoint.keyframes.map { $0.time.seconds }
        case .opacity: return transform.opacity.keyframes.map { $0.time.seconds }
        }
    }

    private static func effectiveTransformKeyframeTimes(in transform: TransformState, channel: TransformCurveChannel) -> [Double] {
        switch channel {
        case .positionX:
            return transform.separateDimensions
                ? transform.positionX.keyframes.map { $0.time.seconds }
                : transform.position.keyframes.map { $0.time.seconds }
        case .positionY:
            return transform.separateDimensions
                ? transform.positionY.keyframes.map { $0.time.seconds }
                : transform.position.keyframes.map { $0.time.seconds }
        case .scale:
            return transform.separateScaleDimensions
                ? (transform.scaleX.keyframes.map { $0.time.seconds } + transform.scaleY.keyframes.map { $0.time.seconds })
                : transform.scale.keyframes.map { $0.time.seconds }
        case .scaleX:
            return transform.separateScaleDimensions
                ? transform.scaleX.keyframes.map { $0.time.seconds }
                : transform.scale.keyframes.map { $0.time.seconds }
        case .scaleY:
            return transform.separateScaleDimensions
                ? transform.scaleY.keyframes.map { $0.time.seconds }
                : transform.scale.keyframes.map { $0.time.seconds }
        case .rotation:
            return transform.rotation.keyframes.map { $0.time.seconds }
        case .anchorX, .anchorY:
            return transform.anchorPoint.keyframes.map { $0.time.seconds }
        case .opacity:
            return transform.opacity.keyframes.map { $0.time.seconds }
        }
    }

    private static func toggleScalarAnimation(_ prop: inout AnimatableProperty<Double>, at lt: RationalTime) {
        if prop.keyframes.isEmpty {
            prop.upsertKeyframe(Keyframe(time: lt, value: prop.staticValue, interpolation: .bezier))
        } else {
            prop.staticValue = prop.evaluate(at: lt)
            prop.keyframes = []
        }
    }

    private static func toggleVec2Animation(_ prop: inout AnimatableProperty<Vec2>, at lt: RationalTime) {
        if prop.keyframes.isEmpty {
            prop.upsertKeyframe(Keyframe(time: lt, value: prop.staticValue, interpolation: .bezier))
        } else {
            prop.staticValue = prop.evaluate(at: lt)
            prop.keyframes = []
        }
    }

    private static func toggleScalarKeyframe(_ prop: inout AnimatableProperty<Double>, at lt: RationalTime) {
        if let idx = closestKeyframeIndex(in: prop.keyframes, to: lt, tolerance: 0.015) {
            let removed = prop.keyframes.remove(at: idx)
            if prop.keyframes.isEmpty { prop.staticValue = removed.value }
        } else {
            prop.upsertKeyframe(Keyframe(time: lt, value: prop.evaluate(at: lt), interpolation: .bezier))
        }
    }

    private static func toggleVec2Keyframe(_ prop: inout AnimatableProperty<Vec2>, at lt: RationalTime) {
        if let idx = closestKeyframeIndex(in: prop.keyframes, to: lt, tolerance: 0.015) {
            let removed = prop.keyframes.remove(at: idx)
            if prop.keyframes.isEmpty { prop.staticValue = removed.value }
        } else {
            prop.upsertKeyframe(Keyframe(time: lt, value: prop.evaluate(at: lt), interpolation: .bezier))
        }
    }

    private static func toggleTransformPropertyAnimation(_ transform: inout TransformState, channel: TransformCurveChannel, at lt: RationalTime) {
        switch channel {
        case .positionX: toggleScalarAnimation(&transform.positionX, at: lt)
        case .positionY: toggleScalarAnimation(&transform.positionY, at: lt)
        case .scale: toggleVec2Animation(&transform.scale, at: lt)
        case .scaleX: toggleScalarAnimation(&transform.scaleX, at: lt)
        case .scaleY: toggleScalarAnimation(&transform.scaleY, at: lt)
        case .rotation: toggleScalarAnimation(&transform.rotation, at: lt)
        case .anchorX, .anchorY: toggleVec2Animation(&transform.anchorPoint, at: lt)
        case .opacity: toggleScalarAnimation(&transform.opacity, at: lt)
        }
    }

    private static func toggleTransformPropertyKeyframe(_ transform: inout TransformState, channel: TransformCurveChannel, at lt: RationalTime) {
        switch channel {
        case .positionX: toggleScalarKeyframe(&transform.positionX, at: lt)
        case .positionY: toggleScalarKeyframe(&transform.positionY, at: lt)
        case .scale: toggleVec2Keyframe(&transform.scale, at: lt)
        case .scaleX: toggleScalarKeyframe(&transform.scaleX, at: lt)
        case .scaleY: toggleScalarKeyframe(&transform.scaleY, at: lt)
        case .rotation: toggleScalarKeyframe(&transform.rotation, at: lt)
        case .anchorX, .anchorY: toggleVec2Keyframe(&transform.anchorPoint, at: lt)
        case .opacity: toggleScalarKeyframe(&transform.opacity, at: lt)
        }
    }

    // MARK: - Global Timeline Snap Target Pool

    public func timelineSnapTargets(
        excludingLayerIDForClipMove: UUID? = nil,
        excludingPlayhead: Bool = false,
        excludingKeyframeMembers: Set<TimelineKeyframeOwner> = [],
        keyframeOwnerLayerID: UUID? = nil
    ) -> [TimelineSnapTarget] {
        let comp = activeComposition
        var targets: [TimelineSnapTarget] = [
            TimelineSnapTarget(time: 0.0, kind: .origin),
            TimelineSnapTarget(time: max(0.0, comp.duration.seconds), kind: .compositionEnd)
        ]

        if !excludingPlayhead {
            targets.append(TimelineSnapTarget(time: playheadTime.seconds, kind: .playhead))
        }

        for layer in comp.layers {
            if layer.id != excludingLayerIDForClipMove {
                targets.append(TimelineSnapTarget(time: layer.inPoint.seconds, kind: .clipIn))
                targets.append(TimelineSnapTarget(time: layer.outPoint.seconds, kind: .clipOut))
            }

            // 拖曳片段移動時排除該片段隨 startTime 一同移動的自有關鍵幀，避免黏滯自吸；修剪時仍保留以利對齊關鍵幀。
            if isLayerTimelineDragging && layer.id == excludingLayerIDForClipMove {
                continue
            }

            let clusters = timelineKeyframeClusters(for: layer)
            for cluster in clusters {
                if layer.id == keyframeOwnerLayerID,
                   !excludingKeyframeMembers.isEmpty,
                   !excludingKeyframeMembers.isDisjoint(with: cluster.members) {
                    continue
                }
                targets.append(TimelineSnapTarget(time: cluster.compositionTime, kind: .keyframe))
            }
        }

        for marker in project.beatMarkers {
            targets.append(TimelineSnapTarget(time: marker.time.seconds, kind: .beatMarker))
        }

        return targets
    }

    // MARK: - Timeline Keyframe Clusters, Selection & Drag-Retime

    public func timelineKeyframeClusters(for layer: Layer) -> [TimelineKeyframeCluster] {
        struct ClusterEntry {
            let time: Double
            let owner: TimelineKeyframeOwner
            let graphTarget: GraphCurveTarget?
        }

        let offset = layer.startTime.seconds
        var entries: [ClusterEntry] = []

        // 1. Transform keyframes (compositionTime = kf.time + layer.startTime)
        if !layer.transform.separateDimensions {
            for kf in layer.transform.position.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .transform(channel: .positionX, keyframeID: kf.id),
                    graphTarget: .transform(.positionX)
                ))
            }
        } else {
            for kf in layer.transform.positionX.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .transform(channel: .positionX, keyframeID: kf.id),
                    graphTarget: .transform(.positionX)
                ))
            }
            for kf in layer.transform.positionY.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .transform(channel: .positionY, keyframeID: kf.id),
                    graphTarget: .transform(.positionY)
                ))
            }
        }

        if !layer.transform.separateScaleDimensions {
            for kf in layer.transform.scale.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .transform(channel: .scale, keyframeID: kf.id),
                    graphTarget: .transform(.scale)
                ))
            }
        } else {
            for kf in layer.transform.scaleX.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .transform(channel: .scaleX, keyframeID: kf.id),
                    graphTarget: .transform(.scaleX)
                ))
            }
            for kf in layer.transform.scaleY.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .transform(channel: .scaleY, keyframeID: kf.id),
                    graphTarget: .transform(.scaleY)
                ))
            }
        }

        for kf in layer.transform.rotation.keyframes {
            entries.append(ClusterEntry(
                time: kf.time.seconds + offset,
                owner: .transform(channel: .rotation, keyframeID: kf.id),
                graphTarget: .transform(.rotation)
            ))
        }

        for kf in layer.transform.anchorPoint.keyframes {
            entries.append(ClusterEntry(
                time: kf.time.seconds + offset,
                owner: .transform(channel: .anchorX, keyframeID: kf.id),
                graphTarget: .transform(.anchorX)
            ))
        }

        for kf in layer.transform.opacity.keyframes {
            entries.append(ClusterEntry(
                time: kf.time.seconds + offset,
                owner: .transform(channel: .opacity, keyframeID: kf.id),
                graphTarget: .transform(.opacity)
            ))
        }

        // 2. Effect parameter keyframes (compositionTime = kf.time + layer.startTime)
        for fx in layer.effects {
            let desc = EffectRegistry.shared.descriptor(for: fx.effectID)
            for key in fx.parameters.keys.sorted() {
                guard let prop = fx.parameters[key], !prop.keyframes.isEmpty else { continue }
                let sampleVal = prop.keyframes.first?.value ?? prop.staticValue
                let component: EffectParameterComponent
                switch sampleVal {
                case .vec2, .vec3:
                    component = .x
                default:
                    if let paramType = desc?.parameters.first(where: { $0.key == key })?.type,
                       paramType == .vec2 || paramType == .vec3 {
                        component = .x
                    } else {
                        component = .scalar
                    }
                }
                let target = GraphCurveTarget.effectParameter(
                    effectInstanceID: fx.id,
                    parameterKey: key,
                    component: component
                )
                for kf in prop.keyframes {
                    entries.append(ClusterEntry(
                        time: kf.time.seconds + offset,
                        owner: .effectParameter(effectInstanceID: fx.id, parameterKey: key, keyframeID: kf.id),
                        graphTarget: target
                    ))
                }
            }
        }

        // 2.5 Mask keyframes (compositionTime = kf.time + layer.startTime)
        func appendMaskKeyframes(_ mask: MaskPath, effectInstanceID: UUID?) {
            for kf in mask.opacity.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .opacity, keyframeID: kf.id),
                    graphTarget: nil
                ))
            }
            for kf in mask.feather.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .feather, keyframeID: kf.id),
                    graphTarget: nil
                ))
            }
            for kf in mask.expansion.keyframes {
                entries.append(ClusterEntry(
                    time: kf.time.seconds + offset,
                    owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .expansion, keyframeID: kf.id),
                    graphTarget: nil
                ))
            }
            if let geom = mask.geometry {
                for kf in geom.center.keyframes {
                    entries.append(ClusterEntry(
                        time: kf.time.seconds + offset,
                        owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .center, keyframeID: kf.id),
                        graphTarget: nil
                    ))
                }
                for kf in geom.size.keyframes {
                    entries.append(ClusterEntry(
                        time: kf.time.seconds + offset,
                        owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .size, keyframeID: kf.id),
                        graphTarget: nil
                    ))
                }
                for kf in geom.rotation.keyframes {
                    entries.append(ClusterEntry(
                        time: kf.time.seconds + offset,
                        owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .rotation, keyframeID: kf.id),
                        graphTarget: nil
                    ))
                }
                for kf in geom.cornerRadius.keyframes {
                    entries.append(ClusterEntry(
                        time: kf.time.seconds + offset,
                        owner: .maskProperty(effectInstanceID: effectInstanceID, maskID: mask.id, property: .cornerRadius, keyframeID: kf.id),
                        graphTarget: nil
                    ))
                }
            }
        }
        for mask in layer.masks {
            appendMaskKeyframes(mask, effectInstanceID: nil)
        }
        for fx in layer.effects {
            for mask in fx.effectMasks {
                appendMaskKeyframes(mask, effectInstanceID: fx.id)
            }
        }

        // 3. TimeRemap keyframes & speed points (already in composition time)
        if let remap = layer.timeRemap, layer.usesCurve, !remap.isSimple {
            for kf in remap.sourceTimeKeyframes.keyframes where remap.mode == .keyframeMap {
                entries.append(ClusterEntry(
                    time: kf.time.seconds,
                    owner: .timeRemapKeyframe(keyframeID: kf.id),
                    graphTarget: nil
                ))
            }
            for pt in remap.speedPoints where remap.mode == .speedRamp {
                entries.append(ClusterEntry(
                    time: pt.outputTime.seconds,
                    owner: .timeRemapSpeedPoint(pointID: pt.id),
                    graphTarget: nil
                ))
            }
        }

        guard !entries.isEmpty else { return [] }

        entries.sort { lhs, rhs in
            if lhs.time != rhs.time {
                return lhs.time < rhs.time
            }
            return lhs.owner.canonicalKey < rhs.owner.canonicalKey
        }

        var clusters: [TimelineKeyframeCluster] = []
        var currentGroup: [ClusterEntry] = []
        var groupAnchorTime: Double = 0.0

        func flushGroup() {
            guard !currentGroup.isEmpty else { return }
            let stableID = currentGroup.map(\.owner.canonicalKey).min() ?? layer.id.uuidString
            let avgTime = currentGroup.reduce(0.0) { $0 + $1.time } / Double(currentGroup.count)
            let members = currentGroup.map(\.owner)
            let primaryTarget = currentGroup.compactMap(\.graphTarget).first
            clusters.append(TimelineKeyframeCluster(
                id: stableID,
                layerID: layer.id,
                compositionTime: avgTime,
                members: members,
                primaryGraphTarget: primaryTarget
            ))
            currentGroup.removeAll(keepingCapacity: true)
        }

        for entry in entries {
            if currentGroup.isEmpty {
                currentGroup.append(entry)
                groupAnchorTime = entry.time
            } else if abs(entry.time - groupAnchorTime) < 0.015 {
                currentGroup.append(entry)
            } else {
                flushGroup()
                currentGroup.append(entry)
                groupAnchorTime = entry.time
            }
        }
        flushGroup()
        return clusters
    }

    public func selectTimelineKeyframeCluster(_ cluster: TimelineKeyframeCluster) {
        selectedLayerID = cluster.layerID
        selectedTimelineKeyframeLayerID = cluster.layerID
        selectedTimelineKeyframeMembers = Set(cluster.members)
        seek(to: .fromSeconds(cluster.compositionTime))
        if let target = cluster.primaryGraphTarget {
            activeGraphTarget = target
        }
    }

    public func clearSelectedTimelineKeyframes() {
        selectedTimelineKeyframeLayerID = nil
        selectedTimelineKeyframeMembers = []
    }

    public func deleteSelectedTimelineKeyframes() {
        guard let layerID = selectedTimelineKeyframeLayerID,
              !selectedTimelineKeyframeMembers.isEmpty else {
            clearSelectedTimelineKeyframes()
            return
        }
        let membersToDelete = selectedTimelineKeyframeMembers
        var didInvalidatePrebake = false

        let didChange = document.mutate(label: "刪除關鍵幀") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }

            for member in membersToDelete {
                switch member {
                case let .transform(channel, keyframeID):
                    switch channel {
                    case .positionX:
                        if !proj.compositions[cIdx].layers[lIdx].transform.separateDimensions {
                            if !Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.position, keyframeID: keyframeID) {
                                _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.positionX, keyframeID: keyframeID)
                            }
                        } else {
                            if !Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.positionX, keyframeID: keyframeID) {
                                _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.position, keyframeID: keyframeID)
                            }
                        }
                    case .positionY:
                        if !Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.positionY, keyframeID: keyframeID) {
                            _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.position, keyframeID: keyframeID)
                        }
                    case .scale:
                        _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.scale, keyframeID: keyframeID)
                    case .scaleX:
                        _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.scaleX, keyframeID: keyframeID)
                    case .scaleY:
                        _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.scaleY, keyframeID: keyframeID)
                    case .rotation:
                        _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.rotation, keyframeID: keyframeID)
                    case .anchorX, .anchorY:
                        _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.anchorPoint, keyframeID: keyframeID)
                    case .opacity:
                        _ = Self.removeKeyframeByID(in: &proj.compositions[cIdx].layers[lIdx].transform.opacity, keyframeID: keyframeID)
                    }

                case let .effectParameter(effectInstanceID, parameterKey, keyframeID):
                    if let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectInstanceID }),
                       var prop = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[parameterKey] {
                        if Self.removeKeyframeByID(in: &prop, keyframeID: keyframeID) {
                            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[parameterKey] = prop
                        }
                    }

                case let .maskProperty(effectInstanceID, maskID, property, keyframeID):
                    _ = Self.mutateMask(in: &proj.compositions[cIdx].layers[lIdx], effectInstanceID: effectInstanceID, maskID: maskID) { mask in
                        switch property {
                        case .opacity: _ = Self.removeKeyframeByID(in: &mask.opacity, keyframeID: keyframeID)
                        case .feather: _ = Self.removeKeyframeByID(in: &mask.feather, keyframeID: keyframeID)
                        case .expansion: _ = Self.removeKeyframeByID(in: &mask.expansion, keyframeID: keyframeID)
                        case .center: if mask.geometry != nil { _ = Self.removeKeyframeByID(in: &mask.geometry!.center, keyframeID: keyframeID) }
                        case .size: if mask.geometry != nil { _ = Self.removeKeyframeByID(in: &mask.geometry!.size, keyframeID: keyframeID) }
                        case .rotation: if mask.geometry != nil { _ = Self.removeKeyframeByID(in: &mask.geometry!.rotation, keyframeID: keyframeID) }
                        case .cornerRadius: if mask.geometry != nil { _ = Self.removeKeyframeByID(in: &mask.geometry!.cornerRadius, keyframeID: keyframeID) }
                        }
                    }

                case let .timeRemapKeyframe(keyframeID):
                    if var remap = proj.compositions[cIdx].layers[lIdx].timeRemap {
                        if Self.removeKeyframeByID(in: &remap.sourceTimeKeyframes, keyframeID: keyframeID) {
                            proj.compositions[cIdx].layers[lIdx].timeRemap = remap
                            if proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey != nil {
                                proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                                didInvalidatePrebake = true
                            }
                        }
                    }

                case let .timeRemapSpeedPoint(pointID):
                    if var remap = proj.compositions[cIdx].layers[lIdx].timeRemap {
                        let prevCount = remap.speedPoints.count
                        remap.speedPoints.removeAll { $0.id == pointID }
                        if remap.speedPoints.count != prevCount {
                            proj.compositions[cIdx].layers[lIdx].timeRemap = remap
                            if proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey != nil {
                                proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                                didInvalidatePrebake = true
                            }
                        }
                    }
                }
            }
        }

        clearSelectedTimelineKeyframes()
        if didInvalidatePrebake {
            invalidatePrebakeUIState(for: layerID)
        }
        if didChange {
            documentRevision &+= 1
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func beginTimelineKeyframeDrag(layerID: UUID, members: [TimelineKeyframeOwner]) {
        selectedLayerID = layerID
        selectedTimelineKeyframeLayerID = layerID
        selectedTimelineKeyframeMembers = Set(members)
        document.beginContinuousEdit(label: "移動關鍵幀時間")
    }

    public func moveTimelineKeyframes(
        layerID: UUID,
        members: [TimelineKeyframeOwner],
        toCompositionTime newCompTime: Double,
        syncPlayhead: Bool = true
    ) {
        guard newCompTime.isFinite, !members.isEmpty else { return }
        let clampedComp = max(0.0, newCompTime)
        let newCompRational = RationalTime.fromSeconds(clampedComp)
        var didInvalidatePrebake = false

        document.applyContinuousEdit { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }

            let layerStartSec = proj.compositions[cIdx].layers[lIdx].startTime.seconds
            let newLocalTime = RationalTime.fromSeconds(clampedComp - layerStartSec)

            for member in members {
                switch member {
                case let .transform(channel, keyframeID):
                    switch channel {
                    case .positionX:
                        if !proj.compositions[cIdx].layers[lIdx].transform.separateDimensions {
                            if !Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.position, keyframeID: keyframeID, to: newLocalTime) {
                                _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.positionX, keyframeID: keyframeID, to: newLocalTime)
                            }
                        } else {
                            if !Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.positionX, keyframeID: keyframeID, to: newLocalTime) {
                                _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.position, keyframeID: keyframeID, to: newLocalTime)
                            }
                        }
                    case .positionY:
                        if !Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.positionY, keyframeID: keyframeID, to: newLocalTime) {
                            _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.position, keyframeID: keyframeID, to: newLocalTime)
                        }
                    case .scale:
                        _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.scale, keyframeID: keyframeID, to: newLocalTime)
                    case .scaleX:
                        _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.scaleX, keyframeID: keyframeID, to: newLocalTime)
                    case .scaleY:
                        _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.scaleY, keyframeID: keyframeID, to: newLocalTime)
                    case .rotation:
                        _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.rotation, keyframeID: keyframeID, to: newLocalTime)
                    case .anchorX, .anchorY:
                        _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.anchorPoint, keyframeID: keyframeID, to: newLocalTime)
                    case .opacity:
                        _ = Self.retimeKeyframe(in: &proj.compositions[cIdx].layers[lIdx].transform.opacity, keyframeID: keyframeID, to: newLocalTime)
                    }

                case let .effectParameter(effectInstanceID, parameterKey, keyframeID):
                    if let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectInstanceID }),
                       var prop = proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[parameterKey] {
                        if Self.retimeKeyframe(in: &prop, keyframeID: keyframeID, to: newLocalTime) {
                            proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[parameterKey] = prop
                        }
                    }

                case let .maskProperty(effectInstanceID, maskID, property, keyframeID):
                    _ = Self.mutateMask(in: &proj.compositions[cIdx].layers[lIdx], effectInstanceID: effectInstanceID, maskID: maskID) { mask in
                        switch property {
                        case .opacity: _ = Self.retimeKeyframe(in: &mask.opacity, keyframeID: keyframeID, to: newLocalTime)
                        case .feather: _ = Self.retimeKeyframe(in: &mask.feather, keyframeID: keyframeID, to: newLocalTime)
                        case .expansion: _ = Self.retimeKeyframe(in: &mask.expansion, keyframeID: keyframeID, to: newLocalTime)
                        case .center: if mask.geometry != nil { _ = Self.retimeKeyframe(in: &mask.geometry!.center, keyframeID: keyframeID, to: newLocalTime) }
                        case .size: if mask.geometry != nil { _ = Self.retimeKeyframe(in: &mask.geometry!.size, keyframeID: keyframeID, to: newLocalTime) }
                        case .rotation: if mask.geometry != nil { _ = Self.retimeKeyframe(in: &mask.geometry!.rotation, keyframeID: keyframeID, to: newLocalTime) }
                        case .cornerRadius: if mask.geometry != nil { _ = Self.retimeKeyframe(in: &mask.geometry!.cornerRadius, keyframeID: keyframeID, to: newLocalTime) }
                        }
                    }

                case let .timeRemapKeyframe(keyframeID):
                    if var remap = proj.compositions[cIdx].layers[lIdx].timeRemap {
                        if Self.retimeKeyframe(in: &remap.sourceTimeKeyframes, keyframeID: keyframeID, to: newCompRational) {
                            proj.compositions[cIdx].layers[lIdx].timeRemap = remap
                            if proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey != nil {
                                proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                                didInvalidatePrebake = true
                            }
                        }
                    }

                case let .timeRemapSpeedPoint(pointID):
                    if var remap = proj.compositions[cIdx].layers[lIdx].timeRemap,
                       let ptIdx = remap.speedPoints.firstIndex(where: { $0.id == pointID }) {
                        remap.speedPoints[ptIdx].outputTime = newCompRational
                        remap.speedPoints.sort { $0.outputTime < $1.outputTime }
                        proj.compositions[cIdx].layers[lIdx].timeRemap = remap
                        if proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey != nil {
                            proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                            didInvalidatePrebake = true
                        }
                    }
                }
            }
        }

        if didInvalidatePrebake {
            invalidatePrebakeUIState(for: layerID)
        }
        if syncPlayhead {
            playheadTime = newCompRational
        }
        documentRevision &+= 1
    }

    public func endTimelineKeyframeDrag() {
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    private static func mutateMask(
        in layer: inout Layer,
        effectInstanceID: UUID?,
        maskID: UUID,
        _ change: (inout MaskPath) -> Void
    ) -> Bool {
        if let effectInstanceID {
            guard let eIdx = layer.effects.firstIndex(where: { $0.id == effectInstanceID }),
                  let mIdx = layer.effects[eIdx].effectMasks.firstIndex(where: { $0.id == maskID }) else {
                return false
            }
            change(&layer.effects[eIdx].effectMasks[mIdx])
            return true
        } else {
            guard let mIdx = layer.masks.firstIndex(where: { $0.id == maskID }) else {
                return false
            }
            change(&layer.masks[mIdx])
            return true
        }
    }

    private static func retimeKeyframe<T>(
        in property: inout AnimatableProperty<T>,
        keyframeID: UUID,
        to newTime: RationalTime
    ) -> Bool {
        guard let idx = property.keyframes.firstIndex(where: { $0.id == keyframeID }) else {
            return false
        }
        property.keyframes[idx].time = newTime
        property.keyframes.sort { $0.time < $1.time }
        return true
    }

    private static func removeKeyframeByID<T>(
        in property: inout AnimatableProperty<T>,
        keyframeID: UUID
    ) -> Bool {
        guard let idx = property.keyframes.firstIndex(where: { $0.id == keyframeID }) else {
            return false
        }
        let removed = property.keyframes.remove(at: idx)
        if property.keyframes.isEmpty {
            property.staticValue = removed.value
        }
        return true
    }

    // MARK: - Unified GraphCurveTarget Keyframe & Scalar APIs

    public func hasKeyframeAtPlayhead(layerID: UUID, target: GraphCurveTarget) -> Bool {
        guard let layer = activeComposition.layers.first(where: { $0.id == layerID }) else {
            return false
        }
        let localSec = (playheadTime - layer.startTime).seconds
        switch target {
        case .transform(let channel):
            let times = Self.effectiveTransformKeyframeTimes(in: layer.transform, channel: channel)
            return times.contains { abs($0 - localSec) <= 0.015 }

        case let .effectParameter(effectInstanceID, parameterKey, _):
            guard let fx = layer.effects.first(where: { $0.id == effectInstanceID }),
                  let prop = fx.parameters[parameterKey] else {
                return false
            }
            return prop.keyframes.contains { abs($0.time.seconds - localSec) <= 0.015 }
        }
    }

    public func toggleKeyframeAtPlayhead(layerID: UUID, target: GraphCurveTarget) {
        switch target {
        case .transform(let channel):
            toggleTransformKeyframe(layerID: layerID, channel: channel)

        case let .effectParameter(effectInstanceID, parameterKey, _):
            let defaultVal = defaultEffectParameterValue(
                layerID: layerID,
                effectID: effectInstanceID,
                key: parameterKey
            )
            toggleEffectParameterKeyframe(
                layerID: layerID,
                effectID: effectInstanceID,
                key: parameterKey,
                defaultValue: defaultVal
            )
        }
    }

    public func stepToKeyframe(layerID: UUID, target: GraphCurveTarget, next: Bool) {
        switch target {
        case .transform(let channel):
            stepToTransformKeyframe(layerID: layerID, channel: channel, next: next)

        case let .effectParameter(effectInstanceID, parameterKey, _):
            stepToEffectParameterKeyframe(
                layerID: layerID,
                effectID: effectInstanceID,
                key: parameterKey,
                next: next
            )
        }
    }

    public func evaluatedScalarValue(
        for layer: Layer,
        target: GraphCurveTarget,
        at compTime: RationalTime
    ) -> Double {
        let localTime = compTime - layer.startTime
        switch target {
        case .transform(let channel):
            switch channel {
            case .positionX:
                return layer.transform.evaluatedPosition(at: localTime).x
            case .positionY:
                return layer.transform.evaluatedPosition(at: localTime).y
            case .scale, .scaleX:
                return layer.transform.evaluatedScale(at: localTime).x
            case .scaleY:
                return layer.transform.evaluatedScale(at: localTime).y
            case .rotation:
                return layer.transform.rotation.evaluate(at: localTime)
            case .anchorX, .anchorY:
                let comp = activeComposition
                let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
                let worldPt = LayerTransformResolver.rotationAnchorInWorld(
                    for: layer,
                    in: comp,
                    assetsByID: assetsByID,
                    allCompositions: project.compositions,
                    at: compTime
                )
                let clamped = LayerTransformResolver.clampedAnchorToComposition(
                    worldPt,
                    compositionWidth: Double(comp.width),
                    compositionHeight: Double(comp.height)
                )
                return channel == .anchorY ? clamped.y : clamped.x
            case .opacity:
                return layer.transform.opacity.evaluate(at: localTime)
            }

        case let .effectParameter(effectInstanceID, parameterKey, component):
            guard let fx = layer.effects.first(where: { $0.id == effectInstanceID }) else {
                return 0.0
            }
            let desc = EffectRegistry.shared.descriptor(for: fx.effectID)
            let paramDesc = desc?.parameters.first(where: { $0.key == parameterKey })
            let evaluated: PropertyValue
            if let prop = fx.parameters[parameterKey] {
                evaluated = prop.evaluate(at: localTime)
            } else if let paramDesc {
                evaluated = paramDesc.defaultValue
            } else {
                return 0.0
            }
            return Self.extractScalarComponent(
                from: evaluated,
                component: component,
                parameterDescriptor: paramDesc
            )
        }
    }

    public func scalarValueMetadata(
        for layer: Layer,
        target: GraphCurveTarget
    ) -> (min: Double, max: Double, unit: String, defaultValue: Double) {
        switch target {
        case .transform(let channel):
            switch channel {
            case .positionX, .positionY:
                return (min: -1500.0, max: 1500.0, unit: "px", defaultValue: 0.0)
            case .scale, .scaleX, .scaleY:
                return (min: 0.0, max: 500.0, unit: "%", defaultValue: 100.0)
            case .rotation:
                return (min: -360.0, max: 360.0, unit: "°", defaultValue: 0.0)
            case .anchorX:
                let compW = max(1.0, Double(activeComposition.width))
                return (min: 0.0, max: compW, unit: "px", defaultValue: compW * 0.5)
            case .anchorY:
                let compH = max(1.0, Double(activeComposition.height))
                return (min: 0.0, max: compH, unit: "px", defaultValue: compH * 0.5)
            case .opacity:
                return (min: 0.0, max: 100.0, unit: "%", defaultValue: 100.0)
            }

        case let .effectParameter(effectInstanceID, parameterKey, component):
            guard let fx = layer.effects.first(where: { $0.id == effectInstanceID }),
                  let desc = EffectRegistry.shared.descriptor(for: fx.effectID),
                  let param = desc.parameters.first(where: { $0.key == parameterKey }) else {
                return (min: -100.0, max: 100.0, unit: "", defaultValue: 0.0)
            }
            let unit = param.unitLabel ?? ""
            let defVal = Self.extractScalarComponent(
                from: param.defaultValue,
                component: component,
                parameterDescriptor: param
            )
            switch param.type {
            case .float, .angle:
                let lo = param.minValue ?? -100.0
                let hi = param.maxValue ?? 100.0
                let safeHi = hi > lo ? hi : lo + 1.0
                return (min: lo, max: safeHi, unit: unit, defaultValue: defVal)
            case .vec2:
                let range = Self.effectVec2Range(
                    effectID: fx.effectID,
                    key: param.key,
                    minValue: param.minValue,
                    maxValue: param.maxValue
                )
                return (min: range.lowerBound, max: range.upperBound, unit: unit, defaultValue: defVal)
            case .vec3:
                let lo = param.minValue ?? -1.0
                let hi = param.maxValue ?? 1.0
                let safeHi = hi > lo ? hi : lo + 1.0
                return (min: lo, max: safeHi, unit: unit, defaultValue: defVal)
            case .bool:
                return (min: 0.0, max: 1.0, unit: "", defaultValue: defVal)
            case .enumChoice:
                let count = param.enumOptions?.count ?? 2
                let hi = Double(max(1, count - 1))
                return (min: 0.0, max: hi, unit: "", defaultValue: defVal)
            case .color:
                return (min: 0.0, max: 1.0, unit: "", defaultValue: defVal)
            case .resource:
                return (min: -100.0, max: 100.0, unit: unit, defaultValue: defVal)
            }
        }
    }

    public func setScalarValue(
        layerID: UUID,
        target: GraphCurveTarget,
        value: Double,
        isContinuous: Bool
    ) {
        guard value.isFinite else { return }
        let time = playheadTime

        func applyMutation(label: String, _ body: (inout Project) -> Void) {
            if isContinuous {
                document.applyContinuousEdit(body)
                documentRevision &+= 1
            } else {
                let didChange = document.mutate(label: label, body)
                if didChange {
                    documentRevision &+= 1
                    syncCurrentProjectInLobby()
                    scheduleAutoSave()
                }
            }
        }

        switch target {
        case .transform(let channel):
            switch channel {
            case .positionX, .positionY:
                let isY = (channel == .positionY)
                applyMutation(label: isY ? "調整位置 Y" : "調整位置 X") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    Self.applyPositionAxis(
                        value,
                        isY: isY,
                        to: &proj.compositions[cIdx].layers[lIdx].transform,
                        localTime: lt,
                        tolerance: 0.015
                    )
                }

            case .scale:
                let clamped = value.clamped(to: 0.0...500.0)
                applyMutation(label: "調整縮放") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    Self.applyScale(
                        clamped,
                        axis: .both,
                        to: &proj.compositions[cIdx].layers[lIdx].transform,
                        localTime: lt,
                        tolerance: 0.015
                    )
                }

            case .scaleX:
                let clamped = value.clamped(to: 0.0...500.0)
                applyMutation(label: "調整縮放 X") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    Self.applyScale(
                        clamped,
                        axis: .x,
                        to: &proj.compositions[cIdx].layers[lIdx].transform,
                        localTime: lt,
                        tolerance: 0.015
                    )
                }

            case .scaleY:
                let clamped = value.clamped(to: 0.0...500.0)
                applyMutation(label: "調整縮放 Y") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    Self.applyScale(
                        clamped,
                        axis: .y,
                        to: &proj.compositions[cIdx].layers[lIdx].transform,
                        localTime: lt,
                        tolerance: 0.015
                    )
                }

            case .rotation:
                applyMutation(label: "調整旋轉") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    Self.applyScalarValue(
                        value,
                        to: &proj.compositions[cIdx].layers[lIdx].transform.rotation,
                        localTime: lt,
                        tolerance: 0.015
                    )
                }

            case .anchorX, .anchorY:
                let isY = (channel == .anchorY)
                let comp = activeComposition
                let compW = max(1.0, Double(comp.width))
                let compH = max(1.0, Double(comp.height))
                let assetsByID = Dictionary(uniqueKeysWithValues: project.assets.map { ($0.id, $0) })
                guard let layer = comp.layers.first(where: { $0.id == layerID }) else { return }

                let currentCanvas = rotationAnchorInCanvas(for: layer)
                let candidate = isY
                    ? Vec2(x: currentCanvas.x, y: value)
                    : Vec2(x: value, y: currentCanvas.y)
                let targetPoint = LayerTransformResolver.clampedAnchorToComposition(
                    candidate,
                    compositionWidth: compW,
                    compositionHeight: compH
                )
                let resolved = LayerTransformResolver.resolveAnchorMove(
                    toWorldPoint: targetPoint,
                    for: layer,
                    in: comp,
                    assetsByID: assetsByID,
                    allCompositions: project.compositions,
                    at: time
                )
                let rotDeg = layer.transform.rotation.evaluate(at: time - layer.startTime)
                let needsPositionComp = abs(rotDeg) >= 1e-6 || layer.type == .text

                applyMutation(label: isY ? "調整旋轉錨點 Y" : "調整旋轉錨點 X") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    if layer.type == .text { proj.compositions[cIdx].layers[lIdx].transform.customTextAnchor = true }
                    Self.applyAnchorPoint(
                        resolved.anchorPoint,
                        to: &proj.compositions[cIdx].layers[lIdx].transform,
                        localTime: lt,
                        tolerance: 0.015
                    )
                    if needsPositionComp {
                        Self.applyPosition(
                            resolved.position,
                            to: &proj.compositions[cIdx].layers[lIdx].transform,
                            localTime: lt,
                            tolerance: 0.015
                        )
                    }
                }

            case .opacity:
                let clamped = value.clamped(to: 0.0...100.0)
                applyMutation(label: "調整不透明度") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                    Self.applyScalarValue(
                        clamped,
                        to: &proj.compositions[cIdx].layers[lIdx].transform.opacity,
                        localTime: lt,
                        tolerance: 0.015
                    )
                }
            }

        case let .effectParameter(effectInstanceID, parameterKey, component):
            applyMutation(label: "調整特效參數") { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj),
                      let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }),
                      let eIdx = proj.compositions[cIdx].layers[lIdx].effects.firstIndex(where: { $0.id == effectInstanceID }) else {
                    return
                }
                let fx = proj.compositions[cIdx].layers[lIdx].effects[eIdx]
                let desc = EffectRegistry.shared.descriptor(for: fx.effectID)
                let paramDesc = desc?.parameters.first(where: { $0.key == parameterKey })
                let defaultVal = paramDesc?.defaultValue ?? .double(0.0)
                var property = fx.parameters[parameterKey] ?? AnimatableProperty(staticValue: defaultVal)
                let lt = max(.zero, time - proj.compositions[cIdx].layers[lIdx].startTime)
                let currentEvaluated = property.evaluate(at: lt)
                let updatedValue = Self.replacingScalarComponent(
                    in: currentEvaluated,
                    component: component,
                    value: value,
                    parameterDescriptor: paramDesc
                )

                if property.keyframes.isEmpty {
                    property.staticValue = updatedValue
                } else if let kfIdx = Self.closestKeyframeIndex(in: property.keyframes, to: lt, tolerance: 0.015) {
                    property.keyframes[kfIdx].value = updatedValue
                    property.staticValue = updatedValue
                } else {
                    let interp: KeyframeInterpolation = {
                        switch updatedValue {
                        case .bool, .enumIndex, .path, .resourceRef: return .hold
                        default: return .bezier
                        }
                    }()
                    property.upsertKeyframe(Keyframe(time: lt, value: updatedValue, interpolation: interp))
                    property.staticValue = updatedValue
                }
                proj.compositions[cIdx].layers[lIdx].effects[eIdx].parameters[parameterKey] = property
            }
        }
    }

    private func defaultEffectParameterValue(
        layerID: UUID,
        effectID: UUID,
        key: String
    ) -> PropertyValue {
        if let layer = activeComposition.layers.first(where: { $0.id == layerID }),
           let fx = layer.effects.first(where: { $0.id == effectID }),
           let desc = EffectRegistry.shared.descriptor(for: fx.effectID),
           let param = desc.parameters.first(where: { $0.key == key }) {
            return param.defaultValue
        }
        return .double(0.0)
    }

    private static func applyScalarValue(
        _ value: Double,
        to property: inout AnimatableProperty<Double>,
        localTime: RationalTime,
        tolerance: Double = 0.015
    ) {
        if property.keyframes.isEmpty {
            property.staticValue = value
        } else if let idx = closestKeyframeIndex(in: property.keyframes, to: localTime, tolerance: tolerance) {
            property.keyframes[idx].value = value
            property.staticValue = value
        } else {
            property.upsertKeyframe(Keyframe(time: localTime, value: value, interpolation: .bezier))
            property.staticValue = value
        }
    }

    private static func extractScalarComponent(
        from propertyValue: PropertyValue,
        component: EffectParameterComponent,
        parameterDescriptor: ParameterDescriptor?
    ) -> Double {
        switch propertyValue {
        case .double(let v):
            return v
        case .vec2(let v):
            return component == .y ? v.y : v.x
        case .vec3(let v):
            switch component {
            case .y: return v.y
            case .z: return v.z
            case .x, .scalar: return v.x
            }
        case .bool(let b):
            return b ? 1.0 : 0.0
        case .enumIndex(let s):
            if let options = parameterDescriptor?.enumOptions,
               let idx = options.firstIndex(of: s) {
                return Double(idx)
            }
            return 0.0
        case .color(let c):
            switch component {
            case .x: return c.r
            case .y: return c.g
            case .z: return c.b
            case .scalar: return (c.r + c.g + c.b) / 3.0
            }
        case .path, .resourceRef:
            return 0.0
        }
    }

    private static func replacingScalarComponent(
        in base: PropertyValue,
        component: EffectParameterComponent,
        value: Double,
        parameterDescriptor: ParameterDescriptor?
    ) -> PropertyValue {
        switch base {
        case .double:
            return .double(value)
        case .vec2(var v):
            if component == .y {
                v.y = value
            } else {
                v.x = value
            }
            return .vec2(v)
        case .vec3(var v):
            switch component {
            case .y: v.y = value
            case .z: v.z = value
            case .x, .scalar: v.x = value
            }
            return .vec3(v)
        case .bool:
            return .bool(value >= 0.5)
        case .enumIndex(let current):
            if let options = parameterDescriptor?.enumOptions, !options.isEmpty {
                let idx = max(0, min(options.count - 1, Int(value.rounded())))
                return .enumIndex(options[idx])
            }
            return .enumIndex(current)
        case .color(var c):
            let clamped = value.clamped(to: 0.0...1.0)
            switch component {
            case .x: c.r = clamped
            case .y: c.g = clamped
            case .z: c.b = clamped
            case .scalar:
                c.r = clamped
                c.g = clamped
                c.b = clamped
            }
            return .color(c)
        case .path, .resourceRef:
            return base
        }
    }

    private static func effectVec2Range(
        effectID: String,
        key: String,
        minValue: Double?,
        maxValue: Double?
    ) -> ClosedRange<Double> {
        if let minValue, let maxValue, maxValue > minValue {
            return minValue...maxValue
        }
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
            return -100.0...100.0
        }
    }

    /// 套用內建 `sample-presets.json` 範本預設至指定（或目前）專案與圖層，或新增置頂調整圖層套用。
    public func applyBuiltinPreset(
        payload: PresetPayload,
        name: String? = nil,
        toProjectID targetProjectID: UUID? = nil,
        targetLayerID explicitLayerID: UUID? = nil,
        createNewAdjustmentLayer: Bool = false
    ) {
        if let targetProjectID,
           let targetProject = projects.first(where: { $0.id == targetProjectID }) {
            if !isEditorPresented || document.project.id != targetProject.id {
                openProject(targetProject)
            }
        } else if !isEditorPresented {
            if let existing = projects.first {
                openProject(existing)
            } else {
                createProject(
                    name: name ?? "MotionFX 專案",
                    width: 1080,
                    height: 1920,
                    fps: 60.0
                )
            }
        }

        let time = playheadTime
        let chosenLayerID = createNewAdjustmentLayer ? nil : (explicitLayerID ?? selectedLayerID)
        if let layerID = chosenLayerID,
           activeComposition.layers.contains(where: { $0.id == layerID && $0.type != .audio }) {
            selectedLayerID = layerID
            document.mutate(label: "套用內建預設") { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj),
                      let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                    return
                }
                PresetApplier.apply(
                    preset: payload,
                    to: &proj.compositions[cIdx].layers[lIdx],
                    playheadTime: time
                )
            }
            documentRevision &+= 1
            selectedEffectID = selectedLayer?.effects.last?.id
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        } else {
            var adjLayer = Layer(
                name: name ?? "內建預設調整層",
                type: .adjustment,
                inPoint: .zero,
                outPoint: activeComposition.duration,
                payload: .adjustment
            )
            PresetApplier.apply(preset: payload, to: &adjLayer, playheadTime: time)
            addLayer(adjLayer)
        }
        inspectorTab = .effects
        isEditorPresented = true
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
        scheduleAutoSave()
    }

    public func setSeparateScaleDimensions(layerID: UUID, enabled: Bool) {
        document.mutate(label: enabled ? "分離縮放 X/Y 維度" : "合併縮放 X/Y 維度") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            proj.compositions[cIdx].layers[lIdx].transform.setSeparateScaleDimensions(enabled)
            proj.compositions[cIdx].layers[lIdx].transform.uniformScaleLocked = !enabled
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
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
        scheduleAutoSave()
    }

    public func updateInterpolation(layerID: UUID, config: FrameInterpolationConfig) {
        var didInvalidateCache = false
        document.mutate(label: "更新插值設定") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                return
            }
            let old = proj.compositions[cIdx].layers[lIdx].frameInterpolation
            var next = config
            let paramsChanged = (old.mode != next.mode)
                || (abs(old.sceneCutThreshold - next.sceneCutThreshold) > 1e-6)
                || (old.rifeModelVariant != next.rifeModelVariant)
                || old.rifePreviewVariant != next.rifePreviewVariant
            let cacheKeyUnchanged = (old.prebakeCacheKey == next.prebakeCacheKey)
            if paramsChanged && cacheKeyUnchanged && next.prebakeCacheKey != nil {
                next.prebakeCacheKey = nil
                didInvalidateCache = true
            }
            proj.compositions[cIdx].layers[lIdx].frameInterpolation = next
        }
        if didInvalidateCache {
            invalidatePrebakeUIState(for: layerID)
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func beginSpeedEdit(_ layer: Layer) {
        guard speedBase == nil, !isTimelineMultiSelectMode else { return }
        pause()
        speedBase = layer
        speedDuration = activeComposition.duration
        document.beginContinuousEdit(label: "調整變速")
    }

    public func endSpeedEdit() {
        guard speedBase != nil else { return }
        speedBase = nil
        document.commitContinuousEdit()
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func editSpeed(_ id: UUID, label: String = "調整變速", _ change: (inout Layer) -> Void) {
        guard !isTimelineMultiSelectMode, var next = activeComposition.layers.first(where: { $0.id == id }),
              next.supportsSpeed, speedBase == nil || speedBase?.id == id else { return }
        let duration = speedBase == nil ? activeComposition.duration : speedDuration
        let original = next
        change(&next)
        guard next != original else { return }
        next.frameInterpolation.prebakeCacheKey = nil
        if speedBase == nil || bakeTasks[id] != nil || original.frameInterpolation.prebakeCacheKey != nil {
            invalidatePrebakeUIState(for: id)
        }
        func update(_ project: inout Project) {
            guard let c = Self.activeCompositionIndex(in: project),
                  let i = project.compositions[c].layers.firstIndex(where: { $0.id == id }) else { return }
            project.compositions[c].layers[i] = next
            project.compositions[c].duration = max(duration, next.outPoint)
        }
        if speedBase != nil { document.applyContinuousEdit(update) }
        else { document.mutate(label: label, update) }
        documentRevision &+= 1
        if speedBase == nil {
            syncCurrentProjectInLobby()
            scheduleAutoSave()
        }
    }

    public func setLinearSpeed(_ value: Double, for layer: Layer) {
        editSpeed(layer.id) { current in
            if let base = speedBase { current = base }
            current.setLinearSpeed(value)
        }
    }

    public func editTrack(_ layer: Layer, _ change: (inout TimeRemapTrack) -> Void) {
        editSpeed(layer.id) { current in
            guard var track = current.timeRemap, current.usesCurve else { return }
            let previous = track
            change(&track)
            if track.isSimple && track.simplePoints != previous.simplePoints {
                track.logarithmicSimpleSpeed = true
            }
            if track.mode == .speedRamp && !track.isSimple && track.speedPoints != previous.speedPoints {
                track.usesProGraphScale = true
            }
            current.applyTrack(track)
        }
    }

    private func invalidatePrebakeUIState(for layerID: UUID) {
        bakeTasks[layerID]?.cancel()
        bakeTasks.removeValue(forKey: layerID)
        bakeProgressByLayer.removeValue(forKey: layerID)
        bakeErrorByLayer.removeValue(forKey: layerID)
        #if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
        if let actor = exportBakeActor {
            Task {
                await actor.cancelPrebake(for: layerID)
            }
        }
        #endif
    }

    // MARK: - Real RIFE Prebake Pipeline

    public func triggerPrebake(layerID: UUID) {
        bakeTasks[layerID]?.cancel()
        bakeErrorByLayer[layerID] = nil

        guard let layer = activeComposition.layers.first(where: { $0.id == layerID }) else {
            bakeErrorByLayer[layerID] = "找不到指定的圖層。"
            return
        }

        guard case let .video(assetID, _) = layer.payload,
              let assetURL = resolvedAssetURL(for: assetID),
              FileManager.default.fileExists(atPath: assetURL.path) else {
            bakeProgressByLayer.removeValue(forKey: layerID)
            bakeErrorByLayer[layerID] = "僅支援對已匯入真實檔案的影片圖層進行光流預烘焙。"
            return
        }

        #if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
        guard let actor = exportBakeActor else {
            bakeProgressByLayer.removeValue(forKey: layerID)
            bakeErrorByLayer[layerID] = "目前環境無法初始化 Metal 預烘焙引擎。"
            return
        }

        let targetProjectID = project.id
        let comp = activeComposition
        let outputSize = (width: max(2, comp.width), height: max(2, comp.height))
        let outputFPS = max(1.0, comp.fps)
        bakeProgressByLayer[layerID] = 0.01

        bakeTasks[layerID] = Task { @MainActor [weak self] in
            let stream = await actor.prebakeClip(
                layer: layer,
                assetURL: assetURL,
                outputFPS: outputFPS,
                outputSize: outputSize
            )
            for await progress in stream {
                guard !Task.isCancelled, let self, self.project.id == targetProjectID else {
                    await actor.cancelPrebake(for: layerID)
                    return
                }
                self.bakeProgressByLayer[layerID] = progress.fraction
            }
            guard !Task.isCancelled, let self, self.project.id == targetProjectID else { return }

            if let cacheKey = await actor.lastBakedCacheKey(for: layerID) {
                self.document.mutate(label: "預烘焙補幀快取") { proj in
                    guard let cIdx = Self.activeCompositionIndex(in: proj),
                          let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else {
                        return
                    }
                    proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = cacheKey
                }
                self.documentRevision &+= 1
                self.bakeProgressByLayer[layerID] = 1.0
                self.bakeErrorByLayer[layerID] = nil
                self.syncCurrentProjectInLobby()
                self.scheduleAutoSave()
                await self.refreshPrebakeCacheSize()
            } else {
                let err = await actor.recentError
                self.bakeProgressByLayer.removeValue(forKey: layerID)
                self.bakeErrorByLayer[layerID] = err?.localizedDescription ?? "預烘焙未產生快取檔案，請確認影片與模型狀態。"
            }
        }
        #else
        bakeProgressByLayer.removeValue(forKey: layerID)
        bakeErrorByLayer[layerID] = "目前平台不支援 AVFoundation / Metal 預烘焙。"
        #endif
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
            var availableModules = Set(rifeModels.filter(\.isDownloaded).map(\.id))
            for (legacy, fallback) in RIFEModelVariant.legacyIDs {
                if availableModules.contains(legacyModelIDs[legacy] ?? fallback.rawValue) {
                    availableModules.insert(legacy)
                }
            }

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
            scheduleAutoSave()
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
            Task { [storage] in
                try? await storage.saveProject(importedProject)
            }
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
        let safeW = CanvasDimensionLimits.sanitized(width)
        let safeH = CanvasDimensionLimits.sanitized(height)
        let safeFPS = fps.isFinite ? Swift.min(Swift.max(fps, 1.0), 240.0) : 60.0
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "未命名專案 \(projects.count + 1)" : trimmed
        let comp = Composition(
            name: "主合成",
            width: safeW,
            height: safeH,
            fps: safeFPS,
            duration: .fromSeconds(10.0),
            backgroundColor: RGBA(r: 0.05, g: 0.06, b: 0.08, a: 1.0),
            layers: []
        )
        let newProject = Project(
            name: title,
            globalExportSettings: ExportSettings(width: safeW, height: safeH, fps: safeFPS),
            compositions: [comp],
            activeCompositionID: comp.id
        )
        projects.insert(newProject, at: 0)
        openProject(newProject)
        Task { [storage] in
            try? await storage.saveProject(newProject)
        }
    }

    public func updateActiveCompositionCanvas(
        width: Int,
        height: Int,
        fps: Double? = nil,
        scaleMatchingSolids: Bool = true
    ) {
        let newW = CanvasDimensionLimits.sanitized(width)
        let newH = CanvasDimensionLimits.sanitized(height)
        let clampedFPS = fps.map { value -> Double in
            value.isFinite ? Swift.min(Swift.max(value, 1.0), 240.0) : 60.0
        }

        var invalidatedLayerIDs: [UUID] = []

        document.mutate(label: "調整畫布尺寸") { proj in
            guard let cIdx = Self.activeCompositionIndex(in: proj) else { return }
            let prevW = proj.compositions[cIdx].width
            let prevH = proj.compositions[cIdx].height
            let prevFPS = proj.compositions[cIdx].fps
            let didChangeSpec = (newW != prevW) || (newH != prevH) || (clampedFPS != nil && clampedFPS != prevFPS)

            proj.compositions[cIdx].width = newW
            proj.compositions[cIdx].height = newH
            proj.globalExportSettings.width = newW
            proj.globalExportSettings.height = newH
            if let clampedFPS {
                proj.compositions[cIdx].fps = clampedFPS
                proj.globalExportSettings.fps = clampedFPS
            }

            for lIdx in proj.compositions[cIdx].layers.indices {
                if scaleMatchingSolids,
                   case let .solid(color, sw, sh) = proj.compositions[cIdx].layers[lIdx].payload,
                   sw == prevW && sh == prevH {
                    proj.compositions[cIdx].layers[lIdx].payload = .solid(
                        color: color,
                        width: newW,
                        height: newH
                    )
                }

                if didChangeSpec {
                    if proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey != nil {
                        proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                    }
                    invalidatedLayerIDs.append(proj.compositions[cIdx].layers[lIdx].id)
                }
            }
        }

        for layerID in invalidatedLayerIDs {
            invalidatePrebakeUIState(for: layerID)
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()
    }

    public func openProject(_ target: Project) {
        pause()
        exitTimelineMultiSelectMode(restoreSelection: false)
        autoSaveWorkItem?.cancel()
        audioAnalysisToken &+= 1
        audioAnalysisTask?.cancel()
        audioAnalysisTask = nil
        isAnalyzingAudio = false
        loadDocumentSilently(target)
        lastExportedVideoURL = nil
        lastExportError = nil
        exportETA = nil
        isExportThermalThrottled = false
        bakeErrorByLayer.removeAll()
        waveformPeaks = []
        isEditorPresented = true
        syncAudioWaveformStateAfterStateChange()
    }

    public func duplicateProject(_ target: Project) {
        let copyID = UUID()
        let copy = Project(
            id: copyID,
            name: "\(target.name) 副本",
            assets: target.assets,
            beatMarkers: target.beatMarkers,
            savedCurves: target.savedCurves,
            globalExportSettings: target.globalExportSettings,
            compositions: target.compositions,
            activeCompositionID: target.activeCompositionID
        )

        let sourceAssetsDir = storage.assetsDirectoryURL(for: target.id)
        let destAssetsDir = storage.assetsDirectoryURL(for: copyID)
        Task { @MainActor [weak self, storage] in
            let fm = FileManager.default
            if fm.fileExists(atPath: sourceAssetsDir.path) {
                try? fm.createDirectory(at: destAssetsDir.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: sourceAssetsDir, to: destAssetsDir)
            }
            try? await storage.saveProject(copy)
            guard let self else { return }
            if !self.projects.contains(where: { $0.id == copy.id }) {
                self.projects.insert(copy, at: 0)
            }
        }
    }

    public func deleteProject(id: UUID) {
        let deletingActive = (document.project.id == id)
        if deletingActive {
            autoSaveWorkItem?.cancel()
            audioAnalysisToken &+= 1
            audioAnalysisTask?.cancel()
            audioAnalysisTask = nil
            isAnalyzingAudio = false
            waveformPeaks = []
        }
        projects.removeAll { $0.id == id }
        if deletingActive {
            if let fallback = projects.first {
                loadDocumentSilently(fallback)
            } else {
                loadDocumentSilently(Self.makeStarterProject())
            }
            isEditorPresented = false
            syncAudioWaveformStateAfterStateChange()
        }
        Task { [storage] in
            try? await storage.deleteProject(id: id)
        }
    }

    // MARK: - Real Video Export Pipeline

    public func startExport() {
        guard !isExporting, !savingPhoto else { return }
        photoMessage = nil
        exportTask?.cancel()
        lastExportError = nil
        lastExportedVideoURL = nil
        exportETA = nil
        isExportThermalThrottled = false
        exportProgress = 0.0

        #if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
        guard let actor = exportBakeActor else {
            lastExportError = "目前環境無法初始化 Metal / AVAssetWriter 匯出引擎。"
            isExporting = false
            return
        }

        let currentProject = project
        let comp = activeComposition
        let assetsByID = Dictionary(uniqueKeysWithValues: currentProject.assets.map { ($0.id, $0) })
        let assetURLs = resolvedAssetURLs(for: currentProject)
        var settings = currentProject.globalExportSettings
        settings.width = CanvasDimensionLimits.sanitized(comp.width)
        settings.height = CanvasDimensionLimits.sanitized(comp.height)
        settings.fps = max(1.0, comp.fps)
        settings.codec = settings.codec.normalizedForMP4
        settings.bitrateMbps = Double(settings.effectiveVideoBitrateKbps) / 1000.0
        settings.upscaler = upscalerConfig

        let fileExtension = "mp4"
        let safeName = Self.sanitizeFilename(currentProject.name)
        let timestamp = Int(Date().timeIntervalSince1970)
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName)-\(timestamp).\(fileExtension)")

        let exportCompositions = canvasCompositions
        isExporting = true
        exportTask = Task { @MainActor [weak self] in
            let stream = await actor.export(
                composition: comp,
                assetsByID: assetsByID,
                assetURLs: assetURLs,
                settings: settings,
                outputURL: outputURL,
                allCompositions: exportCompositions
            )

            for await progress in stream {
                guard !Task.isCancelled, let self else {
                    await actor.cancel()
                    return
                }
                self.exportProgress = progress.fraction
                self.exportETA = progress.estimatedRemainingSeconds
                self.isExportThermalThrottled = progress.isThermalThrottled
            }

            guard !Task.isCancelled, let self else { return }
            let error = await actor.recentError
            let attrs = try? FileManager.default.attributesOfItem(atPath: outputURL.path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            self.isExporting = false
            self.exportETA = nil
            self.isExportThermalThrottled = false

            if error == nil && FileManager.default.fileExists(atPath: outputURL.path) && fileSize > 0 {
                self.lastExportedVideoURL = outputURL
                self.lastExportError = nil
                self.exportProgress = 1.0
                if self.saveExportsToPhotos { await self.saveVideoToPhotos(outputURL) }
            } else {
                self.lastExportedVideoURL = nil
                self.lastExportError = error?.localizedDescription ?? "匯出失敗：未產生有效的影片檔案。"
                self.exportProgress = 0.0
            }
        }
        #else
        lastExportError = "目前平台不支援 AVFoundation / Metal 影片匯出。"
        isExporting = false
        exportProgress = 0.0
        #endif
    }

    public func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        exportProgress = 0.0
        exportETA = nil
        isExportThermalThrottled = false
        #if canImport(AVFoundation) && canImport(CoreVideo) && canImport(Metal)
        if let actor = exportBakeActor {
            Task {
                await actor.cancel()
            }
        }
        #endif
    }

    // MARK: - Real RIFE Model Management

    public func refreshRIFEModelStatuses() async {
        legacyModelIDs = await rifeModelManager.legacySelections()
        for variant in RIFEModelVariant.allCases {
            let installed = await rifeModelManager.isInstalled(variant)
            let bytes = await rifeModelManager.installedSizeBytes(for: variant)
            let err = await rifeModelManager.lastError(for: variant)
            guard let idx = rifeModels.firstIndex(where: { $0.id == variant.rawValue }) else { continue }
            rifeModels[idx].isDownloaded = installed
            rifeModels[idx].installedSizeBytes = bytes
            if installed {
                rifeModels[idx].downloadProgress = 1.0
                rifeModels[idx].isDownloading = false
                rifeModels[idx].isVerifying = false
                rifeModels[idx].downloadedBytes = 0
                rifeModels[idx].totalBytes = 0
                rifeModels[idx].sizeLabel = Self.formatByteCount(bytes > 0 ? bytes : variant.approximateSizeBytes)
                rifeModels[idx].errorMessage = nil
            } else {
                if !rifeModels[idx].isDownloading {
                    rifeModels[idx].downloadProgress = 0.0
                    rifeModels[idx].isVerifying = false
                    rifeModels[idx].downloadedBytes = 0
                    rifeModels[idx].totalBytes = 0
                }
                rifeModels[idx].sizeLabel = Self.formatByteCount(variant.approximateSizeBytes)
                if let err {
                    rifeModels[idx].errorMessage = err.localizedDescription
                }
            }
        }
    }

    public func downloadRIFEModel(id: String) {
        guard let idx = rifeModels.firstIndex(where: { $0.id == id }),
              !rifeModels[idx].isDownloaded,
              !rifeModels[idx].isDownloading else { return }

        guard let variant = RIFEModelVariant(rawValue: id) else {
            rifeModels[idx].errorMessage = "不支援的模型識別碼：\(id)"
            return
        }

        rifeModels[idx].isDownloading = true
        rifeModels[idx].downloadProgress = 0.0
        rifeModels[idx].isVerifying = false
        rifeModels[idx].downloadedBytes = 0
        rifeModels[idx].totalBytes = variant.approximateSizeBytes
        rifeModels[idx].errorMessage = nil

        modelDownloadTasks[id]?.cancel()
        modelDownloadTasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            let stream = await self.rifeModelManager.downloadModel(variant)
            for await progress in stream {
                guard !Task.isCancelled,
                      let currentIdx = self.rifeModels.firstIndex(where: { $0.id == id }) else {
                    await self.rifeModelManager.cancelDownload(variant)
                    return
                }
                self.rifeModels[currentIdx].downloadProgress = progress.fraction
                self.rifeModels[currentIdx].isVerifying = progress.isVerifying
                self.rifeModels[currentIdx].downloadedBytes = progress.bytesWritten
                self.rifeModels[currentIdx].totalBytes = progress.totalBytes
                if progress.isComplete {
                    self.rifeModels[currentIdx].isDownloaded = true
                }
            }

            guard !Task.isCancelled,
                  let finalIdx = self.rifeModels.firstIndex(where: { $0.id == id }) else { return }
            let installed = await self.rifeModelManager.isInstalled(variant)
            let bytes = await self.rifeModelManager.installedSizeBytes(for: variant)
            let err = await self.rifeModelManager.lastError(for: variant)

            self.rifeModels[finalIdx].isDownloading = false
            self.rifeModels[finalIdx].isVerifying = false
            self.rifeModels[finalIdx].downloadedBytes = 0
            self.rifeModels[finalIdx].totalBytes = 0
            self.rifeModels[finalIdx].isDownloaded = installed
            self.rifeModels[finalIdx].installedSizeBytes = bytes
            if installed {
                await FrameInterpolatorEngine.shared.invalidateLoadedModel(variant)
                self.rifeModels[finalIdx].downloadProgress = 1.0
                self.rifeModels[finalIdx].sizeLabel = Self.formatByteCount(bytes > 0 ? bytes : variant.approximateSizeBytes)
                self.rifeModels[finalIdx].errorMessage = nil
            } else {
                self.rifeModels[finalIdx].downloadProgress = 0.0
                self.rifeModels[finalIdx].errorMessage = err?.localizedDescription ?? "模型下載或 SHA-256 校驗失敗，請確認網路或權重伺服器。"
            }
        }
    }

    public func cancelRIFEModelDownload(id: String) {
        modelDownloadTasks[id]?.cancel()
        modelDownloadTasks[id] = nil
        if let idx = rifeModels.firstIndex(where: { $0.id == id }) {
            rifeModels[idx].isDownloading = false
            rifeModels[idx].isVerifying = false
            rifeModels[idx].downloadProgress = 0.0
            rifeModels[idx].downloadedBytes = 0
            rifeModels[idx].totalBytes = 0
        }
        if let variant = RIFEModelVariant(rawValue: id) {
            Task { [rifeModelManager] in
                await rifeModelManager.cancelDownload(variant)
            }
        }
    }

    public func deleteRIFEModel(id: String) {
        cancelRIFEModelDownload(id: id)
        guard let variant = RIFEModelVariant(rawValue: id) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.rifeModelManager.deleteModel(variant)
                await FrameInterpolatorEngine.shared.invalidateLoadedModel(variant)
                await self.refreshRIFEModelStatuses()
            } catch {
                if let idx = self.rifeModels.firstIndex(where: { $0.id == id }) {
                    self.rifeModels[idx].errorMessage = "刪除模型失敗：\(error.localizedDescription)"
                }
            }
        }
    }

    public func clearPrebakeCache() {
        for task in bakeTasks.values {
            task.cancel()
        }
        bakeTasks.removeAll()
        bakeProgressByLayer.removeAll()
        bakeErrorByLayer.removeAll()
        document.mutate(label: "清除預烘焙快取") { proj in
            for cIdx in proj.compositions.indices {
                for lIdx in proj.compositions[cIdx].layers.indices {
                    proj.compositions[cIdx].layers[lIdx].frameInterpolation.prebakeCacheKey = nil
                }
            }
        }
        documentRevision &+= 1
        syncCurrentProjectInLobby()
        scheduleAutoSave()

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.bakeCacheManager.purgeAll()
            await self.refreshPrebakeCacheSize()
        }
    }

    // MARK: - Private Helpers

    private func loadDocumentSilently(_ target: Project) {
        copiedEffect = nil
        isSuppressingAutoSave = true
        isTransformSliderEditing = false
        isEffectSliderEditing = false
        isLayerTrimming = false
        isLayerTimelineDragging = false
        isActivelyRotating = false
        activeAnchorSnapPoint = nil
        activeGraphTarget = .transform(.positionY)
        selectedTimelineKeyframeLayerID = nil
        selectedTimelineKeyframeMembers = []
        lastScalarSnapKey = nil
        clearActiveSnapGuides()
        document = EditorDocument(project: target)
        documentRevision &+= 1
        restoreNavigation()
        playheadTime = .zero
        upscalerConfig = target.globalExportSettings.upscaler
        selectedLayerID = activeComposition.layers.first?.id
        selectedEffectID = activeComposition.layers.first?.effects.last?.id
        isSuppressingAutoSave = false
    }

    private func scheduleAutoSave() {
        autoSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                var snapshot = self.document.project
                snapshot.globalExportSettings.upscaler = self.upscalerConfig
                try? await self.storage.saveProject(snapshot)
            }
        }
        autoSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func syncAudioWaveformStateAfterStateChange() {
        if !hasAudioLayers {
            audioAnalysisToken &+= 1
            audioAnalysisTask?.cancel()
            audioAnalysisTask = nil
            isAnalyzingAudio = false
            waveformPeaks = []
        } else {
            refreshAudioWaveformForCurrentProjectIfAvailable()
        }
    }

    private func refreshAudioWaveformForCurrentProjectIfAvailable() {
        guard let audioLayer = primaryAudioLayer,
              case let .audio(assetID, _) = audioLayer.payload else {
            audioAnalysisToken &+= 1
            audioAnalysisTask?.cancel()
            audioAnalysisTask = nil
            isAnalyzingAudio = false
            waveformPeaks = []
            return
        }
        guard let localURL = resolvedAssetURL(for: assetID),
              FileManager.default.fileExists(atPath: localURL.path) else {
            waveformPeaks = []
            return
        }

        audioAnalysisTask?.cancel()
        audioAnalysisTask = Task { @MainActor [weak self] in
            await self?.analyzeAudioAsset(
                assetID: assetID,
                layerID: audioLayer.id,
                url: localURL,
                replaceAutoBeats: false
            )
        }
    }

    private func analyzeAudioAsset(
        assetID: UUID,
        layerID: UUID?,
        url: URL,
        replaceAutoBeats: Bool
    ) async {
        #if canImport(AVFoundation) && canImport(CoreMedia)
        let targetProjectID = project.id
        audioAnalysisToken &+= 1
        let token = audioAnalysisToken
        isAnalyzingAudio = true
        defer {
            if audioAnalysisToken == token {
                isAnalyzingAudio = false
            }
        }

        do {
            let analysis = try await AudioWaveformAnalyzer.analyze(url: url, binCount: 180)
            guard !Task.isCancelled, audioAnalysisToken == token, project.id == targetProjectID else { return }

            if let layerID {
                guard activeComposition.layers.contains(where: { $0.id == layerID }) else {
                    if !hasAudioLayers {
                        waveformPeaks = []
                    }
                    return
                }
            } else {
                guard hasAudioLayers else {
                    waveformPeaks = []
                    return
                }
            }

            waveformPeaks = analysis.peaks

            let existingAssetDuration = project.assets.first(where: { $0.id == assetID })?.duration?.seconds ?? 0.0
            let needsDurationBackfill = analysis.durationSeconds > 0.05 && existingAssetDuration <= 0.05

            guard replaceAutoBeats || needsDurationBackfill else { return }

            let mutationLabel = replaceAutoBeats ? "寫入音訊節拍分析" : "更新音訊時長"
            let didChange = document.mutate(label: mutationLabel) { proj in
                guard let cIdx = Self.activeCompositionIndex(in: proj) else { return }
                if let layerID, !proj.compositions[cIdx].layers.contains(where: { $0.id == layerID }) {
                    return
                }

                if needsDurationBackfill {
                    let dur = RationalTime.fromSeconds(analysis.durationSeconds)
                    if let aIdx = proj.assets.firstIndex(where: { $0.id == assetID }) {
                        proj.assets[aIdx].duration = dur
                    }
                    if let layerID,
                       let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) {
                        let layerStart = proj.compositions[cIdx].layers[lIdx].startTime
                        let newOut = layerStart + dur
                        if newOut > proj.compositions[cIdx].layers[lIdx].inPoint {
                            proj.compositions[cIdx].layers[lIdx].outPoint = newOut
                            if newOut > proj.compositions[cIdx].duration {
                                proj.compositions[cIdx].duration = newOut
                            }
                        }
                    }
                }

                if replaceAutoBeats {
                    let layerStartTime: RationalTime
                    if let layerID,
                       let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) {
                        layerStartTime = proj.compositions[cIdx].layers[lIdx].startTime
                    } else {
                        layerStartTime = .zero
                    }

                    let keptMarkers = proj.beatMarkers.filter { marker in
                        if !marker.isAutoDetected {
                            return true
                        }
                        if let layerID {
                            if marker.sourceLayerID == layerID || marker.sourceLayerID == nil {
                                return false
                            }
                            return true
                        }
                        return false
                    }

                    let shiftedBeats = analysis.beatMarkers.map { beat in
                        BeatMarker(
                            id: beat.id,
                            time: max(.zero, beat.time + layerStartTime),
                            label: beat.label,
                            isAutoDetected: true,
                            colorHex: beat.colorHex,
                            sourceLayerID: layerID
                        )
                    }

                    proj.beatMarkers = (keptMarkers + shiftedBeats).sorted { $0.time < $1.time }
                }
            }

            if didChange {
                documentRevision &+= 1
                syncCurrentProjectInLobby()
                scheduleAutoSave()
            }
        } catch is CancellationError {
            return
        } catch AudioAnalysisError.cancelled {
            return
        } catch {
            if !Task.isCancelled && audioAnalysisToken == token {
                lastMediaImportError = "音訊波形分析失敗：\(error.localizedDescription)"
            }
        }
        #endif
    }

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
            selectedEffectID = selectedLayer?.effects.last?.id
        }
        if let kfLayerID = selectedTimelineKeyframeLayerID {
            if let layer = layers.first(where: { $0.id == kfLayerID }) {
                let validMembers = Set(timelineKeyframeClusters(for: layer).flatMap(\.members))
                selectedTimelineKeyframeMembers = selectedTimelineKeyframeMembers.intersection(validMembers)
                if selectedTimelineKeyframeMembers.isEmpty {
                    selectedTimelineKeyframeLayerID = nil
                }
            } else {
                selectedTimelineKeyframeLayerID = nil
                selectedTimelineKeyframeMembers = []
            }
        }
        syncCurrentProjectInLobby()
    }

    private func syncCurrentProjectInLobby() {
        let current = document.project
        if let idx = projects.firstIndex(where: { $0.id == current.id }) {
            projects[idx] = current
        }
    }

    static func formatTimecode(_ time: RationalTime) -> String {
        let total = max(0, time.seconds)
        let mins = Int(total) / 60
        let secs = Int(total) % 60
        let hundredths = Int((total - floor(total)) * 100.0)
        return String(format: "%02d:%02d.%02d", mins, secs, hundredths)
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 MB" }
        let mb = Double(bytes) / 1_000_000.0
        if mb < 1000.0 {
            return String(format: "%.1f MB", mb)
        }
        return String(format: "%.2f GB", mb / 1000.0)
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "MotionFXExport" : cleaned
    }

    private static func makeRIFEModelItems() -> [RIFEModelItem] {
        RIFEModelVariant.allCases.map { variant in
            let checksum = variant.expectedSHA256
            let shaShort: String
            if checksum.isPlaceholder {
                shaShort = "待簽章驗證"
            } else {
                shaShort = "\(checksum.sha256.prefix(6))…\(checksum.sha256.suffix(4))"
            }
            let desc: String
            switch variant {
            case .lite:
                desc = "經典中點補幀，其他時間點以遞迴估算。960×544 或直式，FP16。"
            case .standard:
                desc = "由 RIFE 衍生，針對相片微調。支援任意時間點，512×512，FP16。"
            case .lite425:
                desc = "Practical-RIFE 輕量版，支援任意時間點及橫直式，最高 1280×768。"
            case .v426:
                desc = "Practical-RIFE 標準版，支援任意時間點及橫直式，最高 1920×1088。"
            }
            return RIFEModelItem(
                id: variant.rawValue,
                displayName: variant.displayName,
                description: desc,
                sizeLabel: formatByteCount(variant.approximateSizeBytes),
                sha256Short: shaShort,
                isDownloaded: false,
                downloadProgress: 0.0,
                isDownloading: false
            )
        }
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

    private static func makeStarterProject() -> Project {
        let registry = EffectRegistry.shared
        let bloomFX = registry.makeDefaultInstance(effectID: "fx.deep_bloom")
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
                    value: Vec2(x: 120, y: 120),
                    interpolation: .bezier,
                    inInfluence: Vec2(x: 0.70, y: 1.0)
                ),
                Keyframe(
                    time: .fromSeconds(2.4),
                    value: Vec2(x: 100, y: 100),
                    interpolation: .bezier,
                    inInfluence: Vec2(x: 0.33, y: 1.0)
                )
            ]
        )

        let starterLayers: [Layer] = [
            Layer(
                name: "調整圖層 1",
                type: .adjustment,
                inPoint: .zero,
                outPoint: .fromSeconds(10.0),
                isMotionBlurEnabled: false,
                effects: [bloomFX, sharpenFX].compactMap { $0 },
                payload: .adjustment
            ),
            Layer(
                name: "背景色塊",
                type: .solid,
                inPoint: .zero,
                outPoint: .fromSeconds(10.0),
                isMotionBlurEnabled: true,
                transform: TransformState(scale: scaleAnim),
                frameInterpolation: FrameInterpolationConfig(
                    mode: .frameBlend,
                    sceneCutThreshold: 0.35,
                    rifeModelVariant: "auto",
                    previewEnabled: false,
                    prebakeCacheKey: nil
                ),
                payload: .solid(color: RGBA(r: 0.10, g: 0.18, b: 0.34, a: 1.0), width: 1080, height: 1920)
            )
        ]

        let comp = Composition(
            name: "主合成",
            width: 1080,
            height: 1920,
            fps: 60.0,
            duration: .fromSeconds(10.0),
            backgroundColor: RGBA(r: 0.04, g: 0.05, b: 0.07, a: 1.0),
            isMotionBlurEnabled: true,
            layers: starterLayers
        )

        return Project(
            name: "MotionFX 新專案",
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
            compositions: [comp],
            activeCompositionID: comp.id
        )
    }
}
#endif
