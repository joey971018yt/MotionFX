import SwiftUI
import UniformTypeIdentifiers
import EditorCore
import CurveMath

@MainActor
struct TextLayerInspector: View {
    let store: EditorStore
    let layer: Layer
    @State private var editing = false

    var body: some View {
        if case let .text(content, _, _, _) = layer.payload {
            Button {
                store.pause()
                editing = true
            } label: {
                HStack {
                    Image(systemName: "textformat")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("編輯文字與字體").font(.subheadline.bold())
                        Text(content).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .padding(10)
                .background(Studio.control, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
            }
            .buttonStyle(.plain)
            .disabled(layer.isLocked)
            .sheet(isPresented: $editing) { TextLayerEditor(store: store, layer: layer) }
        }
    }
}

@MainActor
struct TextLayerEditor: View {
    let store: EditorStore
    private let layerID: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment
    @State private var content = ""
    @State private var fontName = "NotoSansTC"
    @State private var size: Double
    @State private var color = RGBA.white
    @State private var style = TextLayerStyle(placement: .bottom, outlined: true)
    @State private var choosingFile = false
    @State private var importing = false
    @State private var failure: String?

    init(store: EditorStore, layer: Layer? = nil) {
        self.store = store
        layerID = layer?.id
        if let layer, case let .text(text, name, pixels, rgba) = layer.payload {
            _content = State(initialValue: text)
            _fontName = State(initialValue: name)
            _size = State(initialValue: pixels)
            _color = State(initialValue: rgba)
            _style = State(initialValue: layer.textStyle ?? .init())
        } else {
            let comp = store.activeComposition
            _size = State(initialValue: max(12, (Double(min(comp.width, comp.height)) * 0.06).rounded()))
        }
    }

    private var fonts: [AssetReference] { store.project.assets.filter { $0.kind == .font } }
    private var fontURL: URL? { style.fontAssetID.flatMap { store.resolvedAssetURL(for: $0) } }
    private var title: String {
        if let id = style.fontAssetID {
            return fonts.first { $0.id == id }?.originalFilename ?? "字體遺失"
        }
        switch fontName {
        case "NotoSansTC": return "Noto Sans TC · 黑體"
        case "NotoSerifTC": return "Noto Serif TC · 明體"
        case "PingFangTC-Semibold": return "蘋方繁體"
        default: return fontName
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SubtitlePreview(text: content, fontName: fontName, fontURL: fontURL, size: size,
                                    color: color, style: style, width: store.activeComposition.width,
                                    height: store.activeComposition.height)
                    TextField("輸入字幕，可換行", text: $content, axis: .vertical)
                        .lineLimit(2...6)
                } footer: {
                    Text(layerID == nil ? "從播放頭加入，預設 3 秒，最長至合成終點。可在時間軸拖曳片段兩端調整。"
                                        : "此處預覽文字排版。套用後可在畫布查看圖層特效。")
                }
                fontSection
                Section("樣式") {
                    HStack {
                        Text("字級")
                        Slider(value: Binding(get: { sqrt(min(800, max(4, size))) },
                                              set: { size = ($0 * $0).rounded() }), in: 2...sqrt(800.0))
                        StudioScrubField(value: $size, range: 4...800, unit: " px", editing: { _ in })
                    }
                    ColorPicker("文字顏色", selection: Binding(
                        get: { Color(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: color.a) },
                        set: {
                            let c = $0.resolve(in: environment)
                            color = RGBA(r: Double(c.red), g: Double(c.green), b: Double(c.blue), a: Double(c.opacity))
                        }))
                    Toggle("黑色描邊", isOn: $style.outlined)
                    Picker("位置", selection: $style.placement) {
                        Text("上方").tag(TextLayerStyle.Placement.top)
                        Text("中央").tag(TextLayerStyle.Placement.center)
                        Text("下方").tag(TextLayerStyle.Placement.bottom)
                    }.pickerStyle(.segmented)
                }
            }
            .navigationTitle(layerID == nil ? "新增文字" : "編輯文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(importing) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(layerID == nil ? "加入" : "套用") {
                        store.saveTextLayer(id: layerID, content: content, fontName: fontName,
                                            fontSize: size, color: color, style: style)
                        dismiss()
                    }
                    .disabled(importing || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(importing)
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

    private func select(_ name: String, id: UUID? = nil) {
        fontName = name
        style.fontAssetID = id
    }

    private var fontSection: some View {
        Section {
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
                }
            }
            Button {
                choosingFile = true
            } label: {
                Label(importing ? "正在匯入…" : "匯入字體檔案", systemImage: "plus.circle")
            }.disabled(importing)
            if style.fontAssetID != nil && !(fontURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) {
                Text("找不到原字體，請重新匯入或選擇內建字體。").foregroundStyle(.orange)
            }
        } footer: {
            Text("支援 TTF、OTF。匯入後會保存在此專案，請確認擁有使用授權。")
        }
    }
}

private struct SubtitlePreview: View {
    let text: String
    let fontName: String
    let fontURL: URL?
    let size: Double
    let color: RGBA
    let style: TextLayerStyle
    let width: Int
    let height: Int

    var body: some View {
        let scale = min(1, 720 / Double(max(1, width)), 440 / Double(max(1, height)))
        let bitmap = try? LayerTextureGenerator.textBitmap(
            content: text.isEmpty ? "字幕預覽" : text, fontName: fontName, fontSize: size * scale, color: color,
            width: max(1, Int(Double(width) * scale)), height: max(1, Int(Double(height) * scale)),
            style: style, fontURL: fontURL)
        ZStack {
            LinearGradient(colors: [Color(white: 0.12), Color(white: 0.38)], startPoint: .top, endPoint: .bottom)
            if let image = bitmap?.makeImage() {
                Image(decorative: image, scale: 1).resizable()
            }
        }
        .aspectRatio(CGFloat(width) / CGFloat(max(1, height)), contentMode: .fit)
        .frame(maxHeight: 190)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .frame(maxWidth: .infinity)
    }
}
