import SwiftUI
import UniformTypeIdentifiers
import EditorCore
import CurveMath

@MainActor
struct TextLayerInspector: View {
    let store: EditorStore
    let layer: Layer
    @Environment(\.self) private var environment
    @State private var expanded = true
    @State private var choosingFile = false
    @State private var importing = false
    @State private var failure: String?
    @FocusState private var typing: Bool

    // Read the current layer on each edit so a delayed picker callback cannot
    // replace newer text, keyframes or effects with an old view snapshot.
    private func binding<T>(_ path: WritableKeyPath<TextLayerValues, T>, _ values: TextLayerValues) -> Binding<T> {
        Binding(get: { values[keyPath: path] },
                set: { next in store.editTextLayer(id: layer.id) { $0[keyPath: path] = next } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSectionHeader(title: "文字", expanded: $expanded)
            if expanded, let values = TextLayerValues(layer) {
                TextField("輸入字幕，可換行", text: binding(\.content, values), axis: .vertical)
                    .lineLimit(2...6)
                    .font(.body)
                    .focused($typing)
                    .padding(9)
                    .background(Studio.control, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                    .overlay(RoundedRectangle(cornerRadius: Studio.radiusControl)
                        .stroke(typing ? Studio.accent : Studio.subtle))
                fontControls(values)
                sizeControls(values)
                HStack(spacing: 10) {
                    ColorPicker("顏色", selection: Binding(
                        get: { Color(.sRGB, red: values.color.r, green: values.color.g,
                                     blue: values.color.b, opacity: values.color.a) },
                        set: { next in
                            let c = next.resolve(in: environment)
                            store.editTextLayer(id: layer.id) {
                                $0.color = RGBA(r: Double(c.red), g: Double(c.green),
                                                b: Double(c.blue), a: Double(c.opacity))
                            }
                        }))
                    Divider().frame(height: 20)
                    Toggle("黑色描邊", isOn: binding(\.style.outlined, values))
                }
                HStack {
                    Text("對齊")
                    Picker("對齊", selection: binding(\.style.alignment, values)) {
                        Image(systemName: "text.alignleft").accessibilityLabel("靠左").tag(TextLayerStyle.Alignment.left)
                        Image(systemName: "text.aligncenter").accessibilityLabel("置中").tag(TextLayerStyle.Alignment.center)
                        Image(systemName: "text.alignright").accessibilityLabel("靠右").tag(TextLayerStyle.Alignment.right)
                    }.pickerStyle(.segmented)
                }
                HStack {
                    Text("位置")
                    Picker("位置", selection: binding(\.style.placement, values)) {
                        Text("上方").tag(TextLayerStyle.Placement.top)
                        Text("中央").tag(TextLayerStyle.Placement.center)
                        Text("下方").tag(TextLayerStyle.Placement.bottom)
                    }.pickerStyle(.segmented)
                }
            }
        }
        .font(Studio.label)
        .controlSize(.small)
        .disabled(layer.isLocked)
        .onChange(of: typing) { _, focused in
            if focused {
                store.pause()
                store.editingTextLayerID = layer.id
            } else { clearFocus() }
        }
        .onDisappear { clearFocus() }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.font]) { result in
            switch result {
            case .failure(let error): failure = error.localizedDescription
            case .success(let url):
                importing = true
                Task { @MainActor in
                    defer { importing = false }
                    do {
                        let asset = try await store.importProjectFont(from: url)
                        select(asset.originalFilename, id: asset.id)
                    } catch { failure = error.localizedDescription }
                }
            }
        }
        .alert("無法匯入字體", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("確定", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func clearFocus() {
        if store.editingTextLayerID == layer.id { store.editingTextLayerID = nil }
    }

    private func sizeControls(_ values: TextLayerValues) -> some View {
        HStack(spacing: 8) {
            Text("字級")
            StudioMicroSlider(value: Binding(
                get: { sqrt(min(800, max(4, values.size))) },
                set: { next in store.editTextLayer(id: layer.id) { $0.size = (next * next).rounded() } }
            ), in: 2...sqrt(800.0)) { active in
                if active {
                    typing = false
                    store.beginTransformSliderEdit(label: "調整字級")
                } else { store.endTransformSliderEdit() }
            }
            .accessibilityLabel("字級")
            TextField("字級", value: binding(\.size, values), format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(Studio.number)
                .frame(width: 54)
                .padding(5)
                .background(Studio.control, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            Text("px").foregroundStyle(.secondary)
        }
    }

    private func select(_ name: String, id: UUID? = nil) {
        store.editTextLayer(id: layer.id) {
            $0.fontName = name
            $0.style.fontAssetID = id
        }
    }

    private func fontControls(_ values: TextLayerValues) -> some View {
        let fonts = store.project.assets.filter { $0.kind == .font }
        let id = values.style.fontAssetID
        let title = fonts.first { $0.id == id }?.originalFilename
            ?? ["NotoSansTC": "Noto Sans TC · 黑體", "NotoSerifTC": "Noto Serif TC · 明體",
                "PingFangTC-Semibold": "蘋方繁體"][values.fontName] ?? values.fontName
        return VStack(alignment: .leading, spacing: 6) {
            Menu {
                Button("Noto Sans TC · 黑體") { select("NotoSansTC") }
                Button("Noto Serif TC · 明體") { select("NotoSerifTC") }
                Button("蘋方繁體（系統）") { select("PingFangTC-Semibold") }
                if !fonts.isEmpty {
                    Section("專案字體") {
                        ForEach(fonts) { asset in
                            Button(asset.originalFilename) { select(asset.originalFilename, id: asset.id) }
                        }
                    }
                }
            } label: {
                HStack {
                    Text("字體").foregroundStyle(.primary)
                    Spacer()
                    Text(title).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }.frame(minHeight: 28)
            }
            Button {
                typing = false
                choosingFile = true
            } label: {
                Label(importing ? "正在匯入…" : "匯入字體（TTF、OTF）", systemImage: "plus.circle")
                    .frame(minHeight: 28)
            }.disabled(importing)
            if let id, store.resolvedAssetURL(for: id).map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
                Text("找不到原字體，請重新匯入或選擇內建字體。").foregroundStyle(.orange)
            }
        }
    }
}
