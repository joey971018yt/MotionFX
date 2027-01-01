import Foundation
import EditorCore
import CurveMath

#if canImport(SwiftUI)
import SwiftUI

#if canImport(UIKit) && canImport(MetalKit) && canImport(Metal)
import UIKit
import MetalKit
@preconcurrency import Metal

private struct MetalViewportRepresentable: UIViewRepresentable {
    let sample: CanvasSampleRequest?
    let showTransparency: Bool
    let playing: Bool
    let snapshot: CompositionSnapshot
    let allCompositions: [Composition]
    let assetURLs: [UUID: URL]
    let renderActor: RenderActor?
    let mediaDecoder: MediaDecodeActor?
    let textureGenerator: LayerTextureGenerator?
    let bakeCache: BakeCacheManager
    let isResetRequired: Bool
    let onAvailabilityChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            snapshot: snapshot,
            allCompositions: allCompositions,
            assetURLs: assetURLs,
            renderActor: renderActor,
            mediaDecoder: mediaDecoder,
            textureGenerator: textureGenerator,
            bakeCache: bakeCache,
            onAvailabilityChange: onAvailabilityChange
        )
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        let device = MTLCreateSystemDefaultDevice()
        view.device = device
        view.framebufferOnly = false
        view.colorPixelFormat = .rgba16Float
        if let surface = view.layer as? CAMetalLayer {
            surface.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            surface.wantsExtendedDynamicRangeContent = true
        }
        view.clearColor = MTLClearColor(
            red: snapshot.composition.backgroundColor.r,
            green: snapshot.composition.backgroundColor.g,
            blue: snapshot.composition.backgroundColor.b,
            alpha: 1.0
        )
        view.preferredFramesPerSecond = Int(max(24, min(120, snapshot.composition.fps)))
        view.enableSetNeedsDisplay = !playing
        view.isPaused = !playing
        view.delegate = context.coordinator
        context.coordinator.viewport = view
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.resumeViewport),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.memoryWarning),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)

        let hasActor = context.coordinator.ensureRenderActor(device: device)
        DispatchQueue.main.async {
            onAvailabilityChange(hasActor)
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        let sizeChanged =
            snapshot.composition.width != context.coordinator.snapshot.composition.width ||
            snapshot.composition.height != context.coordinator.snapshot.composition.height
        if context.coordinator.sample?.id != sample?.id {
            context.coordinator.sample = sample
            if sample != nil { context.coordinator.pendingReset = true }
        }
        if context.coordinator.checker != showTransparency {
            context.coordinator.checker = showTransparency
            context.coordinator.pendingReset = true
        }
        if context.coordinator.playing != playing {
            if !playing { Task { [mediaDecoder] in await mediaDecoder?.stopReadAhead() } }
            context.coordinator.playing = playing
            context.coordinator.pendingReset = true
        }
        context.coordinator.snapshot = snapshot
        context.coordinator.allCompositions = allCompositions
        context.coordinator.assetURLs = assetURLs
        context.coordinator.mediaDecoder = mediaDecoder
        context.coordinator.textureGenerator = textureGenerator
        context.coordinator.bakeCache = bakeCache
        if let renderActor {
            context.coordinator.setRenderActorIfNeeded(renderActor)
        }
        if isResetRequired || sizeChanged {
            context.coordinator.pendingReset = true
        }
        // A paused editor needs no display link. SwiftUI changes request one draw,
        // and the coordinator coalesces changes made during an in-flight frame.
        if uiView.isPaused != !playing {
            uiView.enableSetNeedsDisplay = !playing
            uiView.isPaused = !playing
        }
        if !playing { uiView.setNeedsDisplay() }
        uiView.clearColor = MTLClearColor(
            red: snapshot.composition.backgroundColor.r,
            green: snapshot.composition.backgroundColor.g,
            blue: snapshot.composition.backgroundColor.b,
            alpha: 1.0
        )
        uiView.preferredFramesPerSecond = Int(max(24, min(120, snapshot.composition.fps)))
    }

    private struct SendableBox<T>: @unchecked Sendable {
        let value: T
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        var snapshot: CompositionSnapshot
        var allCompositions: [Composition]
        var assetURLs: [UUID: URL]
        var sample: CanvasSampleRequest?
        var checker = false
        var pendingReset: Bool = false
        var mediaDecoder: MediaDecodeActor?
        var textureGenerator: LayerTextureGenerator?
        var bakeCache: BakeCacheManager

        private var renderActor: RenderActor?
        var playing = false
        private var isRenderingFrame: Bool = false
        private var lastRenderedSnapshot: CompositionSnapshot?
        private var lastRenderedCompositions: [Composition] = []
        private var lastRenderedAssetURLs: [UUID: URL] = [:]
        private let onAvailabilityChange: (Bool) -> Void

        init(
            snapshot: CompositionSnapshot,
            allCompositions: [Composition],
            assetURLs: [UUID: URL],
            renderActor: RenderActor?,
            mediaDecoder: MediaDecodeActor?,
            textureGenerator: LayerTextureGenerator?,
            bakeCache: BakeCacheManager,
            onAvailabilityChange: @escaping (Bool) -> Void
        ) {
            self.snapshot = snapshot
            self.allCompositions = allCompositions
            self.assetURLs = assetURLs
            self.renderActor = renderActor
            self.mediaDecoder = mediaDecoder
            self.textureGenerator = textureGenerator
            self.bakeCache = bakeCache
            self.onAvailabilityChange = onAvailabilityChange
            super.init()
        }

        func setRenderActorIfNeeded(_ actor: RenderActor) {
            if renderActor == nil {
                renderActor = actor
                DispatchQueue.main.async { [weak self] in
                    self?.onAvailabilityChange(true)
                }
            }
        }

        func ensureRenderActor(device: (any MTLDevice)?) -> Bool {
            if renderActor != nil {
                return true
            }
            guard let device, let actor = RenderActor(device: device) else {
                renderActor = nil
                return false
            }
            renderActor = actor
            if textureGenerator == nil {
                textureGenerator = LayerTextureGenerator(device: device)
            }
            #if canImport(AVFoundation) && canImport(CoreVideo)
            if mediaDecoder == nil {
                mediaDecoder = MediaDecodeActor(device: device)
            }
            #endif
            return true
        }

        @objc func memoryWarning() {
            Task { [renderActor, mediaDecoder, textureGenerator] in
                await renderActor?.purgeCaches()
                await textureGenerator?.purgeCaches()
                await mediaDecoder?.trimFrameCache()
            }
        }

        weak var viewport: MTKView?
        @objc func resumeViewport() {
            surfaceRevision &+= 1
            pendingReset = true
            pausedRetries = 0
            viewport?.setNeedsDisplay()
        }

        private var surfaceRevision = 0
        private var pausedRetries = 0
        private var redrawPending = false
        private var retryAfter: TimeInterval = 0
        private var retryScheduled = false

        private func retryPausedDraw(_ view: MTKView) {
            guard view.isPaused, !retryScheduled, view.window != nil, pausedRetries < 2 else { return }
            pausedRetries += 1
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self, weak view] in
                self?.retryScheduled = false
                if let view, view.isPaused, view.window != nil { view.setNeedsDisplay() }
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            surfaceRevision &+= 1
            lastRenderedSnapshot = nil
            pendingReset = true
            if view.isPaused { view.setNeedsDisplay() }
        }

        func draw(in view: MTKView) {
            guard let actor = renderActor else { return }
            guard !isRenderingFrame else {
                if view.isPaused { redrawPending = true }
                return
            }
            guard CACurrentMediaTime() >= retryAfter else {
                retryPausedDraw(view)
                return
            }

            let sampleRequest = sample
            let showChecker = checker
            let frameSnapshot = snapshot
            let frameCompositions = allCompositions
            let frameAssetURLs = assetURLs
            let needsReset = pendingReset

            if !needsReset,
               lastRenderedSnapshot == frameSnapshot,
               lastRenderedCompositions == frameCompositions,
               lastRenderedAssetURLs == frameAssetURLs {
                return
            }

            guard view.window?.windowScene?.activationState == .foregroundActive,
                  let layer = view.layer as? CAMetalLayer else { return }
            let revision = surfaceRevision
            let surface = SendableBox(value: layer)
            pendingReset = false
            let colorSpace = frameSnapshot.isExporting ? ColorSpacePreset.displayP3 : .rec709
            let decoder = mediaDecoder
            let texGen = textureGenerator
            let cache = bakeCache
            let playing = self.playing

            isRenderingFrame = true
            Task { [weak self, weak view] in
                defer {
                    self?.isRenderingFrame = false
                    if let self, let view, self.redrawPending {
                        self.redrawPending = false
                        if view.isPaused { view.setNeedsDisplay() }
                    }
                }

                var sourceTextures: [UUID: SendableTextureBox] = [:]
                var lutTextures: [String: SendableTextureBox] = [:]
                var lutDomains: [String: LUTDomain] = [:]
                var visitedComps: Set<UUID> = []

                await Self.collectResources(
                    for: frameSnapshot.composition,
                    at: frameSnapshot.evaluationTime,
                    allCompositions: frameCompositions,
                    assetURLs: frameAssetURLs,
                    decoder: decoder,
                    textureGenerator: texGen,
                    bakeCache: cache, playing: playing,
                    depth: 0,
                    visited: &visitedComps,
                    sourceTextures: &sourceTextures,
                    lutTextures: &lutTextures,
                    lutDomains: &lutDomains
                )

                // Don't hold a display surface while AVFoundation decodes. A drawable
                // wait must never block UIKit, including during lock/unlock and resize.
                guard self?.surfaceRevision == revision,
                      view?.window?.windowScene?.activationState == .foregroundActive else { return }
                let target = await Task.detached(priority: .userInitiated) { () -> SendableTextureBox? in
                    guard let drawable = surface.value.nextDrawable() else { return nil }
                    return SendableTextureBox(drawable.texture, presenting: drawable)
                }.value
                guard self?.surfaceRevision == revision,
                      view?.window?.windowScene?.activationState == .foregroundActive else { return }
                guard let target else {
                    self?.pendingReset = true
                    if let view { self?.retryPausedDraw(view) }
                    return
                }
                do {
                    let monitor = UserDefaults.standard.bool(forKey: VideoAcceleration.monitorKey)
                    if monitor, let drawable = target.presentationDrawable {
                        drawable.addPresentedHandler { MediaMetrics.shared.presented($0.presentedTime) }
                    }
                    try await actor.render(
                        snapshot: frameSnapshot,
                        sourceTextures: sourceTextures,
                        motionVectors: nil,
                        isResetRequired: needsReset,
                        destination: target,
                        colorSpace: colorSpace,
                        allCompositions: frameCompositions,
                        lutTextures: lutTextures,
                        lutDomains: lutDomains, showTransparency: showChecker, playing: playing, sample: sampleRequest
                    )
                    if monitor {
                        let gpu = await actor.previewGPUSeconds
                        let cached = await decoder?.currentCachedByteSize ?? 0
                        MediaMetrics.shared.rendered(gpu, sources: sourceTextures, cached: cached)
                    }
                    guard self?.surfaceRevision == revision else { return }
                    self?.pausedRetries = 0
                    self?.lastRenderedSnapshot = frameSnapshot
                    self?.lastRenderedCompositions = frameCompositions
                    self?.lastRenderedAssetURLs = frameAssetURLs
                } catch {
                    self?.lastRenderedSnapshot = nil
                    self?.retryAfter = CACurrentMediaTime() + 0.5
                    self?.memoryWarning()
                    if let view { self?.retryPausedDraw(view) }
                }
            }
        }

        nonisolated private static func collectResources(
            for composition: Composition,
            at compTime: RationalTime,
            allCompositions: [Composition],
            assetURLs: [UUID: URL],
            decoder: MediaDecodeActor?,
            textureGenerator: LayerTextureGenerator?,
            bakeCache: BakeCacheManager, playing: Bool,
            depth: Int,
            visited: inout Set<UUID>,
            sourceTextures: inout [UUID: SendableTextureBox],
            lutTextures: inout [String: SendableTextureBox],
            lutDomains: inout [String: LUTDomain]
        ) async {
            guard depth <= 4, !visited.contains(composition.id) else { return }
            visited.insert(composition.id)
            defer { visited.remove(composition.id) }

            let hasSolo = composition.layers.contains { $0.isSolo && $0.isEnabled }

            for layer in composition.layers {
                guard layer.isActive(at: compTime) else { continue }
                if hasSolo && !layer.isSolo { continue }

                // 收集啟用中的 .cube LUT 特效紋理與 DOMAIN_MIN/DOMAIN_MAX
                if let textureGenerator {
                    for fx in layer.effects where fx.isEnabled && fx.effectID == "color.lut" {
                        if case let .resourceRef(rawID) = fx.parameters["lutAssetID"]?.staticValue,
                           !rawID.isEmpty,
                           lutTextures[rawID] == nil,
                           let lutUUID = UUID(uuidString: rawID),
                           let lutURL = assetURLs[lutUUID],
                           FileManager.default.fileExists(atPath: lutURL.path) {
                            if let entry = try? await textureGenerator.lut3DEntry(assetID: lutUUID, url: lutURL) {
                                lutTextures[rawID] = entry.texture
                                lutDomains[rawID] = entry.domain
                            }
                        }
                    }
                }

                switch layer.payload {
                case let .video(assetID, sourceDuration):
                    guard let decoder,
                          let url = assetURLs[assetID],
                          FileManager.default.fileExists(atPath: url.path) else {
                        continue
                    }
                    if let videoBox = try? await decoder.decodeTexture(
                        for: layer,
                        assetID: assetID,
                        url: url,
                        at: compTime,
                        sourceDuration: sourceDuration,
                        bakeCache: bakeCache,
                        playbackFPS: playing ? composition.fps : nil
                    ) {
                        var source = videoBox
                        for (id, earlier) in LayerTextureGenerator.echoTimes(layer, at: compTime, fps: composition.fps) {
                            guard !Task.isCancelled, let frame = try? await decoder.decodeTexture(
                                for: layer, assetID: assetID, url: url, at: earlier, sourceDuration: sourceDuration,
                                bakeCache: bakeCache, playbackFPS: playing ? composition.fps : nil
                            ) else { break }
                            source.auxiliary[id, default: []].append(frame)
                        }
                        sourceTextures[layer.id] = source
                    }

                case .solid, .shape, .text, .image:
                    guard let textureGenerator else { continue }
                    if let generated = try? await textureGenerator.texture(
                        for: layer,
                        compositionWidth: composition.width,
                        compositionHeight: composition.height,
                        assetURLs: assetURLs,
                        at: compTime
                    ) {
                        sourceTextures[layer.id] = generated
                    }

                case let .precomp(compositionID):
                    guard let subComp = allCompositions.first(where: { $0.id == compositionID }) else {
                        continue
                    }
                    let subTime = ClipTimeMap(layer, duration: subComp.duration.seconds).childTime(at: compTime)
                    await collectResources(
                        for: subComp,
                        at: subTime,
                        allCompositions: allCompositions,
                        assetURLs: assetURLs,
                        decoder: decoder,
                        textureGenerator: textureGenerator,
                        bakeCache: bakeCache, playing: playing,
                        depth: depth + 1,
                        visited: &visited,
                        sourceTextures: &sourceTextures,
                        lutTextures: &lutTextures,
                        lutDomains: &lutDomains
                    )

                case .audio, .null, .adjustment:
                    continue
                }
            }
        }
    }
}
#endif

private struct PreviewPerformanceHUD: View {
    let playing: Bool
    @State private var report = ""
    var body: some View {
        Text(report).font(.caption2.monospacedDigit()).foregroundStyle(.white)
            .padding(8).background(.black.opacity(0.76),in: RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
            .task(id: playing) {
                while !Task.isCancelled {
                    report = MediaMetrics.shared.report(now: CACurrentMediaTime(), playing: playing)
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
    }
}

/// Metal 預覽畫布：每幀透過 MediaDecodeActor 與 LayerTextureGenerator 產生真實圖層紋理送入 RenderActor，支援雙指縮放／平移與 Before/After 分割對比。
public struct MetalCanvasView: View {
    @Bindable private var store: EditorStore

    @AppStorage(VideoAcceleration.monitorKey) private var monitor = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var isMetalPipelineActive: Bool = false
    @State private var lastSeekTime: RationalTime = .zero
    @State private var isDraggingLayer: Bool = false
    @State private var dragLayerID: UUID?
    @State private var dragStartLocalPos: Vec2 = .zero
    @State private var dragStartBounds: LayerBounds?
    @State private var isDraggingAnchor: Bool = false
    @State private var anchorDragLayerID: UUID?
    @State private var anchorDragStartCanvas: Vec2 = .zero

    private let previewOnly: Bool

    public init(store: EditorStore, previewOnly: Bool = false) {
        self.previewOnly = previewOnly
        self.store = store
    }

    private var compositionAspect: CGFloat {
        let w = CGFloat(max(store.activeComposition.width, 1))
        let h = CGFloat(max(store.activeComposition.height, 1))
        return w / h
    }

    private var isSeekResetNeeded: Bool {
        abs(store.playheadTime.seconds - lastSeekTime.seconds) > 0.25
    }

    private var editingMask: Bool {
        guard let layer = store.selectedLayer, !layer.isLocked else { return false }
        return store.editingMask?.mask(in: layer)?.geometry != nil
    }

    private var canDragSelectedLayer: Bool {
        guard let layer = store.selectedLayer else { return false }
        return !layer.isLocked && layer.type != .audio
    }

    public var body: some View {
        GeometryReader { container in
            let fitted = fittedSize(for: container.size, aspect: compositionAspect)

            ZStack {
                Studio.canvas

                canvasFrame(size: fitted)
                    .frame(width: fitted.width, height: fitted.height)
                    .clipShape(RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Studio.radiusControl, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 1)
                    )
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .allowsHitTesting(!previewOnly)
                    .gesture(canvasZoomGesture, isEnabled: !editingMask)
                    .simultaneousGesture(canvasPanGesture)
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            zoomScale = 1.0
                            lastZoomScale = 1.0
                            panOffset = .zero
                            lastPanOffset = .zero
                        }
                    }

                // 頂部左側磁吸開關 / 右側縮放比例膠囊
                VStack {
                    HStack {
                        StudioToolButton(title: "透明棋盤格", icon: "checkerboard.rectangle",
                                         active: store.showsTransparency) { store.showsTransparency.toggle() }
                        Button {
                            store.isCanvasSnapEnabled.toggle()
                            if !store.isCanvasSnapEnabled {
                                store.clearActiveSnapGuides()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "scope")
                                Text("磁吸")
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(store.isCanvasSnapEnabled ? Studio.accent : Color.white.opacity(0.65))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                            .overlay(
                                RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(
                                    store.isCanvasSnapEnabled ? Studio.accent.opacity(0.6) : Color.white.opacity(0.18),
                                    lineWidth: 0.75
                                )
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                        .accessibilityLabel(store.isCanvasSnapEnabled ? "關閉畫布磁吸" : "開啟畫布磁吸")

                        if store.isAnchorPointUnlocked {
                            Button {
                                store.isAnchorPointUnlocked = false
                            } label: {
                                Label("錨點已解鎖", systemImage: "lock.open.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Studio.keyframe)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(Studio.keyframe.opacity(0.65), lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 10)
                            .accessibilityLabel("鎖定旋轉錨點")
                        }

                        Spacer()

                        if abs(zoomScale - 1.0) > 0.02 {
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    zoomScale = 1.0
                                    lastZoomScale = 1.0
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                }
                            } label: {
                                Text("\(Int((zoomScale * 100).rounded()))% · 重設")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                                    .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(Color.white.opacity(0.18), lineWidth: 0.75))
                            }
                            .padding(10)
                        }
                    }
                    Spacer()
                }
                .opacity(previewOnly ? 0 : 1)
                .allowsHitTesting(!previewOnly)
                .accessibilityHidden(previewOnly)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if monitor { PreviewPerformanceHUD(playing: store.isPlaying).padding(10) }
            }
            .onChange(of: store.playheadTime) { _, newValue in
                lastSeekTime = newValue
            }
        }
    }

    @ViewBuilder
    private func canvasFrame(size: CGSize) -> some View {
        let snapshot = store.makeSnapshot(isExporting: false)
        let compositions = store.canvasCompositions
        let assetURLs = store.resolvedAssetURLs()

        ZStack {
            #if canImport(UIKit) && canImport(MetalKit) && canImport(Metal)
            MetalViewportRepresentable(
                sample: previewOnly ? nil : store.sampleRequest,
                showTransparency: store.showsTransparency,
                playing: store.isPlaying,
                snapshot: snapshot,
                allCompositions: compositions,
                assetURLs: assetURLs,
                renderActor: store.renderActor,
                mediaDecoder: store.mediaDecoder,
                textureGenerator: store.layerTextureGenerator,
                bakeCache: store.bakeCacheManager,
                isResetRequired: isSeekResetNeeded,
                onAvailabilityChange: { available in
                    isMetalPipelineActive = available
                }
            )
            #endif

            if !isMetalPipelineActive {
                fallbackCompositionPreview(size: size)
            }

            // 可拖曳選取圖層或旋轉錨點的透明互動層（解鎖錨點時優先拖曳旋轉錨點並啟用九點磁吸）
            if !previewOnly, let target = store.pickerTarget, let layer = store.selectedLayer {
                CanvasEyedropper(store: store, target: target, layer: layer,
                                 mapping: CanvasMapping(store: store, layer: layer, size: size))
            } else if !previewOnly, editingMask, let selection = store.editingMask,
               let layer = store.selectedLayer, let mask = selection.mask(in: layer), let g = mask.geometry {
                CanvasMaskEditorOverlay(store: store, layer: layer, selection: selection, mask: mask,
                                        geometry: g, mapping: CanvasMapping(store: store, layer: layer, size: size))
                    .id(selection.id)
            } else if !previewOnly && canDragSelectedLayer {
                if store.isAnchorPointUnlocked {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(anchorDragGesture(size: size))
                } else {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(layerDragGesture(size: size))
                }
            }

            // 選取圖層真實世界空間外框與中心點
            if !previewOnly, !editingMask, store.pickerTarget == nil, let layer = store.selectedLayer {
                selectedLayerOverlay(layer: layer, size: size)
            }

            // 吸附輔助參考線（四邊 + 水平/垂直中線）
            if !previewOnly && !store.activeSnapGuides.isEmpty {
                snapGuidesOverlay(guides: store.activeSnapGuides, size: size)
            }

            // 旋轉錨點疊層：僅於「解除錨點鎖定」或「正在旋轉」時顯示，且不隨畫面旋轉
            if !previewOnly, !editingMask, store.pickerTarget == nil, let layer = store.selectedLayer,
               layer.type != .audio,
               (store.isAnchorPointUnlocked || store.isActivelyRotating) {
                rotationAnchorOverlay(layer: layer, size: size)
            }

            // Before / After 超分分割對比滑桿疊層
            if store.upscalerConfig.splitCompareEnabled {
                splitCompareOverlay(size: size)
            }
        }
    }

    private func fallbackCompositionPreview(size: CGSize) -> some View {
        let comp = store.activeComposition
        return ZStack {
            Studio.canvas
            Rectangle()
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                .foregroundStyle(Color.white.opacity(0.14))
                .padding(min(size.width, size.height) * 0.08)

            VStack(spacing: 6) {
                Image(systemName: "sparkles.tv")
                    .font(.system(size: min(32, max(18, size.width * 0.12))))
                    .foregroundStyle(Color.white.opacity(0.75))
                Text(comp.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                Text("\(comp.width)×\(comp.height) · \(Int(comp.fps))fps · \(Int(store.previewScale * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.55))
                Text(store.currentTimecodeFormatted)
                    .font(.footnote.monospacedDigit().weight(.medium))
                    .foregroundStyle(Studio.accent.opacity(0.95))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous))
        }
    }

    private func selectedLayerOverlay(layer: Layer, size: CGSize) -> some View {
        let comp = store.activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let scaleX = Double(size.width) / compW
        let scaleY = Double(size.height) / compH
        let assetsByID = Dictionary(uniqueKeysWithValues: store.project.assets.map { ($0.id, $0) })

        let bounds = LayerTransformResolver.worldBounds(
            for: layer,
            in: comp,
            assetsByID: assetsByID,
            allCompositions: store.project.compositions,
            at: store.playheadTime
        )
        let viewCorners = bounds.corners.map { CGPoint(x: $0.x * scaleX, y: $0.y * scaleY) }
        let centerPt = CGPoint(x: bounds.centerX * scaleX, y: bounds.centerY * scaleY)
        let strokeColor = isDraggingLayer ? Studio.accent : Studio.accent.opacity(0.65)

        return Canvas { context, _ in
            guard viewCorners.count == 4 else { return }
            var poly = Path()
            poly.move(to: viewCorners[0])
            poly.addLine(to: viewCorners[1])
            poly.addLine(to: viewCorners[2])
            poly.addLine(to: viewCorners[3])
            poly.closeSubpath()
            context.stroke(poly, with: .color(strokeColor), lineWidth: isDraggingLayer ? 1.8 : 1.2)

            // 四角控制點
            for corner in viewCorners {
                let handleRect = CGRect(x: corner.x - 3.5, y: corner.y - 3.5, width: 7, height: 7)
                context.fill(Path(ellipseIn: handleRect), with: .color(Color.white))
                context.stroke(Path(ellipseIn: handleRect), with: .color(strokeColor), lineWidth: 1.2)
            }

            // 中心十字（旋轉錨點圖示顯示時隱藏以避免視覺重疊）
            if !(store.isAnchorPointUnlocked || store.isActivelyRotating) {
                var cross = Path()
                cross.move(to: CGPoint(x: centerPt.x - 5, y: centerPt.y))
                cross.addLine(to: CGPoint(x: centerPt.x + 5, y: centerPt.y))
                cross.move(to: CGPoint(x: centerPt.x, y: centerPt.y - 5))
                cross.addLine(to: CGPoint(x: centerPt.x, y: centerPt.y + 5))
                context.stroke(cross, with: .color(strokeColor.opacity(0.9)), lineWidth: 1.1)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// 旋轉錨點圖示：實心圓點＋外圍空心小圓＋上下左右互相垂直延伸超出預覽窗的虛線（不隨圖層旋轉）。
    private func rotationAnchorOverlay(layer: Layer, size: CGSize) -> some View {
        let comp = store.activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let scaleX = Double(size.width) / compW
        let scaleY = Double(size.height) / compH
        let anchorCanvas = store.rotationAnchorInCanvas(for: layer)
        let anchorPt = CGPoint(x: anchorCanvas.x * scaleX, y: anchorCanvas.y * scaleY)
        let snapPoints = store.isAnchorPointUnlocked ? store.mediaAnchorSnapPoints(for: layer) : []
        let activeSnapKind = store.activeAnchorSnapPoint?.kind

        return ZStack(alignment: .bottom) {
            Canvas { context, canvasSize in
                // 1. 解鎖錨點時繪製九點磁吸提示點（僅顯示落於預覽視窗範圍內的基準點）
                if store.isAnchorPointUnlocked {
                    let eps = 0.5
                    for target in snapPoints {
                        guard target.position.x >= -eps,
                              target.position.x <= compW + eps,
                              target.position.y >= -eps,
                              target.position.y <= compH + eps else {
                            continue
                        }
                        let pt = CGPoint(x: target.position.x * scaleX, y: target.position.y * scaleY)
                        let isMatched = (target.kind == activeSnapKind)
                        let dotRadius: CGFloat = isMatched ? 4.0 : 3.0
                        let dotRect = CGRect(
                            x: pt.x - dotRadius,
                            y: pt.y - dotRadius,
                            width: dotRadius * 2.0,
                            height: dotRadius * 2.0
                        )
                        context.fill(
                            Path(ellipseIn: dotRect),
                            with: .color(isMatched ? Studio.accent : Color.white.opacity(0.68))
                        )
                        context.stroke(
                            Path(ellipseIn: dotRect),
                            with: .color(Color.black.opacity(0.55)),
                            lineWidth: 1.0
                        )
                        if isMatched {
                            let haloRadius: CGFloat = 7.5
                            let haloRect = CGRect(
                                x: pt.x - haloRadius,
                                y: pt.y - haloRadius,
                                width: haloRadius * 2.0,
                                height: haloRadius * 2.0
                            )
                            context.stroke(
                                Path(ellipseIn: haloRect),
                                with: .color(Studio.accent.opacity(0.95)),
                                lineWidth: 1.8
                            )
                        }
                    }
                }

                // 2. 四條互相垂直的虛線，自空心小圓外圍上下左右延伸至超出預覽視窗最大長寬（裁切後無端點穿幫）
                let rRing: CGFloat = 9.0
                let rDot: CGFloat = 2.75
                let rayLength = Swift.max(canvasSize.width, canvasSize.height) * 2.0 + 200.0

                var crossRays = Path()
                crossRays.move(to: CGPoint(x: anchorPt.x, y: anchorPt.y - rRing))
                crossRays.addLine(to: CGPoint(x: anchorPt.x, y: anchorPt.y - rRing - rayLength))
                crossRays.move(to: CGPoint(x: anchorPt.x, y: anchorPt.y + rRing))
                crossRays.addLine(to: CGPoint(x: anchorPt.x, y: anchorPt.y + rRing + rayLength))
                crossRays.move(to: CGPoint(x: anchorPt.x - rRing, y: anchorPt.y))
                crossRays.addLine(to: CGPoint(x: anchorPt.x - rRing - rayLength, y: anchorPt.y))
                crossRays.move(to: CGPoint(x: anchorPt.x + rRing, y: anchorPt.y))
                crossRays.addLine(to: CGPoint(x: anchorPt.x + rRing + rayLength, y: anchorPt.y))

                let dashBgStyle = StrokeStyle(lineWidth: 2.2, dash: [6, 4])
                let dashFgStyle = StrokeStyle(lineWidth: 1.2, dash: [6, 4])
                context.stroke(crossRays, with: .color(Color.black.opacity(0.45)), style: dashBgStyle)
                context.stroke(crossRays, with: .color(Studio.keyframe.opacity(0.95)), style: dashFgStyle)

                // 3. 外圍小空心圓
                let ringRect = CGRect(
                    x: anchorPt.x - rRing,
                    y: anchorPt.y - rRing,
                    width: rRing * 2.0,
                    height: rRing * 2.0
                )
                context.stroke(Path(ellipseIn: ringRect), with: .color(Color.black.opacity(0.55)), lineWidth: 3.0)
                context.stroke(Path(ellipseIn: ringRect), with: .color(Studio.keyframe), lineWidth: 1.6)

                // 4. 中央實心圓點
                let centerDotRect = CGRect(
                    x: anchorPt.x - rDot,
                    y: anchorPt.y - rDot,
                    width: rDot * 2.0,
                    height: rDot * 2.0
                )
                context.stroke(Path(ellipseIn: centerDotRect), with: .color(Color.black.opacity(0.65)), lineWidth: 1.2)
                context.fill(Path(ellipseIn: centerDotRect), with: .color(Studio.keyframe))
            }

            if isDraggingAnchor {
                HStack(spacing: 4) {
                    Text(String(format: "錨點 X: %.0f  Y: %.0f", anchorCanvas.x, anchorCanvas.y))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.white)
                    if let snapped = store.activeAnchorSnapPoint {
                        Text("· \(snapped.kind.displayName)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Studio.keyframe)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl).stroke(Studio.keyframe.opacity(0.45), lineWidth: 0.75))
                .padding(.bottom, 10)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private func anchorDragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard let layer = store.selectedLayer,
                      !layer.isLocked,
                      layer.type != .audio,
                      store.isAnchorPointUnlocked else {
                    return
                }
                let comp = store.activeComposition
                let compW = max(1.0, Double(comp.width))
                let compH = max(1.0, Double(comp.height))

                if !isDraggingAnchor || anchorDragLayerID != layer.id {
                    anchorDragLayerID = layer.id
                    anchorDragStartCanvas = store.rotationAnchorInCanvas(for: layer)
                    isDraggingAnchor = true
                    store.beginAnchorPointDrag(layerID: layer.id)
                }

                let deltaComp = Vec2(
                    x: Double(value.translation.width) * (compW / max(Double(size.width), 1.0)),
                    y: Double(value.translation.height) * (compH / max(Double(size.height), 1.0))
                )
                let rawCanvasPoint = Vec2(
                    x: anchorDragStartCanvas.x + deltaComp.x,
                    y: anchorDragStartCanvas.y + deltaComp.y
                )
                let snapThresholdCompPx = max(
                    8.0,
                    (store.canvasSnapThresholdPx * 1.15) * (compW / max(Double(size.width) * Double(zoomScale), 1.0))
                )
                store.updateAnchorPointDuringDrag(
                    layerID: layer.id,
                    rawCanvasPoint: rawCanvasPoint,
                    snapThresholdCompPx: snapThresholdCompPx
                )
            }
            .onEnded { _ in
                if isDraggingAnchor {
                    store.endAnchorPointDrag()
                }
                isDraggingAnchor = false
                anchorDragLayerID = nil
            }
    }

    private func snapGuidesOverlay(guides: [ViewportSnapGuide], size: CGSize) -> some View {
        let comp = store.activeComposition
        let compW = max(1.0, Double(comp.width))
        let compH = max(1.0, Double(comp.height))
        let scaleX = Double(size.width) / compW
        let scaleY = Double(size.height) / compH

        return Canvas { context, canvasSize in
            for guide in guides {
                let isCenter = (guide.kind == .centerX || guide.kind == .centerY)
                let color = Studio.accent
                var line = Path()
                switch guide.axis {
                case .vertical:
                    let x = min(max(0, CGFloat(guide.position * scaleX)), canvasSize.width)
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: canvasSize.height))
                case .horizontal:
                    let y = min(max(0, CGFloat(guide.position * scaleY)), canvasSize.height)
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: canvasSize.width, y: y))
                }
                let style = isCenter
                    ? StrokeStyle(lineWidth: 0.75, dash: [6, 4])
                    : StrokeStyle(lineWidth: 0.75)
                context.stroke(line, with: .color(color.opacity(0.76)), style: style)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private func layerDragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard let layer = store.selectedLayer, !layer.isLocked, layer.type != .audio else { return }
                let comp = store.activeComposition
                let compW = max(1.0, Double(comp.width))
                let compH = max(1.0, Double(comp.height))
                let assetsByID = Dictionary(uniqueKeysWithValues: store.project.assets.map { ($0.id, $0) })

                if !isDraggingLayer || dragLayerID != layer.id || dragStartBounds == nil {
                    let localTime = store.playheadTime - layer.startTime
                    dragLayerID = layer.id
                    dragStartLocalPos = layer.transform.evaluatedPosition(at: localTime)
                    dragStartBounds = LayerTransformResolver.worldBounds(
                        for: layer,
                        in: comp,
                        assetsByID: assetsByID,
                        allCompositions: store.project.compositions,
                        at: store.playheadTime
                    )
                    isDraggingLayer = true
                    store.beginLayerPositionDrag(layerID: layer.id)
                }

                guard let baseBounds = dragStartBounds else { return }
                let rawWorldDelta = Vec2(
                    x: Double(value.translation.width) * (compW / max(Double(size.width), 1.0)),
                    y: Double(value.translation.height) * (compH / max(Double(size.height), 1.0))
                )

                var totalWorldDelta = rawWorldDelta
                if store.isCanvasSnapEnabled {
                    let candidateCorners = baseBounds.corners.map {
                        Vec2(x: $0.x + rawWorldDelta.x, y: $0.y + rawWorldDelta.y)
                    }
                    let candidateBounds = LayerBounds(
                        minX: baseBounds.minX + rawWorldDelta.x,
                        maxX: baseBounds.maxX + rawWorldDelta.x,
                        minY: baseBounds.minY + rawWorldDelta.y,
                        maxY: baseBounds.maxY + rawWorldDelta.y,
                        corners: candidateCorners
                    )
                    let snapThresholdCompPx = max(
                        4.0,
                        (store.canvasSnapThresholdPx * 0.65) * (compW / max(Double(size.width) * Double(zoomScale), 1.0))
                    )
                    let snapResult = ViewportSnapEngine.snap(
                        bounds: candidateBounds,
                        compositionWidth: compW,
                        compositionHeight: compH,
                        threshold: snapThresholdCompPx
                    )
                    totalWorldDelta = Vec2(
                        x: rawWorldDelta.x + snapResult.deltaX,
                        y: rawWorldDelta.y + snapResult.deltaY
                    )
                    store.setActiveSnapGuides(snapResult.activeGuides)
                } else {
                    store.clearActiveSnapGuides()
                }

                let localDelta = LayerTransformResolver.worldDeltaToLocalDelta(
                    totalWorldDelta,
                    for: layer,
                    in: comp.layers,
                    at: store.playheadTime
                )
                let newPos = Vec2(
                    x: dragStartLocalPos.x + localDelta.x,
                    y: dragStartLocalPos.y + localDelta.y
                )
                store.updateLayerPositionDuringDrag(layerID: layer.id, newPosition: newPos)
            }
            .onEnded { _ in
                if isDraggingLayer {
                    store.endLayerPositionDrag()
                }
                isDraggingLayer = false
                dragLayerID = nil
                dragStartBounds = nil
                store.clearActiveSnapGuides()
            }
    }

    private func splitCompareOverlay(size: CGSize) -> some View {
        let pos = CGFloat(store.upscalerConfig.splitComparePosition.clamped(to: 0.0...1.0))
        let splitX = size.width * pos

        return ZStack(alignment: .topLeading) {
            if !isMetalPipelineActive {
                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(width: max(0, size.width - splitX), height: size.height)
                    .offset(x: splitX)
                    .allowsHitTesting(false)
            }

            HStack {
                Text("原片 Bilinear")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                Spacer()
                Text(engineLabel(for: store.upscalerConfig.engine))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Studio.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            }
            .padding(8)
            .allowsHitTesting(false)

            Rectangle()
                .fill(Color.white.opacity(0.92))
                .frame(width: 2, height: size.height)
                .offset(x: max(0, min(size.width - 2, splitX - 1)))
                .allowsHitTesting(false)

            ZStack {
                Circle()
                    .fill(Studio.panel)
                    .frame(width: 34, height: 34)
                Circle()
                    .stroke(Studio.accent, lineWidth: 2)
                    .frame(width: 34, height: 34)
                Image(systemName: "arrow.left.and.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.white)
            }
            .position(x: splitX, y: size.height * 0.5)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let clamped = Double(value.location.x / max(size.width, 1)).clamped(to: 0.0...1.0)
                        store.upscalerConfig.splitComparePosition = clamped
                    }
            )
            .accessibilityLabel("超分前後分割對比滑桿")
            .accessibilityValue("\(Int((pos * 100).rounded()))%")
        }
        .frame(width: size.width, height: size.height)
    }

    private var canvasZoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let next = (lastZoomScale * value).clamped(to: 0.25...4.0)
                zoomScale = next
            }
            .onEnded { _ in
                lastZoomScale = zoomScale
            }
    }

    private var canvasPanGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard zoomScale > 1.02, !canDragSelectedLayer, !isDraggingLayer, !isDraggingAnchor else { return }
                panOffset = CGSize(
                    width: lastPanOffset.width + value.translation.width,
                    height: lastPanOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastPanOffset = panOffset
            }
    }

    private func fittedSize(for container: CGSize, aspect: CGFloat) -> CGSize {
        let pad: CGFloat = 16
        let availW = Swift.max(120, container.width - pad * 2)
        let availH = Swift.max(120, container.height - pad * 2)
        let safeAspect = Swift.max(aspect, 0.05)
        let containerAspect = availW / availH
        if containerAspect > safeAspect {
            return CGSize(width: Swift.max(24, availH * safeAspect), height: availH)
        } else {
            return CGSize(width: availW, height: Swift.max(24, availW / safeAspect))
        }
    }

    private func engineLabel(for engine: UpscalerEngineType) -> String {
        switch engine {
        case .none: return "未啟用超分"
        case .amdFSR1: return "AMD FSR 1.0"
        case .metalFXSpatial: return "MetalFX Spatial"
        case .metalFXTemporal: return "MetalFX Temporal"
        }
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
#endif
