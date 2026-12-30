import SwiftUI
import CurveMath
import EditorCore

struct CanvasMapping {
    let source: Vec2
    let canvas: Vec2
    let view: CGSize
    let world: Matrix3x3
    let inverse: Matrix3x3

    @MainActor init(store: EditorStore, layer: Layer, size: CGSize) {
        view = size
        let comp = store.activeComposition
        canvas = Vec2(x: Double(comp.width), y: Double(comp.height))
        source = LayerTransformResolver.logicalSize(for: layer, in: comp,
            assetsByID: Dictionary(uniqueKeysWithValues: store.project.assets.map { ($0.id, $0) }),
            allCompositions: store.project.compositions)
        let transform = LayerTransformResolver.contentToWorldMatrix(for: layer, in: comp,
                                                                    sourceSize: source, at: store.playheadTime)
        let x = layer.transform.flipHorizontal, y = layer.transform.flipVertical
        let flip = Matrix3x3.translation(x: x ? source.x : 0, y: y ? source.y : 0)
            * Matrix3x3.scale(x: x ? -1 : 1, y: y ? -1 : 1)
        world = layer.type == .adjustment ? .identity : transform * flip
        inverse = world.inverted()
    }

    func pixels(_ uv: Vec2) -> Vec2 { Vec2(x: uv.x * source.x, y: uv.y * source.y) }
    func normalized(_ px: Vec2) -> Vec2 { Vec2(x: px.x / source.x, y: px.y / source.y) }

    func screen(_ uv: Vec2) -> CGPoint {
        let p = world.transformPoint(pixels(uv))
        return CGPoint(x: p.x * view.width / canvas.x, y: p.y * view.height / canvas.y)
    }

    func uv(_ point: CGPoint) -> Vec2 {
        normalized(inverse.transformPoint(Vec2(x: point.x * canvas.x / view.width,
                                               y: point.y * canvas.y / view.height)))
    }
}

@MainActor
struct CanvasMaskEditorOverlay: View {
    let store: EditorStore
    let layer: Layer
    let selection: MaskSelection
    let mask: MaskPath
    let geometry: MaskGeometry
    let mapping: CanvasMapping
    @State private var original: MaskPath?
    @State private var handle: Handle = .move
    @State private var showMatte = true
    @State private var snapped = false
    @State private var selectedVertex: Int?
    private var time: RationalTime { max(.zero, store.playheadTime - layer.startTime) }

    private enum Handle {
        case move, rotate, feather, resize(Int, Int), vertex(Int, Int)
    }

    private func rotate(_ d: Vec2, _ degrees: Double) -> Vec2 {
        let a = degrees * .pi / 180
        return Vec2(x: d.x * cos(a) - d.y * sin(a), y: d.x * sin(a) + d.y * cos(a))
    }

    private var vertices: [BezierVertex] {
        geometry.path(at: time, width: mapping.source.x, height: mapping.source.y).vertices
    }

    private var outline: Path {
        let points = vertices
        var p = Path()
        guard let last = points.last else { return p }
        p.move(to: mapping.screen(last.position))
        var prev = last
        for v in points {
            p.addCurve(to: mapping.screen(v.position), control1: mapping.screen(prev.position + prev.outTangent),
                       control2: mapping.screen(v.position + v.inTangent))
            prev = v
        }
        p.closeSubpath()
        return p
    }

    private var handles: [(Handle, CGPoint)] {
        let center = geometry.center.evaluate(at: time)
        let size = mapping.pixels(geometry.size.evaluate(at: time))
        func point(_ x: Double, _ y: Double) -> CGPoint {
            let delta = rotate(Vec2(x: x, y: y), geometry.rotation.evaluate(at: time))
            return mapping.screen(center + mapping.normalized(delta))
        }
        let gap = 25 * mapping.canvas.y / mapping.view.height
        var controls: [(Handle, CGPoint)] = [(.rotate, point(0, -size.y/2 - gap)),
            (.feather, point(size.x/2 + gap + mask.feather.evaluate(at: time), 0))]
        if geometry.shape == .freeform {
            for (i, v) in vertices.enumerated() {
                controls.append((.vertex(i, 0), mapping.screen(v.position)))
                if selectedVertex == i {
                    let a = v.inTangent == .zero ? Vec2(x: -gap / mapping.source.x, y: 0) : v.inTangent
                    let b = v.outTangent == .zero ? Vec2(x: gap / mapping.source.x, y: 0) : v.outTangent
                    controls.append((.vertex(i, -1), mapping.screen(v.position + a)))
                    controls.append((.vertex(i, 1), mapping.screen(v.position + b)))
                }
            }
        } else {
            for i in -1...1 {
                for j in -1...1 where i != 0 || j != 0 {
                    controls.append((.resize(i, j), point(Double(i) * size.x/2, Double(j) * size.y/2)))
                }
            }
        }
        return controls
    }

    var body: some View {
        let line = outline
        let knobs = handles
        ZStack(alignment: .bottom) {
            Canvas { context, size in
                if showMatte {
                    var shade = line
                    if !mask.isInverted { shade.addRect(CGRect(origin: .zero, size: size)) }
                    context.fill(shade, with: .color(Studio.danger.opacity(0.16)), style: FillStyle(eoFill: true))
                }
                context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                for (kind, pt) in knobs {
                    let dot = Path(ellipseIn: CGRect(x: pt.x-5, y: pt.y-5, width: 10, height: 10))
                    let color: Color
                    switch kind {
                    case .feather: color = Studio.keyframe
                    case .rotate: color = Studio.success
                    default: color = Studio.accent
                    }
                    context.fill(dot, with: .color(color))
                    context.stroke(dot, with: .color(.white), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(MagnificationGesture().onChanged { factor in
                begin()
                guard let start = original?.geometry else { return }
                let size = start.size.evaluate(at: time) * Double(factor)
                update { $0.geometry?.size.writeMaskValue(size.clamped(minX: 0.001, maxX: 2, minY: 0.001, maxY: 2), at: time) }
            }.onEnded { _ in finish() }.exclusively(before: drag))
            HStack {
                StudioToolButton(title: "預覽覆蓋", icon: showMatte ? "eye" : "eye.slash") { showMatte.toggle() }
                Text(geometry.shape == .freeform ? "輕點加點 · 拖曳頂點" : "綠點旋轉 · 琥珀點羽化").font(Studio.number)
                Button("完成") { store.editingMask = nil }
            }.padding(4).background(Studio.panel).padding(6)
        }.frame(width: mapping.view.width, height: mapping.view.height)
        .onDisappear { finish() }
    }

    private func begin() {
        if original == nil { original = mask; store.maskDrag(true) }
    }

    private func finish() {
        if original != nil { original = nil; snapped = false; store.maskDrag(false) }
    }

    private func update(_ body: (inout MaskPath) -> Void) {
        store.editMasks(layer.id) { selection.update(&$0, body) }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0).onChanged { event in
            if original == nil {
                handle = handles.first { hypot($0.1.x-event.startLocation.x, $0.1.y-event.startLocation.y) < 14 }?.0 ?? .move
                begin()
            }
            guard let base = original, let g = base.geometry else { return }
            let start = mapping.uv(event.startLocation), end = mapping.uv(event.location)
            let center = g.center.evaluate(at: time), size = g.size.evaluate(at: time)
            let delta = rotate(mapping.pixels(end - start), -g.rotation.evaluate(at: time))
            switch handle {
            case .move:
                let target = snap(center + (end - start))
                update { $0.geometry?.center.writeMaskValue(target, at: time) }
            case .resize(let x, let y):
                let d = mapping.normalized(delta * 2)
                var next = Vec2(x: size.x + Double(x) * d.x, y: size.y + Double(y) * d.y)
                if g.uniformSizeLocked {
                    next = size * (x == 0 ? next.y / max(size.y, 0.001) : next.x / max(size.x, 0.001))
                }
                next = next.clamped(minX: 0.001, maxX: 2, minY: 0.001, maxY: 2)
                update { $0.geometry?.size.writeMaskValue(next, at: time) }
            case .rotate:
                let p = mapping.pixels(end - center)
                let raw = atan2(p.x, -p.y) * 180 / .pi
                let stop = (raw / 45).rounded() * 45
                let near = store.isCanvasSnapEnabled && abs(raw-stop) < 3
                if near && !snapped { store.triggerLightSnapHaptic() }
                snapped = near
                update { $0.geometry?.rotation.writeMaskValue(near ? stop : raw, at: time) }
            case .feather:
                let value = min(200, max(0, base.feather.evaluate(at: time) + delta.x))
                update { $0.feather.writeMaskValue(value, at: time) }
            case .vertex(let i, let side):
                selectedVertex = i
                if event.translation != .zero { editPath(g, at: end, index: i, side: side) }
            }
        }.onEnded { event in
            if case .move = handle, let g = original?.geometry, g.shape == .freeform,
               hypot(event.translation.width, event.translation.height) < 3 {
                editPath(g, at: mapping.uv(event.location), index: nil, side: 0)
            }
            finish()
        }
    }

    private func editPath(_ g: MaskGeometry, at uv: Vec2, index: Int?, side: Int) {
        var prop = g.freeformPath ?? .init(staticValue: MaskGeometry.unitBox)
        var path = prop.evaluate(at: time)
        let pos = rotate(mapping.pixels(uv - g.center.evaluate(at: time)), -g.rotation.evaluate(at: time))
        let size = mapping.pixels(g.size.evaluate(at: time))
        let local = Vec2(x: pos.x / max(0.001, size.x) + 0.5, y: pos.y / max(0.001, size.y) + 0.5)
        if let i = index, path.vertices.indices.contains(i) {
            let offset = local - path.vertices[i].position
            if side == 0 { path.vertices[i].position = local }
            if side < 0 { path.vertices[i].inTangent = offset }
            if side > 0 { path.vertices[i].outTangent = offset }
        } else {
            let points = path.vertices
            func distance(_ i: Int) -> Double {
                let a = points[i].position, d = points[(i+1) % points.count].position - a
                let v = local - a
                let t = (v.x*d.x + v.y*d.y) / max(1e-8, d.x*d.x + d.y*d.y)
                let diff = v - d * min(1, max(0, t))
                return hypot(diff.x, diff.y)
            }
            let nearest = points.indices.min { distance($0) < distance($1) } ?? -1
            path.vertices.insert(.init(position: local), at: nearest + 1)
            selectedVertex = nearest + 1
        }
        prop.writeMaskValue(path, at: time)
        update { $0.geometry?.freeformPath = prop }
    }

    private func snap(_ center: Vec2) -> Vec2 {
        guard store.isCanvasSnapEnabled else { return center }
        let p = mapping.world.transformPoint(mapping.pixels(center))
        let bounds = LayerBounds(minX: p.x, maxX: p.x, minY: p.y, maxY: p.y, corners: [p])
        let result = ViewportSnapEngine.snap(bounds: bounds, compositionWidth: mapping.canvas.x,
            compositionHeight: mapping.canvas.y, threshold: 5 * mapping.canvas.x / mapping.view.width)
        store.setActiveSnapGuides(result.activeGuides)
        return center + mapping.normalized(mapping.inverse.linearTransform(Vec2(x: result.deltaX, y: result.deltaY)))
    }
}
