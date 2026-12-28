import Foundation

#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

private struct WindowControlsLeadingInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

public extension EnvironmentValues {
    /// iPadOS 26 視窗模式左上角類 Mac 紅綠燈（RTL 為右上角）所佔用的水平寬度 + 安全間距。
    /// 在 iPhone 或 iPad 全螢幕無紅綠燈時自動為 0。
    var windowControlsLeadingInset: CGFloat {
        get { self[WindowControlsLeadingInsetKey.self] }
        set { self[WindowControlsLeadingInsetKey.self] = newValue }
    }
}

/// 透過 UIKit iOS 26 角落適配 layoutGuide 偵測紅綠燈按鈕實際佔位寬度。
private final class WindowControlsProbeView: UIView {
    var onInsetChanged: ((CGFloat) -> Void)?
    private var lastReported: CGFloat = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        reportCurrentInset()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        reportCurrentInset()
    }

    override func layoutMarginsDidChange() {
        super.layoutMarginsDidChange()
        reportCurrentInset()
    }

    private func reportCurrentInset() {
        let inset: CGFloat
        if #available(iOS 26.0, *) {
            // 對比已避開視窗角落控制項的 margin 與未適配 margin 的 leading 差值。
            // iPhone 全螢幕時兩者差值為 0，不會誤推 iPhone 頂部列。
            let adaptedGuide = layoutGuide(for: .margins(cornerAdaptation: .horizontal))
            let baseGuide = layoutGuide(for: .margins())
            let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
            let rawDelta: CGFloat
            if isRTL {
                rawDelta = baseGuide.layoutFrame.maxX - adaptedGuide.layoutFrame.maxX
            } else {
                rawDelta = adaptedGuide.layoutFrame.minX - baseGuide.layoutFrame.minX
            }
            inset = max(0, rawDelta)
        } else {
            inset = 0
        }

        if abs(inset - lastReported) > 0.5 {
            lastReported = inset
            onInsetChanged?(inset)
        }
    }
}

private struct WindowControlsProbeRepresentable: UIViewRepresentable {
    @Binding var leadingInset: CGFloat

    func makeUIView(context: Context) -> WindowControlsProbeView {
        let view = WindowControlsProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onInsetChanged = { newInset in
            DispatchQueue.main.async {
                if abs(leadingInset - newInset) > 0.5 {
                    leadingInset = newInset
                }
            }
        }
        return view
    }

    func updateUIView(_ uiView: WindowControlsProbeView, context: Context) {}
}

public struct WindowControlsInsetProvider<Content: View>: View {
    private let extraPadding: CGFloat
    private let content: Content
    @State private var rawLeadingInset: CGFloat = 0

    public init(extraPadding: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.extraPadding = extraPadding
        self.content = content()
    }

    public var body: some View {
        let effectiveInset = rawLeadingInset > 0 ? rawLeadingInset + extraPadding : 0
        content
            .background(
                WindowControlsProbeRepresentable(leadingInset: $rawLeadingInset)
                    .allowsHitTesting(false)
            )
            .environment(\.windowControlsLeadingInset, effectiveInset)
    }
}

public extension View {
    /// 套用至自訂頂部 Liquid Glass 工具列，確保按鈕不被 iPadOS 26 紅綠燈按鈕遮擋。
    func avoidsSystemWindowControls(extraPadding: CGFloat = 12) -> some View {
        WindowControlsInsetProvider(extraPadding: extraPadding) {
            self
        }
    }
}
#endif
