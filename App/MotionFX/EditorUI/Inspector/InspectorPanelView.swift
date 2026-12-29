import Foundation
import CurveMath
import EditorCore
import EffectRegistry

#if canImport(SwiftUI)
import SwiftUI

/// 右側／抽屜屬性檢視面板：提供屬性 / 特效 / 曲線 / 超分四分頁、Transform 與動態模糊開關、別名搜尋特效選擇器、依 EffectDescriptor 自動生成參數控制列、雙超分引擎切換與匯出/分享按鈕。
@MainActor
public struct InspectorPanelView: View {
    @Bindable private var store: EditorStore

    @State private var effectSearchQuery: String = ""
    @State private var selectedCategory: EffectCategory?
    @State private var showEffectPicker: Bool = false
    @State private var shareFeedbackMessage: String?

    public init(store: EditorStore) {
        self.store = store
    }

    public var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider().overlay(Color.white.opacity(0.08))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch store.inspectorTab {
                    case .properties:
                        propertiesTabContent
                    case .effects:
                        effectsTabContent
                    case .curves:
                        curvesTabContent
                    case .upscaler:
                        upscalerTabContent
                    }
                }
                .padding(14)
            }

            Divider().overlay(Color.white.opacity(0.08))
            exportActionFooter
        }
        .background(Color(red: 0.09, green: 0.09, blue: 0.11))
        .foregroundStyle(.white)
    }

    // MARK: - 分頁列

    private var tabBar: some View {
        Picker("檢視器分頁", selection: $store.inspectorTab) {
            ForEach(InspectorTab.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - 1. 屬性分頁（Transform + Motion Blur）

    @ViewBuilder
    private var propertiesTabContent: some View {
        if let layer = store.selectedLayer {
            // 圖層摘要卡
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(layer.name)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Text(layer.type.rawValue.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.24), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                Text(String(format: "入點 %.2fs · 出點 %.2fs · 時長 %.2fs",
                            layer.inPoint.seconds,
                            layer.outPoint.seconds,
                            max(0, layer.outPoint.seconds - layer.inPoint.seconds)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // 混合模式與動態模糊
            VStack(spacing: 10) {
                HStack {
                    Text("混合模式")
                        .font(.subheadline)
                    Spacer()
                    Picker("混合模式", selection: Binding(
                        get: { layer.blendMode },
                        set: { newMode in
                            mutateLayer(layer.id, label: "變更混合模式") { $0.blendMode = newMode }
                        }
                    )) {
                        ForEach(BlendMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Toggle(isOn: Binding(
                    get: { layer.isMotionBlurEnabled },
                    set: { store.updateMotionBlur(layerID: layer.id, enabled: $0) }
                )) {
                    Label("動態模糊 (Motion Blur)", systemImage: "wind")
                        .font(.subheadline)
                }
                .tint(.orange)
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // Transform 控制區
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("幾何變換 (Transform)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        store.resetTransform(layerID: layer.id)
                    } label: {
                        Label("重置", systemImage: "arrow.counterclockwise")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.cyan)
                    .accessibilityLabel("重置全部幾何變換")

                    Toggle(isOn: Binding(
                        get: { layer.transform.separateDimensions },
                        set: { store.setSeparateDimensions(layerID: layer.id, enabled: $0) }
                    )) {
                        Text("X/Y 分離")
                            .font(.caption2.weight(.semibold))
                    }
                    .toggleStyle(.button)
                    .controlSize(.mini)
                    .tint(layer.transform.separateDimensions ? .cyan : .gray)
                }

                if layer.transform.separateDimensions {
                    numericSliderRow(
                        label: "位置 X",
                        value: Binding(
                            get: { layer.transform.positionX.staticValue },
                            set: { v in mutateLayer(layer.id, label: "調整位置 X") { $0.transform.positionX.staticValue = v } }
                        ),
                        range: -1500...1500,
                        unit: "px",
                        defaultValue: 0.0
                    )
                    numericSliderRow(
                        label: "位置 Y",
                        value: Binding(
                            get: { layer.transform.positionY.staticValue },
                            set: { v in mutateLayer(layer.id, label: "調整位置 Y") { $0.transform.positionY.staticValue = v } }
                        ),
                        range: -1500...1500,
                        unit: "px",
                        defaultValue: 0.0
                    )
                } else {
                    numericSliderRow(
                        label: "位置 X",
                        value: Binding(
                            get: { layer.transform.position.staticValue.x },
                            set: { v in mutateLayer(layer.id, label: "調整位置") { $0.transform.position.staticValue.x = v } }
                        ),
                        range: -1500...1500,
                        unit: "px",
                        defaultValue: 0.0
                    )
                    numericSliderRow(
                        label: "位置 Y",
                        value: Binding(
                            get: { layer.transform.position.staticValue.y },
                            set: { v in mutateLayer(layer.id, label: "調整位置") { $0.transform.position.staticValue.y = v } }
                        ),
                        range: -1500...1500,
                        unit: "px",
                        defaultValue: 0.0
                    )
                }

                if layer.transform.uniformScaleLocked {
                    HStack(spacing: 6) {
                        numericSliderRow(
                            label: "縮放",
                            value: Binding(
                                get: { layer.transform.scale.staticValue.x },
                                set: { v in
                                    mutateLayer(layer.id, label: "調整縮放") { target in
                                        target.transform.scale.staticValue = Vec2(x: v, y: v)
                                    }
                                }
                            ),
                            range: 0...500,
                            unit: "%",
                            defaultValue: 100.0
                        )
                        Button {
                            mutateLayer(layer.id, label: "解除等比縮放") { $0.transform.uniformScaleLocked = false }
                        } label: {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(.cyan)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("解除等比縮放")
                    }
                } else {
                    HStack {
                        Text("縮放 (非等比)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            mutateLayer(layer.id, label: "鎖定等比縮放") { target in
                                let avg = (target.transform.scale.staticValue.x + target.transform.scale.staticValue.y) * 0.5
                                target.transform.scale.staticValue = Vec2(x: avg, y: avg)
                                target.transform.uniformScaleLocked = true
                            }
                        } label: {
                            Label("鎖定比例", systemImage: "lock.open")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    numericSliderRow(
                        label: "縮放 X",
                        value: Binding(
                            get: { layer.transform.scale.staticValue.x },
                            set: { v in mutateLayer(layer.id, label: "調整縮放 X") { $0.transform.scale.staticValue.x = v } }
                        ),
                        range: 0...500,
                        unit: "%",
                        defaultValue: 100.0
                    )
                    numericSliderRow(
                        label: "縮放 Y",
                        value: Binding(
                            get: { layer.transform.scale.staticValue.y },
                            set: { v in mutateLayer(layer.id, label: "調整縮放 Y") { $0.transform.scale.staticValue.y = v } }
                        ),
                        range: 0...500,
                        unit: "%",
                        defaultValue: 100.0
                    )
                }

                numericSliderRow(
                    label: "旋轉",
                    value: Binding(
                        get: { layer.transform.rotation.staticValue },
                        set: { v in mutateLayer(layer.id, label: "調整旋轉") { $0.transform.rotation.staticValue = v } }
                    ),
                    range: -360...360,
                    unit: "°",
                    defaultValue: 0.0
                )

                numericSliderRow(
                    label: "不透明度",
                    value: Binding(
                        get: { layer.transform.opacity.staticValue },
                        set: { v in mutateLayer(layer.id, label: "調整不透明度") { $0.transform.opacity.staticValue = v } }
                    ),
                    range: 0...100,
                    unit: "%",
                    defaultValue: 100.0
                )

                // 快速對齊與貼合畫布
                HStack(spacing: 6) {
                    Button {
                        store.centerLayerInCanvas(layerID: layer.id)
                    } label: {
                        Label("置中", systemImage: "align.horizontal.center")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        store.fitLayerToCanvas(layerID: layer.id, fill: false)
                    } label: {
                        Label("貼合畫布", systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        store.fitLayerToCanvas(layerID: layer.id, fill: true)
                    } label: {
                        Label("填滿畫布", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption2.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // 翻轉與倒放控制區
            VStack(alignment: .leading, spacing: 10) {
                Text("翻轉與倒放")
                    .font(.subheadline.weight(.semibold))

                HStack(spacing: 8) {
                    Button {
                        store.toggleFlipHorizontal(layerID: layer.id)
                    } label: {
                        Label("水平反轉", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(layer.transform.flipHorizontal ? .cyan : .gray)

                    Button {
                        store.toggleFlipVertical(layerID: layer.id)
                    } label: {
                        Label("垂直反轉", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(layer.transform.flipVertical ? .cyan : .gray)
                }

                if layer.type == .video || layer.type == .audio || layer.type == .precomp {
                    Toggle(isOn: Binding(
                        get: { layer.isReversed },
                        set: { newVal in
                            if newVal != layer.isReversed {
                                store.toggleReverseLayer(layerID: layer.id)
                            }
                        }
                    )) {
                        Label("片段倒放 (Reverse)", systemImage: "backward.fill")
                            .font(.subheadline)
                    }
                    .tint(.purple)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // 素材裁切 (Crop) 控制區
            if layer.type != .audio && layer.type != .null && layer.type != .adjustment {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("素材裁切 (Crop)")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button {
                            store.resetCrop(layerID: layer.id)
                        } label: {
                            Label("重置", systemImage: "arrow.counterclockwise")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(.cyan)
                        .disabled(layer.transform.crop.isZero)
                        .accessibilityLabel("重置素材裁切")
                    }

                    numericSliderRow(
                        label: "上",
                        value: Binding(
                            get: { layer.transform.crop.top * 100.0 },
                            set: { v in
                                mutateLayer(layer.id, label: "調整上邊裁切") { target in
                                    let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                                    target.transform.crop.top = min(clamped, 0.95 - target.transform.crop.bottom)
                                }
                            }
                        ),
                        range: 0...95,
                        unit: "%",
                        defaultValue: 0.0
                    )

                    numericSliderRow(
                        label: "下",
                        value: Binding(
                            get: { layer.transform.crop.bottom * 100.0 },
                            set: { v in
                                mutateLayer(layer.id, label: "調整下邊裁切") { target in
                                    let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                                    target.transform.crop.bottom = min(clamped, 0.95 - target.transform.crop.top)
                                }
                            }
                        ),
                        range: 0...95,
                        unit: "%",
                        defaultValue: 0.0
                    )

                    numericSliderRow(
                        label: "左",
                        value: Binding(
                            get: { layer.transform.crop.left * 100.0 },
                            set: { v in
                                mutateLayer(layer.id, label: "調整左邊裁切") { target in
                                    let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                                    target.transform.crop.left = min(clamped, 0.95 - target.transform.crop.right)
                                }
                            }
                        ),
                        range: 0...95,
                        unit: "%",
                        defaultValue: 0.0
                    )

                    numericSliderRow(
                        label: "右",
                        value: Binding(
                            get: { layer.transform.crop.right * 100.0 },
                            set: { v in
                                mutateLayer(layer.id, label: "調整右邊裁切") { target in
                                    let clamped = (v / 100.0).clamped(to: 0.0...0.95)
                                    target.transform.crop.right = min(clamped, 0.95 - target.transform.crop.left)
                                }
                            }
                        ),
                        range: 0...95,
                        unit: "%",
                        defaultValue: 0.0
                    )
                }
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }

            // 刪除所選素材片段
            Button(role: .destructive) {
                store.deleteLayer(id: layer.id)
            } label: {
                Label("刪除此素材片段", systemImage: "trash.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .tint(.red)
        } else {
            noLayerSelectedCard
        }
    }

    // MARK: - 2. 特效分頁（別名搜尋選擇器 + 動態參數控制列）

    private var filteredDescriptors: [EffectDescriptor] {
        let base = EffectRegistry.shared.search(query: effectSearchQuery)
        guard let category = selectedCategory else { return base }
        return base.filter { $0.category == category }
    }

    @ViewBuilder
    private var effectsTabContent: some View {
        if let layer = store.selectedLayer {
            // 特效搜尋框與新增區
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜尋特效 / 別名 (如 blurmo, glow, 4k)", text: $effectSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .autocorrectionDisabled()
                    if !effectSearchQuery.isEmpty {
                        Button {
                            effectSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: effectSearchQuery) { _, query in
                    if !query.isEmpty { showEffectPicker = true }
                }

                // 分類篩選膠囊
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "全部", category: nil)
                        ForEach(EffectCategory.allCases, id: \.self) { cat in
                            categoryChip(title: categoryLabel(cat), category: cat)
                        }
                    }
                }

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showEffectPicker.toggle()
                    }
                } label: {
                    HStack {
                        Label(showEffectPicker ? "收合特效目錄" : "新增特效...", systemImage: showEffectPicker ? "chevron.up" : "plus.circle.fill")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text("\(filteredDescriptors.count) 項")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                if showEffectPicker || !effectSearchQuery.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        if filteredDescriptors.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(Color.secondary)
                                Text("找不到符合「\(effectSearchQuery)」的特效")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 12)
                        } else {
                            LazyVStack(spacing: 6) {
                                ForEach(filteredDescriptors) { desc in
                                    Button {
                                        store.addEffect(effectID: desc.id)
                                        effectSearchQuery = ""
                                        showEffectPicker = false
                                    } label: {
                                        HStack(spacing: 10) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(desc.displayName)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(Color.white)
                                                    .lineLimit(1)
                                                Text(desc.id)
                                                    .font(.system(size: 10, design: .monospaced))
                                                    .foregroundStyle(Color.secondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                                            Image(systemName: "plus.circle.fill")
                                                .font(.body)
                                                .foregroundStyle(Color.accentColor)
                                                .fixedSize()
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(8)
                    .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
                }
            }

            // 已套用特效堆疊
            VStack(alignment: .leading, spacing: 8) {
                Text("特效堆疊 (\(layer.effects.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                if layer.effects.isEmpty {
                    Text("尚未套用特效，請使用上方搜尋或點擊「新增特效...」")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    ForEach(layer.effects) { effect in
                        effectStackCard(layer: layer, effect: effect)
                    }
                }
            }
        } else {
            noLayerSelectedCard
        }
    }

    private func effectStackCard(layer: Layer, effect: EffectInstance) -> some View {
        let descriptor = EffectRegistry.shared.descriptor(for: effect.effectID)
        let isExpanded = store.selectedEffectID == effect.id || layer.effects.count == 1

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { effect.isEnabled },
                    set: { _ in store.toggleEffectEnabled(layerID: layer.id, effectID: effect.id) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

                VStack(alignment: .leading, spacing: 1) {
                    Text(descriptor?.displayName ?? effect.displayName ?? effect.effectID)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(effect.isEnabled ? Color.white : Color.secondary)
                    if descriptor == nil {
                        Text("未知特效（已保留原參數）")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }
                }

                Spacer()

                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                store.selectedEffectID = (store.selectedEffectID == effect.id) ? nil : effect.id
            }

            if isExpanded, let desc = descriptor {
                Divider().overlay(Color.white.opacity(0.08))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(desc.parameters, id: \.key) { param in
                        parameterControlRow(layer: layer, effect: effect, descriptor: param)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(store.selectedEffectID == effect.id ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func parameterControlRow(
        layer: Layer,
        effect: EffectInstance,
        descriptor: ParameterDescriptor
    ) -> some View {
        let currentValue = effect.parameters[descriptor.key]?.staticValue ?? descriptor.defaultValue

        switch descriptor.type {
        case .float, .angle:
            let minV = descriptor.minValue ?? -100.0
            let maxV = descriptor.maxValue ?? 100.0
            let val = currentValue.doubleValue ?? descriptor.defaultValue.doubleValue ?? 0.0
            numericSliderRow(
                label: descriptor.displayName,
                value: Binding(
                    get: { val.clamped(to: minV...maxV) },
                    set: { newV in
                        store.updateEffectParameter(
                            layerID: layer.id,
                            effectID: effect.id,
                            key: descriptor.key,
                            value: .double(newV)
                        )
                    }
                ),
                range: minV...maxV,
                unit: descriptor.unitLabel ?? "",
                defaultValue: descriptor.defaultValue.doubleValue
            )

        case .bool:
            let boolVal = currentValue.boolValue ?? descriptor.defaultValue.boolValue ?? false
            Toggle(descriptor.displayName, isOn: Binding(
                get: { boolVal },
                set: { newV in
                    store.updateEffectParameter(
                        layerID: layer.id,
                        effectID: effect.id,
                        key: descriptor.key,
                        value: .bool(newV)
                    )
                }
            ))
            .font(.caption)

        case .enumChoice:
            let options = descriptor.enumOptions ?? []
            let currentOption = currentValue.enumValue ?? descriptor.defaultValue.enumValue ?? options.first ?? ""
            HStack {
                Text(descriptor.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker(descriptor.displayName, selection: Binding(
                    get: { currentOption },
                    set: { newV in
                        store.updateEffectParameter(
                            layerID: layer.id,
                            effectID: effect.id,
                            key: descriptor.key,
                            value: .enumIndex(newV)
                        )
                    }
                )) {
                    ForEach(options, id: \.self) { opt in
                        Text(opt).tag(opt)
                    }
                }
                .pickerStyle(.menu)
            }

        case .vec2:
            let vec = currentValue.vec2Value ?? descriptor.defaultValue.vec2Value ?? .zero
            VStack(alignment: .leading, spacing: 4) {
                Text(descriptor.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    compactAxisField(axis: "X", value: Binding(
                        get: { vec.x },
                        set: { nextX in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec2(Vec2(x: nextX, y: vec.y))
                            )
                        }
                    ))
                    compactAxisField(axis: "Y", value: Binding(
                        get: { vec.y },
                        set: { nextY in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec2(Vec2(x: vec.x, y: nextY))
                            )
                        }
                    ))
                }
            }

        case .vec3:
            let vec3: Vec3 = {
                if case .vec3(let v) = currentValue { return v }
                if case .vec3(let v) = descriptor.defaultValue { return v }
                return .zero
            }()
            VStack(alignment: .leading, spacing: 4) {
                Text(descriptor.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    compactAxisField(axis: "R", value: Binding(
                        get: { vec3.x },
                        set: { nextX in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec3(Vec3(x: nextX, y: vec3.y, z: vec3.z))
                            )
                        }
                    ))
                    compactAxisField(axis: "G", value: Binding(
                        get: { vec3.y },
                        set: { nextY in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec3(Vec3(x: vec3.x, y: nextY, z: vec3.z))
                            )
                        }
                    ))
                    compactAxisField(axis: "B", value: Binding(
                        get: { vec3.z },
                        set: { nextZ in
                            store.updateEffectParameter(
                                layerID: layer.id,
                                effectID: effect.id,
                                key: descriptor.key,
                                value: .vec3(Vec3(x: vec3.x, y: vec3.y, z: nextZ))
                            )
                        }
                    ))
                }
            }

        case .color:
            let rgba = currentValue.colorValue ?? descriptor.defaultValue.colorValue ?? .white
            ColorPicker(descriptor.displayName, selection: Binding(
                get: { Color(red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a) },
                set: { newColor in
                    if let comps = newColor.cgColor?.components, comps.count >= 3 {
                        let a = comps.count >= 4 ? Double(comps[3]) : 1.0
                        store.updateEffectParameter(
                            layerID: layer.id,
                            effectID: effect.id,
                            key: descriptor.key,
                            value: .color(RGBA(r: Double(comps[0]), g: Double(comps[1]), b: Double(comps[2]), a: a))
                        )
                    }
                }
            ))
            .font(.caption)

        case .resource:
            let ref: String = {
                if case .resourceRef(let s) = currentValue { return s }
                return ""
            }()
            HStack {
                Text(descriptor.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ref.isEmpty ? "未選擇檔案" : ref)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 3. 曲線分頁

    private var curvesTabContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                store.activeSheet = .graphEditor
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.title2)
                        .foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Value / Speed Graph 編輯器")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("雙手把貝茲微調、Smooth/Broken、48pt 放大鏡")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            Button {
                store.activeSheet = .velocityEditor
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.title2)
                        .foregroundStyle(.mint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("曲線變速 (Speed Ramp / Time Remap)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("節拍吸附、RIFE AI 光流補幀與預烘焙")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)

            // 常用曲線剪貼簿預設
            VStack(alignment: .leading, spacing: 8) {
                Text("快速複製曲線預設")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                let quickPresets: [(String, CubicBezierCurve)] = [
                    ("Linear", .linear),
                    ("EasyEase", .easyEase),
                    ("FastOut", .fastOutSlowIn),
                    ("Expo", .expoOut),
                    ("Overshoot", .overshoot)
                ]
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 8) {
                    ForEach(quickPresets, id: \.0) { name, curve in
                        Button {
                            store.copiedCurve = curve
                        } label: {
                            Text(name)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(store.copiedCurve == curve ? Color.cyan.opacity(0.26) : Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - 4. 超分分頁（AMD FSR 1.0 vs MetalFX）

    private var upscalerTabContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("超解析度引擎")
                    .font(.subheadline.weight(.semibold))

                Picker("超解析度引擎", selection: $store.upscalerConfig.engine) {
                    Text("關閉").tag(UpscalerEngineType.none)
                    Text("AMD FSR 1.0").tag(UpscalerEngineType.amdFSR1)
                    Text("MetalFX Spatial").tag(UpscalerEngineType.metalFXSpatial)
                    Text("MetalFX Temporal").tag(UpscalerEngineType.metalFXTemporal)
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))

                if store.upscalerConfig.engine == .metalFXTemporal {
                    Text("提示：Temporal 為進階選項，動態扭曲/震動強烈時建議切換至 Spatial 或 FSR 1.0。")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // 銳化與目標倍率
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("目標倍率")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("目標倍率", selection: $store.upscalerConfig.targetScale) {
                        Text("1.0x").tag(1.0)
                        Text("1.5x").tag(1.5)
                        Text("2.0x").tag(2.0)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }

                numericSliderRow(
                    label: "RCAS 銳化強度",
                    value: $store.upscalerConfig.rcasSharpness,
                    range: 0.0...1.0,
                    unit: ""
                )

                if store.upscalerConfig.engine == .metalFXSpatial || store.upscalerConfig.engine == .metalFXTemporal {
                    HStack {
                        Text("MetalFX 色彩模式")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("色彩模式", selection: $store.upscalerConfig.metalFXColorMode) {
                            Text("Perceptual").tag("perceptual")
                            Text("Linear").tag("linear")
                        }
                        .pickerStyle(.menu)
                    }
                }

                if store.upscalerConfig.engine == .metalFXTemporal {
                    numericSliderRow(
                        label: "切鏡重置閾值",
                        value: $store.upscalerConfig.sceneResetThreshold,
                        range: 0.0...1.0,
                        unit: ""
                    )
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // 即時分割對比開關
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $store.upscalerConfig.splitCompareEnabled) {
                    Label("即時分割對比 (Before / After)", systemImage: "rectangle.split.2x1")
                        .font(.subheadline)
                }
                .tint(.cyan)

                if store.upscalerConfig.splitCompareEnabled {
                    numericSliderRow(
                        label: "分隔線位置",
                        value: $store.upscalerConfig.splitComparePosition,
                        range: 0.0...1.0,
                        unit: ""
                    )
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            // 預覽解析度
            HStack {
                Text("預覽解析度")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("預覽解析度", selection: $store.previewScale) {
                    Text("Full").tag(1.0)
                    Text("1/2").tag(0.5)
                    Text("1/4").tag(0.25)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - 底部匯出與分享 ZIP 預設列

    private var exportActionFooter: some View {
        VStack(spacing: 8) {
            if store.isExporting {
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: store.exportProgress)
                        .tint(.accentColor)
                    Text(String(format: "正在匯出影片… %.0f%%", store.exportProgress * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let msg = shareFeedbackMessage {
                Text(msg)
                    .font(.caption2)
                    .foregroundStyle(.mint)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Button {
                    store.activeSheet = .export
                } label: {
                    Label("匯出影片", systemImage: "square.and.arrow.up.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    do {
                        let data = try store.exportSelectedLayerPresetZip()
                        shareFeedbackMessage = "已打包預設 (\(data.count) bytes)"
                        store.activeSheet = .sharePresetZip
                    } catch {
                        shareFeedbackMessage = "打包失敗：\(error.localizedDescription)"
                    }
                } label: {
                    Label("分享 ZIP", systemImage: "doc.zipper")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.selectedLayer == nil)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.24))
    }

    // MARK: - 共用元件與輔助方法

    private var noLayerSelectedCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.dashed")
                .font(.title)
                .foregroundStyle(.secondary)
            Text("請先在時間軸選取一個圖層")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private func numericSliderRow(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        unit: String,
        defaultValue: Double? = nil,
        onReset: (() -> Void)? = nil
    ) -> some View {
        let isModified: Bool = {
            guard let def = defaultValue else { return false }
            return abs(value.wrappedValue - def) > 1e-3
        }()
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: unit.isEmpty ? "%.2f" : "%.1f%@", value.wrappedValue, unit))
                    .font(.caption.monospacedDigit())
                if let def = defaultValue {
                    Button {
                        if let onReset {
                            onReset()
                        } else {
                            value.wrappedValue = def
                        }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isModified ? Color.cyan : Color.white.opacity(0.22))
                    }
                    .buttonStyle(.plain)
                    .disabled(!isModified)
                    .accessibilityLabel("重置 \(label)")
                }
            }
            Slider(value: value, in: range)
                .controlSize(.mini)
        }
    }

    private func compactAxisField(axis: String, value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(axis)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            TextField(axis, value: value, format: .number.precision(.fractionLength(2)))
                .font(.system(size: 11, design: .monospaced))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func categoryChip(title: String, category: EffectCategory?) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(isSelected ? Color.accentColor.opacity(0.30) : Color.white.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func categoryLabel(_ category: EffectCategory) -> String {
        switch category {
        case .distort: return "扭曲"
        case .blur: return "模糊銳化"
        case .color: return "調色"
        case .stylize: return "風格化"
        case .generate: return "生成"
        case .keying: return "去背"
        case .upscale: return "超分"
        case .time: return "時間補幀"
        }
    }

    private func mutateLayer(_ layerID: UUID, label: String, _ update: (inout Layer) -> Void) {
        store.document.mutate(label: label) { proj in
            guard let cIdx = proj.compositions.firstIndex(where: { $0.id == proj.activeCompositionID }),
                  let lIdx = proj.compositions[cIdx].layers.firstIndex(where: { $0.id == layerID }) else { return }
            update(&proj.compositions[cIdx].layers[lIdx])
        }
        store.document = store.document
    }
}
#endif
