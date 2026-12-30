import SwiftUI
import CurveMath
import EditorCore

@MainActor
struct CanvasEyedropper: View {
    let store: EditorStore
    let target: ColorPickerTarget
    let layer: Layer
    let mapping: CanvasMapping
    @State private var point: CGPoint?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { request($0.location, commit: false) }
                    .onEnded { request($0.location, commit: true) })
            if let point {
                Image(systemName: "scope").position(point).allowsHitTesting(false)
                PickerLoupe(colors: store.samplePatch, color: store.pickedColor)
                    .position(x: min(max(45, point.x), mapping.view.width - 45),
                              y: point.y > 115 ? point.y - 66 : point.y + 60)
                    .allowsHitTesting(false)
            }
            HStack {
                Text(store.sampleRequest == nil && point != nil && store.pickedColor == nil ? "此處無可取樣像素" : "拖曳取色，放開套用")
                    .font(Studio.number)
                Button("取消") { store.pickerTarget = nil }
            }.padding(6).background(Studio.panel).padding(6)
        }
        .frame(width: mapping.view.width, height: mapping.view.height)
    }

    private func request(_ location: CGPoint, commit: Bool) {
        point = location
        let uv = mapping.uv(location)
        let crop = layer.transform.crop
        let x = layer.transform.flipHorizontal ? 1-uv.x : uv.x
        let y = layer.transform.flipVertical ? 1-uv.y : uv.y
        guard x >= crop.left, x <= 1-crop.right, y >= crop.top, y <= 1-crop.bottom else {
            store.sampleRequest = nil
            store.samplePatch = []
            store.pickedColor = nil
            return
        }
        store.sampleRequest = CanvasSampleRequest(target: target, uv: uv, commit: commit,
            localTime: store.playheadTime - layer.startTime) { [weak store] id, colors in
                store?.receiveSample(id: id, colors: colors)
            }
    }
}

extension EditorStore {
    func receiveSample(id: UUID, colors: [RGBA]) {
        guard let request = sampleRequest, request.id == id, pickerTarget == request.target else { return }
        sampleRequest = nil
        samplePatch = colors
        pickedColor = nil
        guard colors.count == 81, let layer = selectedLayer, layer.id == request.target.layerID,
              !layer.isLocked, playheadTime - layer.startTime == request.localTime else { return }
        var sum = Vec2.zero
        var blue = 0.0, weight = 0.0
        for y in 3...5 {
            for x in 3...5 {
                let c = colors[y*9+x]
                sum = sum + Vec2(x: c.r, y: c.g) * c.a
                blue += c.b * c.a
                weight += c.a
            }
        }
        guard weight > 0 else { return }
        let color = RGBA(r: sum.x/weight, g: sum.y/weight, b: blue/weight, a: 1)
        pickedColor = color
        if request.commit {
            updateEffectParameter(layerID: layer.id, effectID: request.target.effectID,
                                  key: request.target.key, value: .color(color))
            pickerTarget = nil
        }
    }
}

@MainActor
private struct PickerLoupe: View {
    let colors: [RGBA]
    let color: RGBA?

    var body: some View {
        VStack(spacing: 3) {
            Canvas { context, size in
                let d = size.width / 9
                for (i, c) in colors.enumerated() {
                    let rect = CGRect(x: CGFloat(i%9)*d, y: CGFloat(i/9)*d, width: d+0.5, height: d+0.5)
                    context.fill(Path(rect), with: .color(Color(red: c.r, green: c.g, blue: c.b, opacity: c.a)))
                }
                context.stroke(Path(CGRect(x: 16, y: 16, width: 16, height: 16)), with: .color(.white))
            }.frame(width: 48, height: 48)
            if let color {
                Text(String(format: "#%02X%02X%02X", Int((color.r*255).rounded()),
                            Int((color.g*255).rounded()), Int((color.b*255).rounded()))).font(Studio.number)
            }
        }.padding(5).background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radiusPanel))
    }
}
