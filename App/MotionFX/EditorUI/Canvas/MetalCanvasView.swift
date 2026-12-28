import Foundation
import EditorCore
import CurveMath

#if canImport(SwiftUI)
import SwiftUI

#if canImport(UIKit) && canImport(MetalKit) && canImport(Metal)
import UIKit
import MetalKit
import Metal

private struct MetalViewportRepresentable: UIViewRepresentable {
    let snapshot: CompositionSnapshot
    let isResetRequired: Bool
    let onAvailabilityChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(snapshot: snapshot, onAvailabilityChange: onAvailabilityChange)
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

        let hasActor = context.coordinator.setupRenderActor(device: device)
        DispatchQueue.main.async {
            onAvailabilityChange(hasActor)
        }
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.snapshot = snapshot
        if isResetRequired {
            context.coordinator.pendingReset = true
        }
        uiView.preferredFramesPerSecond = Int(max(24, min(120, snapshot.composition.fps)))
    }

    private struct SendableBox<T>: @unchecked Sendable {
        let value: T
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        var snapshot: CompositionSnapshot
        var pendingReset: Bool = false
        private var renderActor: RenderActor?
        private var isRenderingFrame: Bool = false
        private let onAvailabilityChange: (Bool) -> Void

        init(snapshot: CompositionSnapshot, onAvailabilityChange: @escaping (Bool) -> Void) {
            self.snapshot = snapshot
            self.onAvailabilityChange = onAvailabilityChange
            super.init()
        }

        func setupRenderActor(device: (any MTLDevice)?) -> Bool {
            guard let device, let actor = RenderActor(device: device) else {
                renderActor = nil
                return false
            }
            renderActor = actor
            return true
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard !isRenderingFrame,
                  let actor = renderActor,
                  let drawable = view.currentDrawable else {
                return
            }

            let frameSnapshot = snapshot
            let needsReset = pendingReset
            pendingReset = false
            let colorSpace = frameSnapshot.isExporting ? ColorSpacePreset.displayP3 : .rec709
            let boxedDrawable = SendableBox(value: drawable)
            let boxedTexture = SendableBox(value: drawable.texture)

            isRenderingFrame = true
            Task { [weak self] in
                defer {
                    Task { @MainActor [weak self] in
                        self?.isRenderingFrame = false
                    }
                }
                do {
                    try await actor.render(
                        snapshot: frameSnapshot,
                        sourceTextures: [:],
                        motionVectors: nil,
                        isResetRequired: needsReset,
                        destination: boxedTexture.value,
                        colorSpace: colorSpace
                    )
                    boxedDrawable.value.present()
                } catch {
                    // 模擬器或缺少著色器函式庫時靜默略過單幀錯誤
                }
            }
        }
    }
}
#endif

/// Metal 預覽畫布：支援 MTKView（觸發 RenderActor 繪製）、雙指縮放／平移手勢與即時 Before/After 超分分割對比。
public struct MetalCanvasView: View {
    @Bindable private var store: EditorStore

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var isMetalPipelineActive: Bool = false
    @State private var lastSeekTime: RationalTime = .zero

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

                // 縮放比例指示膠囊
                if abs(zoomScale - 1.0) > 0.02 {
                    VStack {
                        HStack {
                            Spacer()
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
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.75))
                            }
                            .padding(10)
                        }
                        Spacer()
                    }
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

        ZStack {
            #if canImport(UIKit) && canImport(MetalKit) && canImport(Metal)
            MetalViewportRepresentable(
                snapshot: snapshot,
                isResetRequired: isSeekResetNeeded,
                onAvailabilityChange: { available in
                    isMetalPipelineActive = available
                }
            )
            #endif

            if !isMetalPipelineActive {
                fallbackCompositionPreview(size: size)
            }

            // 選取圖層安全框與視覺提示
            if let layer = store.selectedLayer {
                selectedLayerOverlay(layer: layer, size: size)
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

            // 動態示意格線與光暈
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

            // 構圖安全框
            Rectangle()
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                .foregroundStyle(Color.white.opacity(0.14))
                .padding(min(size.width, size.height) * 0.08)

            // 中央預覽狀態資訊
            VStack(spacing: 6) {
                Image(systemName: "sparkles.tv")
                    .font(.system(size: min(32, max(18, size.width * 0.12))))
                    .foregroundStyle(.white.opacity(0.75))
                Text(comp.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("\(comp.width)×\(comp.height) · \(Int(comp.fps))fps · \(Int(store.previewScale * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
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
        let localTime = store.playheadTime - layer.startTime
        let scale = layer.transform.scale.evaluate(at: localTime)
        let normX = CGFloat(scale.x / 100.0).clamped(to: 0.25...1.6)
        let normY = CGFloat(scale.y / 100.0).clamped(to: 0.25...1.6)
        let boxW = min(size.width * 0.88, size.width * 0.68 * normX)
        let boxH = min(size.height * 0.88, size.height * 0.68 * normY)

        return ZStack {
            Rectangle()
                .stroke(Color.cyan.opacity(0.5), lineWidth: 1.2)
                .frame(width: boxW, height: boxH)

            // 錨點十字
            Image(systemName: "plus.circle")
                .font(.caption2)
                .foregroundStyle(Color.cyan.opacity(0.85))
        }
        .allowsHitTesting(false)
    }

    private func splitCompareOverlay(size: CGSize) -> some View {
        let pos = CGFloat(store.upscalerConfig.splitComparePosition.clamped(to: 0.0...1.0))
        let splitX = size.width * pos

        return ZStack(alignment: .topLeading) {
            // 右側超分強化視覺提示層（供非真實著色器環境區分左右邊界）
            if !isMetalPipelineActive {
                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(width: max(0, size.width - splitX), height: size.height)
                    .offset(x: splitX)
                    .allowsHitTesting(false)
            }

            // 頂部標籤
            HStack {
                Text("原片 Bilinear")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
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

            // 發光垂直分隔線
            Rectangle()
                .fill(Color.white.opacity(0.92))
                .frame(width: 2, height: size.height)
                .shadow(color: .cyan.opacity(0.9), radius: 5)
                .offset(x: max(0, min(size.width - 2, splitX - 1)))
                .allowsHitTesting(false)

            // 可拖曳分割滑桿圓形控制鈕
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 34, height: 34)
                Circle()
                    .stroke(Color.cyan, lineWidth: 2)
                    .frame(width: 34, height: 34)
                Image(systemName: "arrow.left.and.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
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
                guard zoomScale > 1.02 else { return }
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
        let availW = max(120, container.width - pad * 2)
        let availH = max(120, container.height - pad * 2)
        let containerAspect = availW / availH
        if containerAspect > aspect {
            return CGSize(width: availH * aspect, height: availH)
        } else {
            return CGSize(width: availW, height: availW / aspect)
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
