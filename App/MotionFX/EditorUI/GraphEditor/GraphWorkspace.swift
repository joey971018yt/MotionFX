#if canImport(SwiftUI)
import SwiftUI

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
        .background(Color(red: 0.06, green: 0.065, blue: 0.085))
        .onAppear { store.pause() }
        .onDisappear { store.pause() }
    }
}

@MainActor
private struct GraphPreview: View {
    let store: EditorStore

    var body: some View {
        VStack(spacing: 0) {
            MetalCanvasView(store: store, previewOnly: true)
                .allowsHitTesting(false)
            HStack(spacing: 8) {
                Button { store.pause(); store.skipFrames(-1) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 32, height: 38)
                }
                .accessibilityLabel("上一格")
                Button { store.togglePlay() } label: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 36, height: 36)
                        .background(Color.cyan.opacity(0.2), in: Circle())
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(store.isPlaying ? "暫停" : "播放")
                Button { store.pause(); store.skipFrames(1) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 32, height: 38)
                }
                .accessibilityLabel("下一格")
                Text(store.currentTimecodeFormatted)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.cyan)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .frame(height: 44)
        }
    }
}
#endif
