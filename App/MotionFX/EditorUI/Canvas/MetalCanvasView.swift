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
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(
            red: snapshot.composition.backgroundColor.r,
            green: snapshot.composition.backgroundColor.g,
            blue: snapshot.composition.backgroundColor.b,
            alpha: 1.0
        )
        view.preferredFramesPerSecond = Int(max(24, min(120, snapshot.composition.fps)))
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.delegate = context.coordinator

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
        var pendingReset: Bool = false
        var mediaDecoder: MediaDecodeActor?
        var textureGenerator: LayerTextureGenerator?
        var bakeCache: BakeCacheManager

        private var renderActor: RenderActor?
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

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            lastRenderedSnapshot = nil
        }

        func draw(in view: MTKView) {
            guard !isRenderingFrame,
                  let actor = renderActor else {
                return
            }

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

            guard let drawable = view.currentDrawable else {
                return
            }

            pendingReset = false
            let colorSpace = frameSnapshot.isExporting ? ColorSpacePreset.displayP3 : .rec709
            let boxedDrawable = SendableBox(value: drawable)
            let boxedTexture = SendableTextureBox(drawable.texture)
            let decoder = mediaDecoder
            let texGen = textureGenerator
            let cache = bakeCache

            isRenderingFrame = true
            Task { [weak self] in
                defer {
                    self?.isRenderingFrame = false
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
                    bakeCache: cache,
                    depth: 0,
                    visited: &visitedComps,
                    sourceTextures: &sourceTextures,
                    lutTextures: &lutTextures,
                    lutDomains: &lutDomains
                )

                do {
                    try await actor.render(
                        snapshot: frameSnapshot,
                        sourceTextures: sourceTextures,
                        motionVectors: nil,
                        isResetRequired: needsReset,
                        destination: boxedTexture,
                        colorSpace: colorSpace,
                        allCompositions: frameCompositions,
                        lutTextures: lutTextures,
                        lutDomains: lutDomains
                    )
                    boxedDrawable.value.present()
                    self?.lastRenderedSnapshot = frameSnapshot
                    self?.lastRenderedCompositions = frameCompositions
                    self?.lastRenderedAssetURLs = frameAssetURLs
                } catch {
                    self?.lastRenderedSnapshot = nil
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
            bakeCache: BakeCacheManager,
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
                        bakeCache: bakeCache
                    ) {
                        sourceTextures[layer.id] = videoBox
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
                    let effectiveEval = layer.isReversed
                        ? RationalTime.fromSeconds(
                            (layer.inPoint.seconds + layer.outPoint.seconds - compTime.seconds)
                                .clamped(to: layer.inPoint.seconds...max(layer.inPoint.seconds, layer.outPoint.seconds))
                        )
                        : compTime
                    let localSeconds = max(0.0, (effectiveEval - layer.startTime).seconds)
                    let stretchFactor = abs(layer.stretch) > 1e-4 ? layer.stretch : 1.0
                    let subTime = RationalTime.fromSeconds(localSeconds / abs(stretchFactor))
                    await collectResources(
                        for: subComp,
                        at: subTime,
                        allCompositions: allCompositions,
                        assetURLs: assetURLs,
                        decoder: decoder,
                        textureGenerator: textureGenerator,
                        bakeCache: bakeCache,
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

/// Metal 預覽畫布：每幀透過 MediaDecodeActor 與 LayerTextureGenerator 產生真實圖層紋理送入 RenderActor，支援雙指縮放／平移與 Before/After 分割對比。
public struct MetalCanvasView: View {
    @Bindable private var store: EditorStore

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
    @State private var activeSnapGuides: [ViewportSnapGuide] = []
    @State private var lastSnapGuideKeys: Set<ViewportSnapGuide> = []

    public init(store: EditorStore) {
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

    private var canDragSelectedLayer: Bool {
        guard let layer = store.selectedLayer else { return false }
        return !layer.isLocked && layer.type != .audio
    }

    public var body: some View {
        GeometryReader { container in
            let fitted = fittedSize(for: container.size, aspect: compositionAspect)

            ZStack {
                Color(red: 0.04, green: 0.045, blue: 0.06)

                canvasFrame(size: fitted)
                    .frame(width: fitted.width, height: fitted.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 18, x: 0, y: 8)
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .gesture(canvasZoomGesture)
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
                        Button {
                            store.isCanvasSnapEnabled.toggle()
                            if !store.isCanvasSnapEnabled {
                                activeSnapGuides = []
                                lastSnapGuideKeys = []
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: store.isCanvasSnapEnabled ? "magnet.fill" : "magnet")
                                Text("磁吸")
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(store.isCanvasSnapEnabled ? Color.cyan : Color.white.opacity(0.65))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(
                                Capsule().stroke(
                                    store.isCanvasSnapEnabled ? Color.cyan.opacity(0.6) : Color.white.opacity(0.18),
                                    lineWidth: 0.75
                                )
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                        .accessibilityLabel(store.isCanvasSnapEnabled ? "關閉畫布磁吸" : "開啟畫布磁吸")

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
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.75))
                            }
                            .padding(10)
                        }
                    }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .onChange(of: store.playheadTime) { _, newValue in
                lastSeekTime = newValue
            }
        }
    }

    @ViewBuilder
    private func canvasFrame(size: CGSize) -> some View {
        let snapshot = store.makeSnapshot(isExporting: false)
        let compositions = store.project.compositions
        let assetURLs = store.resolvedAssetURLs()

        ZStack {
            #if canImport(UIKit) && canImport(MetalKit) && canImport(Metal)
            MetalViewportRepresentable(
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

            // 可拖曳選取圖層的透明互動層（單指拖曳移動圖層位置並支援邊緣/中心吸附）
            if canDragSelectedLayer {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(layerDragGesture(size: size))
            }

            // 選取圖層真實世界空間外框與中心點
            if let layer = store.selectedLayer {
                selectedLayerOverlay(layer: layer, size: size)
            }

            // 吸附輔助參考線（四邊 + 水平/垂直中線）
            if !activeSnapGuides.isEmpty {
                snapGuidesOverlay(guides: activeSnapGuides, size: size)
            }

            // Before / After 超分分割對比滑桿疊層
            if store.upscalerConfig.splitCompareEnabled {
                splitCompareOverlay(size: size)
            }
        }
    }

    private func fallbackCompositionPreview(size: CGSize) -> some View {
        let comp = store.activeComposition
        let progress = comp.duration.seconds > 0
            ? (store.playheadTime.seconds / comp.duration.seconds).clamped(to: 0...1)
            : 0

        return ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.12, blue: 0.22),
                    Color(red: 0.04, green: 0.06, blue: 0.11),
                    Color(red: 0.11, green: 0.08, blue: 0.18)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.cyan.opacity(0.28), Color.blue.opacity(0.08), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: max(size.width, size.height) * 0.48
                    )
                )
                .frame(width: size.width * 0.9, height: size.width * 0.9)
                .offset(
                    x: CGFloat(sin(progress * .pi * 2) * Double(size.width * 0.12)),
                    y: CGFloat(cos(progress * .pi * 2) * Double(size.height * 0.08))
                )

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
                    .foregroundStyle(Color.cyan.opacity(0.95))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        let strokeColor = isDraggingLayer ? Color.cyan : Color.cyan.opacity(0.65)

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

            // 中心十字
            var cross = Path()
            cross.move(to: CGPoint(x: centerPt.x - 5, y: centerPt.y))
            cross.addLine(to: CGPoint(x: centerPt.x + 5, y: centerPt.y))
            cross.move(to: CGPoint(x: centerPt.x, y: centerPt.y - 5))
            cross.addLine(to: CGPoint(x: centerPt.x, y: centerPt.y + 5))
            context.stroke(cross, with: .color(strokeColor.opacity(0.9)), lineWidth: 1.1)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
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
                let color = isCenter ? Color.yellow : Color.cyan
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
                    ? StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    : StrokeStyle(lineWidth: 2.0)
                context.stroke(line, with: .color(color.opacity(0.95)), style: style)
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
                    let nextGuideSet = Set(snapResult.activeGuides)
                    if !nextGuideSet.isEmpty && !nextGuideSet.isSubset(of: lastSnapGuideKeys) {
                        triggerSnapHaptic()
                    }
                    lastSnapGuideKeys = nextGuideSet
                    activeSnapGuides = snapResult.activeGuides
                } else {
                    activeSnapGuides = []
                    lastSnapGuideKeys = []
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
                activeSnapGuides = []
                lastSnapGuideKeys = []
            }
    }

    private func triggerSnapHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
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
                    .background(Color.black.opacity(0.55), in: Capsule())
                Spacer()
                Text(engineLabel(for: store.upscalerConfig.engine))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.cyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.55), in: Capsule())
            }
            .padding(8)
            .allowsHitTesting(false)

            Rectangle()
                .fill(Color.white.opacity(0.92))
                .frame(width: 2, height: size.height)
                .shadow(color: .cyan.opacity(0.9), radius: 5)
                .offset(x: max(0, min(size.width - 2, splitX - 1)))
                .allowsHitTesting(false)

            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 34, height: 34)
                Circle()
                    .stroke(Color.cyan, lineWidth: 2)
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
                guard zoomScale > 1.02, !canDragSelectedLayer, !isDraggingLayer else { return }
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
