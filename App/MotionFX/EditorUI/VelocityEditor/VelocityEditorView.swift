import Foundation
import CurveMath
import EditorCore

#if canImport(SwiftUI)
import SwiftUI

@MainActor
public struct VelocityEditorView: View {
    let store: EditorStore
    let compact: Bool

    public init(store: EditorStore, compact: Bool = false) {
        self.store = store
        self.compact = compact
    }

    public var body: some View {
        if let layer = store.selectedLayer, layer.usesCurve, let track = layer.timeRemap {
            let editor = VelocityPanel(store: store, graph: SpeedGraphData(layer, track), compact: compact)
            if compact { editor } else { ScrollView { editor.padding() } }
        } else {
            ContentUnavailableView("尚未啟用曲線變速", systemImage: "speedometer",
                                   description: Text("請回到變速分頁開啟曲線變速，或重做上次操作。"))
        }
    }
}

private struct SpeedNode: Identifiable {
    let id: UUID
    let u: Double
    let value: Double
}

private struct SpeedGraphData {
    let layer: Layer
    let track: TimeRemapTrack
    let nodes: [SpeedNode]
    let ramp: VelocityIntegrator?
    let range: ClosedRange<Double>
    var isMap: Bool { track.mode == .keyframeMap }
    var unit: String { isMap ? "s" : "×" }

    init(_ layer: Layer, _ track: TimeRemapTrack) {
        self.layer = layer
        self.track = track
        let window = layer.sourceWindow
        func progress(_ time: RationalTime) -> Double { (time - layer.inPoint).seconds / layer.outputSpan }
        if track.isSimple {
            range = 0.1...10
            ramp = track.simpleIntegrator
            nodes = track.simplePoints.map { SpeedNode(id: $0.id, u: $0.normalizedTime, value: $0.speed) }
        } else if track.mode == .keyframeMap {
            range = window.head...(window.head + window.span)
            ramp = nil
            nodes = track.sourceTimeKeyframes.keyframes.map { SpeedNode(id: $0.id, u: progress($0.time), value: $0.value) }
        } else {
            range = -2...10
            ramp = track.proIntegrator(head: window.head)
            nodes = track.speedPoints.map { SpeedNode(id: $0.id, u: progress($0.outputTime), value: $0.speed) }
        }
    }

    func seconds(_ u: Double) -> Double { layer.inPoint.seconds + u * layer.outputSpan }
    func progress(_ time: RationalTime) -> Double { ((time - layer.inPoint).seconds / layer.outputSpan).clamped(to: 0...1) }
    func previewTime(_ u: Double, span: Double? = nil) -> RationalTime {
        let duration = span ?? layer.outputSpan
        let tick = 1 / Double(RationalTime.defaultTimescale)
        return layer.inPoint + .fromSeconds(min(duration * u, max(0, duration - tick)))
    }

    func value(_ u: Double) -> Double {
        if let ramp { return ramp.instantSpeed(atOutputTime: track.isSimple ? u : seconds(u)) }
        return track.sourceTimeKeyframes.evaluate(at: .fromSeconds(seconds(u)))
    }

    var axisLabels: [Double] {
        if isMap { return [range.lowerBound, value(0.5), range.upperBound] }
        return track.isSimple ? [0.1, 1, 10] : [-2, -1, 0, 1, 2, 5, 10]
    }

    func y(_ value: Double) -> Double {
        let v = value.clamped(to: range)
        if track.isSimple { return (1 - log10(v)) / 2 }
        if !isMap { return 1 - SpeedScale.proPosition(v) }
        return (range.upperBound - v) / (range.upperBound - range.lowerBound)
    }

    func nearest(_ u: Double) -> SpeedNode? {
        let nearest = nodes.min { abs($0.u - u) < abs($1.u - u) }
        guard let nearest, abs(nearest.u - u) <= max(0.001, min(0.01, 0.012 / layer.outputSpan)) else { return nil }
        return nearest
    }

    func locked(_ node: SpeedNode) -> Bool {
        track.isSimple && (node.id == nodes.first?.id || node.id == nodes.last?.id)
    }

    @MainActor
    func move(_ node: SpeedNode, to input: Double, value: Double, store: EditorStore) {
        guard let i = nodes.firstIndex(where: { $0.id == node.id }) else { return }
        let gap = max(0.001, 1.0 / (60000 * layer.outputSpan))
        let lo = i == 0 ? 0 : max(0, nodes[i-1].u + gap)
        let hi = i == nodes.count-1 ? 1 : min(1, nodes[i+1].u - gap)
        let u = locked(node) || hi < lo ? node.u : input.clamped(to: lo...hi)
        let v = value.clamped(to: range)
        let time = RationalTime.fromSeconds(seconds(u))
        store.editTrack(layer) { next in
            if next.isSimple, let j = next.simplePoints.firstIndex(where: { $0.id == node.id }) {
                next.simplePoints[j].normalizedTime = u
                next.simplePoints[j].speed = v
                next.simplePresetID = "custom"
            } else if isMap, let j = next.sourceTimeKeyframes.keyframes.firstIndex(where: { $0.id == node.id }) {
                next.sourceTimeKeyframes.keyframes[j].time = time
                next.sourceTimeKeyframes.keyframes[j].value = v
            } else if let j = next.speedPoints.firstIndex(where: { $0.id == node.id }) {
                next.speedPoints[j].outputTime = time
                next.speedPoints[j].speed = v
            }
        }
        let span = store.selectedLayer?.outputSpan ?? layer.outputSpan
        store.seek(to: previewTime(u, span: span))
    }
}

@MainActor
private struct VelocityPanel: View {
    let store: EditorStore
    let graph: SpeedGraphData
    let compact: Bool

    var body: some View {
        let u = graph.progress(store.playheadTime)
        let node = graph.nearest(u)
        VStack(alignment: .leading, spacing: 12) {
            VelocityModes(store: store, graph: graph)
            SpeedPlot(store: store, graph: graph, u: u)
                .frame(height: compact ? 194 : 292)
            VelocityActions(store: store, graph: graph, u: u, node: node)
            if !graph.track.isSimple, let node {
                ProfessionalControls(store: store, graph: graph, node: node)
            }
            VelocityReadout(store: store, layer: graph.layer)
            if graph.layer.type == .video {
                VelocityBakeControls(store: store, layer: graph.layer)
            }
        }
        .onDisappear { store.endSpeedEdit() }
    }
}

@MainActor
private struct VelocityModes: View {
    let store: EditorStore
    let graph: SpeedGraphData

    var body: some View {
        let track = graph.track
        let layer = graph.layer
        Picker("曲線變速", selection: Binding(get: { track.curveStyle }, set: { style in
            store.editTrack(layer) {
                $0.curveStyle = style
                $0.mode = .speedRamp
            }
        })) {
            Text("簡易模式").tag(CurveSpeedStyle.simpleCapCut)
            Text("專業模式").tag(CurveSpeedStyle.proAE)
        }.pickerStyle(.segmented)
        if track.isSimple {
            SpeedTemplates(store: store, layer: layer)
        } else {
            Picker("時間模式", selection: Binding(get: { track.mode }, set: { mode in
                store.editTrack(layer) { $0.mode = mode }
            })) {
                Text("Speed Graph").tag(TimeRemapMode.speedRamp)
                Text("Time Remap").tag(TimeRemapMode.keyframeMap)
            }.pickerStyle(.segmented)
        }
        HStack {
            Text(String(format: "%.2fs → %.2fs", layer.sourceWindow.span, layer.outputSpan))
                .monospacedDigit()
            Spacer()
            Button("重置為 1x") {
                store.editTrack(layer) {
                    if track.isSimple {
                        $0.simplePresetID = "custom"
                        $0.simplePoints = SpeedTemplate.custom.points
                    } else if graph.isMap { $0.sourceTimeKeyframes.keyframes = [] }
                    else { $0.speedPoints = [] }
                }
            }
        }.font(.caption)
    }
}

@MainActor
private struct SpeedTemplates: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(SpeedTemplate.allCases, id: \.self) { item in
                    let active = (layer.timeRemap?.simplePresetID ?? "custom") == item.rawValue
                    Button(item.title) {
                        store.editTrack(layer) {
                            $0.simplePoints = item.points
                            $0.simplePresetID = item.rawValue
                        }
                        store.seek(to: layer.inPoint)
                    }
                    .buttonStyle(.bordered).tint(active ? Studio.accent : Color.secondary)
                }
            }
        }.controlSize(.small)
    }
}

@MainActor
private struct SpeedPlot: View {
    let store: EditorStore
    let graph: SpeedGraphData
    let u: Double
    @State private var dragged: UUID?
    @State private var lastStop: Double?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let beats = store.project.beatMarkers.filter { $0.time >= graph.layer.inPoint && $0.time <= graph.layer.outPoint }
            ZStack {
                if !graph.isMap {
                    ForEach(graph.axisLabels, id: \.self) { value in
                        Text(String(format: "%.3g×", value)).font(Studio.number)
                            .foregroundStyle(Studio.secondary)
                            .frame(width: 34, alignment: .trailing)
                            .position(x: -29, y: size.height * CGFloat(graph.y(value)))
                            .allowsHitTesting(false)
                    }
                }
                SpeedPlotLines(store: store, graph: graph, beats: beats, u: u)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        store.pause()
                        let x = Double(event.location.x / max(1, size.width)).clamped(to: 0...1)
                        store.seek(to: graph.previewTime(x))
                    })
                ForEach(graph.nodes) { node in
                    if (0...1).contains(node.u) {
                        let selected = graph.nearest(u)?.id == node.id
                        Circle().fill(selected ? Studio.keyframe : Studio.accent)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.white, lineWidth: 1.6))
                            .frame(width: 32, height: 34).contentShape(Rectangle())
                            .gesture(pointGesture(node, size: size, beats: beats))
                            .position(x: CGFloat(node.u) * size.width, y: CGFloat(graph.y(node.value)) * size.height)
                    }
                }
                if let node = graph.nodes.first(where: { $0.id == dragged }) {
                    Text(String(format: "%.3f", node.value) + graph.unit)
                        .font(.caption.bold().monospacedDigit()).padding(6)
                        .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: Studio.radiusControl)).foregroundStyle(.yellow)
                        .position(x: min(size.width - 34, max(34, size.width * CGFloat(node.u))),
                                  y: max(12, size.height * CGFloat(graph.y(node.value)) - 34))
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "velocityPlot")
        }
        .padding(.leading, graph.isMap ? 20 : 48).padding(.trailing, 20).padding(.vertical, 22)
        .background(Color.black.opacity(0.48), in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
    }

    private func pointGesture(_ node: SpeedNode, size: CGSize, beats: [BeatMarker]) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("velocityPlot"))
            .onChanged { event in
                store.pause()
                if dragged == nil {
                    dragged = node.id
                    store.seek(to: graph.previewTime(node.u))
                }
                guard abs(event.translation.width) + abs(event.translation.height) > 2 else { return }
                store.beginSpeedEdit(graph.layer)
                // A moving view's local coordinates also move. Use a named, stationary plot space.
                var x = Double(event.location.x / max(1, size.width)).clamped(to: 0...1)
                if store.isTimelineSnapEnabled,
                   let beat = beats.min(by: { abs(graph.progress($0.time) - x) < abs(graph.progress($1.time) - x) }),
                   abs(graph.progress(beat.time) - x) * Double(size.width) < 8 {
                    x = graph.progress(beat.time)
                }
                let y = Double(event.location.y / max(1, size.height)).clamped(to: 0...1)
                let limits = graph.range
                var v = limits.upperBound - y * (limits.upperBound - limits.lowerBound)
                if graph.track.isSimple { v = pow(10, 1 - 2*y) }
                else if !graph.isMap { v = SpeedScale.proSpeed(1 - y) }
                if !graph.isMap {
                    let stops = graph.track.isSimple ? SpeedScale.stops : [-2, -1, 0, 1, 2, 5, 10]
                    let stop = stops.first { abs(graph.y($0) - y) < 0.018 }
                    if let stop {
                        v = stop
                        if stop != lastStop { speedHaptic() }
                    }
                    lastStop = stop
                }
                graph.move(node, to: x, value: v, store: store)
            }
            .onEnded { _ in
                dragged = nil
                lastStop = nil
                store.endSpeedEdit()
            }
    }
}

@MainActor
private struct SpeedPlotLines: View {
    let store: EditorStore
    let graph: SpeedGraphData
    let beats: [BeatMarker]
    let u: Double

    var body: some View {
        let audio = store.primaryAudioLayer
        let peaks = audio.map { store.waveform(for: $0) } ?? []
        Canvas { context, size in
            let w = size.width, h = size.height
            StudioGrid.draw(in: CGRect(origin: .zero, size: size), seconds: graph.layer.outputSpan, context: &context)
            if let audio, !peaks.isEmpty {
                var bars = Path()
                for i in peaks.indices {
                    let t = audio.inPoint.seconds + audio.outputSpan * Double(i) / Double(peaks.count)
                    let x = w * CGFloat((t - graph.layer.inPoint.seconds) / graph.layer.outputSpan)
                    guard x >= 0 && x <= w else { continue }
                    let dy = CGFloat(peaks[i]) * h * 0.4
                    bars.move(to: CGPoint(x: x, y: h/2 - dy))
                    bars.addLine(to: CGPoint(x: x, y: h/2 + dy))
                }
                context.stroke(bars, with: .color(Studio.secondary.opacity(0.36)), lineWidth: 2)
            }
            for beat in beats {
                let x = w * CGFloat(graph.progress(beat.time))
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: h)), with: .color(.orange.opacity(0.52)))
            }
            for v in graph.axisLabels {
                let y = h * CGFloat(graph.y(v))
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: w, y: y))
                context.stroke(line, with: .color(.white.opacity(0.34)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                if graph.isMap {
                    let label = Text(String(format: "%.3g", v) + graph.unit).font(Studio.number).foregroundColor(Studio.secondary)
                    context.draw(label, at: CGPoint(x: 10, y: max(9, y - 9)), anchor: .leading)
                }
            }
            var line = Path()
            for i in 0...300 {
                let p = Double(i) / 300
                let point = CGPoint(x: w * CGFloat(p), y: h * CGFloat(graph.y(graph.value(p))))
                if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            context.stroke(line, with: .color(Studio.accent), lineWidth: 2.6)
            context.fill(Path(CGRect(x: CGFloat(u) * w - 1, y: 0, width: 2, height: h)), with: .color(.white))
        }
    }
}

@MainActor
private struct VelocityActions: View {
    let store: EditorStore
    let graph: SpeedGraphData
    let u: Double
    let node: SpeedNode?

    var body: some View {
        HStack {
            if let node {
                if graph.locked(node) {
                    Button("重置端點為 1x") { graph.move(node, to: node.u, value: 1, store: store) }
                } else {
                    Button("刪除點", role: .destructive) {
                        store.editTrack(graph.layer) { track in
                            if track.isSimple {
                                track.simplePoints.removeAll { $0.id == node.id }
                                track.simplePresetID = "custom"
                            } else if graph.isMap {
                                track.sourceTimeKeyframes.keyframes.removeAll { $0.id == node.id }
                            } else {
                                track.speedPoints.removeAll { $0.id == node.id }
                            }
                        }
                    }.disabled(graph.nodes.count < 2)
                }
                Spacer()
                SpeedNumberField(value: node.value, unit: graph.unit) {
                    graph.move(node, to: node.u, value: $0, store: store)
                }.id(node.id)
            } else {
                Button("新增點", action: add)
                Spacer()
                Text(String(format: "%.3f", graph.value(u)) + graph.unit).monospacedDigit()
            }
        }.font(.caption.bold()).buttonStyle(.bordered)
    }

    private func add() {
        let value = graph.value(u)
        let time = RationalTime.fromSeconds(graph.seconds(u))
        store.editTrack(graph.layer) { track in
            if track.isSimple {
                track.simplePoints.append(SimpleSpeedPoint(normalizedTime: u, speed: value))
                track.simplePresetID = "custom"
            } else if graph.isMap {
                track.sourceTimeKeyframes.keyframes.append(Keyframe(time: time, value: value, interpolation: .linear))
                track.sourceTimeKeyframes.keyframes.sort { $0.time < $1.time }
            } else {
                track.speedPoints.append(SpeedPoint(outputTime: time, speed: value))
                track.speedPoints.sort { $0.outputTime < $1.outputTime }
            }
        }
        if let layer = store.selectedLayer { store.seek(to: layer.inPoint + .fromSeconds(u * layer.outputSpan)) }
    }
}

@MainActor
private struct ProfessionalControls: View {
    let store: EditorStore
    let graph: SpeedGraphData
    let node: SpeedNode

    var body: some View {
        if graph.isMap, let key = graph.track.sourceTimeKeyframes.keyframes.first(where: { $0.id == node.id }) {
            Picker("插值", selection: Binding(get: { key.interpolation }, set: { interpolation in
                store.editTrack(graph.layer) { track in
                    if let i = track.sourceTimeKeyframes.keyframes.firstIndex(where: { $0.id == node.id }) {
                        track.sourceTimeKeyframes.keyframes[i].interpolation = interpolation
                    }
                }
            })) {
                Text("貝茲").tag(KeyframeInterpolation.bezier)
                Text("線性").tag(KeyframeInterpolation.linear)
                Text("定格").tag(KeyframeInterpolation.hold)
            }.pickerStyle(.segmented)
        } else if let point = graph.track.speedPoints.first(where: { $0.id == node.id }) {
            SpeedHandles(store: store, layer: graph.layer, point: point)
        }
    }
}

@MainActor
private struct SpeedHandles: View {
    let store: EditorStore
    let layer: Layer
    let point: SpeedPoint

    var body: some View {
        Picker("手把", selection: Binding(get: { point.handleLock }, set: { mode in
            update { $0.handleLock = mode }
        })) {
            Text("Smooth").tag(HandleLockMode.smooth)
            Text("Broken").tag(HandleLockMode.broken)
        }.pickerStyle(.segmented)
        HStack {
            Button("Linear") { preset(1.0/3, 1.0/3) }
            Button("Easy Ease") { preset(0.5, 0) }
            Button("Expo") { preset(0.88, 0) }
            Button("定格") { update { $0.speed = 0 } }
        }.font(.caption).buttonStyle(.bordered)
        SpeedHandlePair(store: store, layer: layer, label: "入", value: point.inInfluence) { v in
            update {
                $0.inInfluence = v
                if $0.handleLock != .broken { $0.outInfluence = Vec2(x: v.x, y: 1 - v.y) }
            }
        }
        SpeedHandlePair(store: store, layer: layer, label: "出", value: point.outInfluence) { v in
            update {
                $0.outInfluence = v
                if $0.handleLock != .broken { $0.inInfluence = Vec2(x: v.x, y: 1 - v.y) }
            }
        }
    }

    private func update(_ change: (inout SpeedPoint) -> Void) {
        store.editTrack(layer) { track in
            if let i = track.speedPoints.firstIndex(where: { $0.id == point.id }) { change(&track.speedPoints[i]) }
        }
    }

    private func preset(_ x: Double, _ y: Double) {
        update {
            $0.outInfluence = Vec2(x: x, y: y)
            $0.inInfluence = Vec2(x: x, y: 1 - y)
        }
    }
}

@MainActor
private struct SpeedHandlePair: View {
    let store: EditorStore
    let layer: Layer
    let label: String
    let value: Vec2
    let commit: (Vec2) -> Void

    var body: some View {
        HStack {
            Text(label + " X")
            StudioMicroSlider(value: Binding(get: { value.x }, set: { store.beginSpeedEdit(layer); commit(Vec2(x: $0, y: value.y)) }),
                   in: 0...1, onEditingChanged: editing)
            Text("Y")
            StudioMicroSlider(value: Binding(get: { value.y }, set: { store.beginSpeedEdit(layer); commit(Vec2(x: value.x, y: $0)) }),
                   in: 0...1, onEditingChanged: editing)
        }.font(.caption)
    }

    private func editing(_ active: Bool) {
        if active { store.beginSpeedEdit(layer) } else { store.endSpeedEdit() }
    }
}

@MainActor
private struct VelocityReadout: View {
    private func readout(_ fallback: Double) -> FrameSampleRequest {
        var duration = fallback
        var fps = store.activeComposition.fps
        if case let .video(id, length) = layer.payload {
            fps = store.project.assets.first { $0.id == id }?.fps ?? fps
            if length.seconds > 0 { duration = max(0, length.seconds - 1 / max(1, fps)) }
        }
        return ClipTimeMap(layer, duration: duration).sample(at: store.playheadTime.seconds, fps: fps)
    }

    let store: EditorStore
    let layer: Layer

    var body: some View {
        let window = layer.sourceWindow
        let sample = readout(window.head + window.span)
        VStack(alignment: .leading, spacing: 5) {
            Text(String(format: "瞬時倍率 %.3f×   來源 %.3fs", sample.instantSpeed, sample.sourceTime))
            Text("影格 \(sample.sourceFrameIndex0) → \(sample.sourceFrameIndex1)    t " + String(format: "%.3f", sample.fractionT))
            Toggle("節拍磁吸  ·  \(store.project.beatMarkers.count) 個節拍",
                   isOn: Binding(get: { store.isTimelineSnapEnabled }, set: { store.isTimelineSnapEnabled = $0 }))
                .controlSize(.small)
        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
}

@MainActor
private struct RIFESelectionControls: View {
    let store: EditorStore
    let layer: Layer

    var body: some View {
        let config = layer.frameInterpolation
        let policy = store.rifePolicy
        VStack(alignment: .leading, spacing: 9) {
            Toggle("即時 AI 預覽", isOn: Binding(
                get: { config.previewEnabled },
                set: { value in store.editSpeed(layer.id) { $0.frameInterpolation.previewEnabled = value } }
            )).tint(Studio.accent)
            choice("預覽與預烘焙", .preview, config.rifePreviewVariant ?? config.rifeModelVariant, policy)
            choice("最終匯出", .export, config.rifeModelVariant, policy)
            Toggle("快速補幀", isOn: Binding(
                get: { config.fastRIFE ?? true },
                set: { value in store.editSpeed(layer.id) { $0.frameInterpolation.fastRIFE = value } }
            )).tint(Studio.accent)
            Text("僅適用 v4.25 Lite 和 v4.26。快速模式將推論長邊限制為預覽與預烘焙 640、匯出 896 像素。關閉可保留更多細節。")
                .font(.caption2).foregroundStyle(.secondary)
            Text("自動模式從已安裝模型中選擇。預覽逾時會顯示原始影格，匯出會重新補幀。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding(12)
        .background(Studio.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func choice(_ title: String, _ use: RIFEUse, _ id: String, _ policy: RIFEPolicy) -> some View {
        let actual = policy.selected(id, for: use)
        let value = id == "auto" ? id : (actual?.rawValue ?? id)
        let recommended = policy.ranking(for: use).first ?? .lite
        let target = actual ?? recommended
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: Binding(get: { value }, set: { newID in
                store.editSpeed(layer.id) { clip in
                    if use == .preview {
                        clip.frameInterpolation.rifePreviewVariant = newID
                    } else {
                        if clip.frameInterpolation.rifePreviewVariant == nil {
                            clip.frameInterpolation.rifePreviewVariant = clip.frameInterpolation.rifeModelVariant
                        }
                        clip.frameInterpolation.rifeModelVariant = newID
                    }
                }
            })) {
                Text("智慧自動").tag("auto")
                if id != "auto", actual == nil { Text("未知模型").tag(id) }
                ForEach(RIFEModelVariant.allCases) { variant in
                    Text(variant.displayName + (variant == recommended ? " · 推薦" : "")).tag(variant.rawValue)
                }
            }.labelsHidden().pickerStyle(.menu)
        }
        if value != "auto" && actual == nil {
            Text("此版本不支援原有模型，請重新選擇。").foregroundStyle(.orange)
        } else if !policy.installed.contains(target) {
            if let item = store.rifeModels.first(where: { $0.id == target.rawValue }) {
                if item.isDownloading {
                    ProgressView(value: item.downloadProgress)
                } else {
                    Button("下載 " + target.displayName + " · " + item.sizeLabel) {
                        store.downloadRIFEModel(id: item.id)
                    }.buttonStyle(.bordered).controlSize(.small)
                }
                if let error = item.errorMessage { Text(error).font(.caption).foregroundStyle(.orange) }
            }
        } else if value == "auto" {
            Text("目前選用 " + target.displayName).font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor
struct VelocityBakeControls: View {
    let store: EditorStore
    let layer: Layer
    var body: some View {
        let cfg = layer.frameInterpolation
        let progress = store.bakeProgressByLayer[layer.id]
        let bakeError = store.bakeErrorByLayer[layer.id]
        let cacheKey = cfg.prebakeCacheKey
        let isBaked = (cacheKey != nil)

        return VStack(spacing: 10) {
            HStack {
                Text("插值引擎")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("插值引擎", selection: Binding(
                    get: { cfg.mode },
                    set: { newMode in
                        var next = cfg
                        next.mode = newMode
                        store.editSpeed(layer.id) { $0.frameInterpolation = next }
                    }
                )) {
                    Text("無插補").tag(FrameInterpolationMode.nearest)
                    Text("影格混合").tag(FrameInterpolationMode.frameBlend)
                    Text("RIFE AI 補幀").tag(FrameInterpolationMode.rife)
                    Text("MetalFX 2x").tag(FrameInterpolationMode.metalFX2x)
                }
                .pickerStyle(.menu)
            }

            if cfg.mode == .rife {
                RIFESelectionControls(store: store, layer: layer)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("切鏡偵測靈敏度")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    Spacer()
                    Text(String(format: "%.2f", cfg.sceneCutThreshold))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.orange)
                }
                StudioMicroSlider(
                    value: Binding(
                        get: { cfg.sceneCutThreshold },
                        set: { newValue in
                            var next = cfg
                            store.beginSpeedEdit(layer)
                            next.sceneCutThreshold = newValue
                            store.editSpeed(layer.id) { $0.frameInterpolation = next }
                        }
                    ),
                    in: 0.05...0.95, onEditingChanged: { editing in
                        if editing { store.beginSpeedEdit(layer) } else { store.endSpeedEdit() }
                    }
                )
                .tint(Color.orange)
            }

            HStack(spacing: 10) {
                Button {
                    store.triggerPrebake(layerID: layer.id)
                } label: {
                    Label(isBaked ? "重新預烘焙此片段" : "預烘焙此片段", systemImage: "flame.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isBaked ? Color.green : Studio.accent)
                .controlSize(.regular)

                if let cacheKey {
                    Label("#\(cacheKey.prefix(6))", systemImage: "checkmark.circle.fill")
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(Color.green)
                }
            }

            if let prog = progress, prog > 0 && prog < 1.0 {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: prog)
                        .tint(Color.green)
                    Text(String(format: "正在預烘焙光流補幀… %.0f%%", prog * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.green)
                }
            }

            if let bakeError {
                Label(bakeError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
#endif
