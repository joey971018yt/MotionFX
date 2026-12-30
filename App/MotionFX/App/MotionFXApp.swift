import Foundation

#if canImport(SwiftUI)
import SwiftUI

#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

@main
public struct MotionFXApp: App {
    @State private var store = EditorStore()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            rootContainer
                .preferredColorScheme(.dark)
                .tint(Studio.accent)
                .onOpenURL { url in
                    store.stageZipImport(url: url)
                    // 若已在編輯器內收到外部 ZIP，回到大廳以統一呈現驗證確認卡片
                    if store.isEditorPresented {
                        store.pause()
                        store.isEditorPresented = false
                    }
                }
        }
    }

    @ViewBuilder
    private var rootContainer: some View {
        #if canImport(UIKit)
        WindowControlsInsetProvider(extraPadding: 12) {
            appRootContent
        }
        #else
        appRootContent
        #endif
    }

    @ViewBuilder
    private var appRootContent: some View {
        if store.isEditorPresented {
            EditorWorkspaceView(store: store)
        } else {
            ProjectLobbyView(store: store)
        }
    }
}
#endif
