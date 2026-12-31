#if canImport(SwiftUI)
import SwiftUI
import CurveMath
import EditorCore

/// Keep the same editor and viewport alive when the window changes orientation.
@MainActor
struct GraphWorkspace: View {
    let store: EditorStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(store.activeSheet == .velocityEditor ? "曲線變速" : "曲線編輯器").font(.headline)
                Spacer()
                Button { store.undo() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 32, height: 38)
                }
                .disabled(!store.canUndo)
                .accessibilityLabel("復原")
                .keyboardShortcut("z", modifiers: .command)
                Button { store.redo() } label: {
                    Image(systemName: "arrow.uturn.forward").frame(width: 32, height: 38)
                }
                .disabled(!store.canRedo)
                .accessibilityLabel("重做")
                .keyboardShortcut("z", modifiers: [.command, .shift])
                Button("完成") { store.activeSheet = nil }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            Divider()
            GeometryReader { geo in
                let wide = geo.size.width >= 800 || geo.size.width > geo.size.height * 1.4
                let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    GraphPreview(store: store)
                        .frame(width: wide ? geo.size.width * 0.44 : nil,
                               height: wide ? nil : min(380, geo.size.height * 0.32))
                    if store.activeSheet == .velocityEditor {
                        VelocityEditorView(store: store)
                    } else {
                        GraphEditorView(store: store)
                    }
                }
            }
        }
        .background(Studio.base)
        .onAppear {
            store.pause()
            let range = store.graphPreviewRange
            if !range.contains(store.playheadTime.seconds) {
                store.seek(to: .fromSeconds(range.lowerBound))
            }
        }
        .onChange(of: store.graphPreviewRange) { _, range in
            if !range.contains(store.playheadTime.seconds) {
                store.seek(to: .fromSeconds(store.playheadTime.seconds.clamped(to: range)))
            }
        }
        .onDisappear { store.pause() }
    }
}

@MainActor
private struct GraphPreview: View {
    let store: EditorStore

    private var previewTimecode: String {
        let range = store.graphPreviewRange
        let elapsed = store.playheadTime.seconds.clamped(to: range) - range.lowerBound
        let duration = store.activeSheet == .velocityEditor
            ? (store.selectedLayer?.outputSpan ?? range.upperBound) : range.upperBound
        return EditorStore.formatTimecode(.fromSeconds(elapsed)) + " / " + EditorStore.formatTimecode(.fromSeconds(duration))
    }

    var body: some View {
        VStack(spacing: 0) {
            MetalCanvasView(store: store, previewOnly: true)
                .allowsHitTesting(false)
            GraphScrubber(store: store)
            HStack(spacing: 8) {
                Button { store.stepGraphPreview(-1) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonRepeatBehavior(.enabled)
                .accessibilityLabel("上一格")
                .accessibilityHint("長按連續逐格移動")
                Button { store.togglePlay() } label: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 36, height: 36)
                        .background(Studio.accent.opacity(0.2), in: Circle())
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(store.isPlaying ? "暫停" : "播放")
                Button { store.stepGraphPreview(1) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonRepeatBehavior(.enabled)
                .accessibilityLabel("下一格")
                .accessibilityHint("長按連續逐格移動")
                Text(previewTimecode)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Studio.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .frame(height: 44)
        }
    }
}

@MainActor
private struct GraphScrubber: View {
    let store: EditorStore

    var body: some View {
        let range = store.graphPreviewRange
        let span = range.upperBound - range.lowerBound
        let elapsed = store.playheadTime.seconds.clamped(to: range) - range.lowerBound
        let progress = span > 0 ? elapsed / span : 0
        GeometryReader { geo in
            let width = max(1, geo.size.width - 20)
            Canvas { context, size in
                let x = 10 + width * CGFloat(progress)
                let y = size.height * 0.63
                let count = max(10, Int(width / 48) * 5)
                var ticks = Path()
                for i in 0...count {
                    let px = 10 + width * CGFloat(i) / CGFloat(count)
                    ticks.move(to: CGPoint(x: px, y: y - 7))
                    ticks.addLine(to: CGPoint(x: px, y: y - (i.isMultiple(of: 5) ? 17 : 11)))
                }
                context.stroke(ticks, with: .color(Studio.secondary.opacity(0.65)), lineWidth: 1)
                context.fill(Path(roundedRect: CGRect(x: 10, y: y - 2, width: width, height: 4), cornerRadius: 2),
                             with: .color(.white.opacity(0.22)))
                context.fill(Path(roundedRect: CGRect(x: 10, y: y - 2, width: x - 10, height: 4), cornerRadius: 2),
                             with: .color(Studio.accent))
                context.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                store.pause()
                let fraction = Double((event.location.x - 10) / width).clamped(to: 0...1)
                store.seek(to: .fromSeconds(range.lowerBound + fraction * span))
            })
        }
        .frame(height: 44)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("預覽時間軸")
        .accessibilityValue(EditorStore.formatTimecode(.fromSeconds(elapsed)))
        .accessibilityAdjustableAction { direction in
            store.stepGraphPreview(direction == .increment ? 1 : -1)
        }
    }
}
#endif
