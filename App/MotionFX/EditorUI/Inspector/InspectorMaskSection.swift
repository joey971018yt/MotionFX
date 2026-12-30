import SwiftUI
import EditorCore
import CurveMath

private extension MaskShapePreset {
    var label: String {
        switch self {
        case .rectangle: "矩形"
        case .ellipse: "橢圓"
        case .polygon: "多邊形／星形"
        case .freeform: "自由路徑"
        }
    }
}

@MainActor
struct InspectorMaskSection: View {
    let store: EditorStore
    let layer: Layer
    let effect: EffectInstance?
    @State private var expanded = false

    private var masks: [MaskPath] { effect?.effectMasks ?? layer.masks }
    private var count: Int { effect?.activeMasks(in: layer).count ?? masks.filter(\.isEnabled).count }

    var body: some View {
        VStack(spacing: Studio.gap) {
            HStack {
                StudioSectionHeader(title: effect == nil ? "圖層蒙版" : "特效蒙版", expanded: $expanded)
                StudioBadge(text: String(count))
            }
            if expanded {
                if let effect {
                    Toggle("啟用蒙版", isOn: Binding(get: { effect.isEffectMaskEnabled },
                        set: { enabled in editEffect { $0.isEffectMaskEnabled = enabled } }))
                    MaskScalar(store: store, title: "特效強度", range: 0...100, initial: 100,
                               time: max(.zero, store.playheadTime - layer.startTime),
                               property: effect.effectOpacity) { value in editEffect { $0.effectOpacity = value } }
                    ForEach(layer.masks) { mask in
                        Toggle("引用圖層蒙版 · " + mask.name, isOn: Binding(
                            get: { effect.linkedLayerMaskIDs.contains(mask.id) },
                            set: { enabled in
                                editEffect {
                                    $0.linkedLayerMaskIDs.removeAll { $0 == mask.id }
                                    if enabled { $0.linkedLayerMaskIDs.append(mask.id); $0.isEffectMaskEnabled = true }
                                }
                            }))
                    }
                }
                ForEach(masks) { mask in
                    MaskControls(store: store, layer: layer, selection: MaskSelection(effectID: effect?.id, id: mask.id),
                                 mask: mask)
                }
                Menu {
                    ForEach(MaskShapePreset.allCases, id: \.self) { shape in
                        Button(shape.label) { add(shape) }
                    }
                } label: { Label("新增蒙版", systemImage: "plus") }
            }
        }.font(Studio.label).controlSize(.small).disabled(layer.isLocked)
    }

    private func editEffect(_ edit: (inout EffectInstance) -> Void) {
        store.editMasks(layer.id) { layer in
            if let i = layer.effects.firstIndex(where: { $0.id == effect?.id }) { edit(&layer.effects[i]) }
        }
    }

    private func add(_ shape: MaskShapePreset) {
        let mask = MaskPath(name: "\(shape.label) \(masks.count + 1)", geometry: .init(shape: shape))
        if effect != nil {
            editEffect { $0.isEffectMaskEnabled = true; $0.effectMasks.append(mask) }
        } else {
            store.editMasks(layer.id) { $0.masks.append(mask) }
        }
    }
}

@MainActor
private struct MaskControls: View {
    let store: EditorStore
    let layer: Layer
    let selection: MaskSelection
    let mask: MaskPath
    @State private var expanded = true
    private var time: RationalTime { max(.zero, store.playheadTime - layer.startTime) }

    private func edit(_ body: (inout MaskPath) -> Void) {
        store.editMasks(layer.id) { selection.update(&$0, body) }
    }

    private func remove() {
        if store.editingMask == selection { store.editingMask = nil }
        store.editMasks(layer.id) { layer in
            if let id = selection.effectID {
                guard let i = layer.effects.firstIndex(where: { $0.id == id }) else { return }
                layer.effects[i].effectMasks.removeAll { $0.id == mask.id }
            } else {
                layer.masks.removeAll { $0.id == mask.id }
                for i in layer.effects.indices { layer.effects[i].linkedLayerMaskIDs.removeAll { $0 == mask.id } }
            }
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                StudioToolButton(title: "顯示", icon: mask.isEnabled ? "eye" : "eye.slash") {
                    edit { $0.isEnabled.toggle() }
                }
                StudioSectionHeader(title: mask.name, expanded: $expanded)
                StudioToolButton(title: "刪除蒙版", icon: "trash", action: remove)
            }
            if expanded {
                HStack {
                    Picker("混合", selection: Binding(get: { mask.mode }, set: { mode in edit { $0.mode = mode } })) {
                        Text("相加").tag(MaskBlendMode.add)
                        Text("相減").tag(MaskBlendMode.subtract)
                        Text("交集").tag(MaskBlendMode.intersect)
                    }.labelsHidden()
                    Toggle("反轉", isOn: Binding(get: { mask.isInverted }, set: { v in edit { $0.isInverted = v } }))
                }
                if let g = mask.geometry {
                    geometryControls(g)
                    MaskVector(store: store, time: time, property: g.center, size: false, locked: false) { v in
                        edit { $0.geometry?.center = v }
                    }
                    MaskVector(store: store, time: time, property: g.size, size: true, locked: g.uniformSizeLocked) { v in
                        edit { $0.geometry?.size = v }
                    }
                    MaskScalar(store: store, title: "旋轉", range: -360...360, initial: 0, time: time,
                               property: g.rotation) { v in edit { $0.geometry?.rotation = v } }
                    if g.shape == .rectangle {
                        MaskScalar(store: store, title: "圓角", range: 0...500, initial: 0, time: time,
                                   property: g.cornerRadius) { v in edit { $0.geometry?.cornerRadius = v } }
                    }
                }
                scalar("羽化", 0...200, 0, \.feather)
                scalar("擴張", -100...100, 0, \.expansion)
                scalar("不透明度", 0...100, 100, \.opacity)
            }
        }
    }

    private func scalar(_ title: String, _ range: ClosedRange<Double>, _ initial: Double,
                        _ key: WritableKeyPath<MaskPath, AnimatableProperty<Double>>) -> MaskScalar {
        MaskScalar(store: store, title: title, range: range, initial: initial, time: time,
                   property: mask[keyPath: key]) { v in edit { $0[keyPath: key] = v } }
    }

    @ViewBuilder private func geometryControls(_ g: MaskGeometry) -> some View {
        Toggle("畫布編輯蒙版", isOn: Binding(get: { store.editingMask == selection }, set: { on in
            store.pause()
            store.editingMask = on ? selection : nil
        }))
        HStack {
            Picker("形狀", selection: Binding(get: { g.shape }, set: { v in edit { $0.geometry?.shape = v } })) {
                ForEach(MaskShapePreset.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Spacer()
            StudioToolButton(title: "等比鎖定", icon: g.uniformSizeLocked ? "lock" : "lock.open",
                             active: g.uniformSizeLocked) { edit { $0.geometry?.uniformSizeLocked.toggle() } }
        }
        if g.shape == .polygon {
            Stepper("邊數 \(g.polygonSides)", value: Binding(get: { g.polygonSides },
                    set: { v in edit { $0.geometry?.polygonSides = v } }), in: 3...12)
            HStack {
                Text("內徑比")
                StudioMicroSlider(value: Binding(get: { g.innerRadiusRatio },
                    set: { v in edit { $0.geometry?.innerRadiusRatio = v } }), in: 0.05...1) { store.maskDrag($0) }
            }
        }
    }
}

extension EditorStore {
    func maskDrag(_ active: Bool) {
        if active { pause(); beginEffectParameterEdit(label: "調整蒙版") }
        else { endEffectParameterEdit(); clearActiveSnapGuides() }
    }
}

@MainActor
private struct MaskScalar: View {
    let store: EditorStore
    let title: String
    let range: ClosedRange<Double>
    let initial: Double
    let time: RationalTime
    let property: AnimatableProperty<Double>
    let update: (AnimatableProperty<Double>) -> Void

    var body: some View {
        let current = property.evaluate(at: time)
        let binding = Binding(get: { current }, set: { v in
            var p = property
            p.writeMaskValue(v, at: time)
            update(p)
        })
        MaskValueRow(store: store, title: title, range: range, initial: initial, value: binding,
                     keyed: property.keyframes.contains { $0.time == time }, toggle: {
            var p = property
            p.toggleMaskKey(current, at: time)
            update(p)
        }, curve: { mode in
            var p = property
            if let i = p.keyframes.firstIndex(where: { $0.time == time }) {
                p.keyframes[i].interpolation = mode
                update(p)
            }
        })
    }
}

@MainActor
private struct MaskVector: View {
    let store: EditorStore
    let time: RationalTime
    let property: AnimatableProperty<Vec2>
    let size: Bool
    let locked: Bool
    let update: (AnimatableProperty<Vec2>) -> Void

    var body: some View { axis(false); axis(true) }

    private func axis(_ y: Bool) -> MaskValueRow {
        let current = property.evaluate(at: time)
        let binding = Binding(get: { y ? current.y : current.x }, set: { v in
            var next = current
            if y { next.y = v } else { next.x = v }
            if locked {
                let ratio = v / max(0.001, y ? current.y : current.x)
                next = Vec2(x: current.x * ratio, y: current.y * ratio)
            }
            var p = property
            p.writeMaskValue(next, at: time)
            update(p)
        })
        return MaskValueRow(store: store, title: size ? (y ? "高度" : "寬度") : (y ? "位置 Y" : "位置 X"),
                            range: size ? 0.001...2 : 0...1, initial: size ? 0.55 : 0.5, value: binding,
                            keyed: property.keyframes.contains { $0.time == time }, toggle: {
            var p = property
            p.toggleMaskKey(current, at: time)
            update(p)
        }, curve: { mode in
            var p = property
            if let i = p.keyframes.firstIndex(where: { $0.time == time }) {
                p.keyframes[i].interpolation = mode
                update(p)
            }
        })
    }
}

@MainActor
private struct MaskValueRow: View {
    let store: EditorStore
    let title: String
    let range: ClosedRange<Double>
    let initial: Double
    let value: Binding<Double>
    let keyed: Bool
    let toggle: () -> Void
    let curve: (KeyframeInterpolation) -> Void

    var body: some View {
        HStack(spacing: 3) {
            Text(title).foregroundStyle(Studio.secondary).frame(width: 50, alignment: .leading)
            StudioMicroSlider(value: value, in: range, onEditingChanged: store.maskDrag)
                .accessibilityLabel(title)
            StudioScrubField(value: value, range: range, reset: { value.wrappedValue = initial }, editing: store.maskDrag)
            StudioToolButton(title: "切換關鍵幀", icon: keyed ? "diamond.fill" : "diamond", action: toggle)
            Menu {
                Button("線性") { curve(.linear) }
                Button("貝茲") { curve(.bezier) }
                Button("保持") { curve(.hold) }
            } label: { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").frame(width: 24) }
            .disabled(!keyed)
        }
    }
}
