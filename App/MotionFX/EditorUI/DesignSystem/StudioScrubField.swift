import SwiftUI
import EffectRegistry

@MainActor
struct StudioScrubField: View {
    let value: Binding<Double>
    let range: ClosedRange<Double>
    var unit = ""
    var reset: (() -> Void)?
    let editing: (Bool) -> Void

    @Environment(\.preciseEffectDrag) private var precise
    @State private var origin: Double?
    @State private var typing = false
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 2) {
            Text(String(format: precise && range.upperBound - range.lowerBound <= 10 ? "%.3f" : "%.2f", value.wrappedValue) + unit)
                .font(Studio.number).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(Studio.primary).frame(minWidth: 48, minHeight: 28)
                .background(Studio.control, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
                .gesture(DragGesture(minimumDistance: 4).onChanged { event in
                    if origin == nil { origin = value.wrappedValue; editing(true) }
                    guard let origin else { return }
                    let dx = Double(event.translation.width)
                    if precise {
                        set(EffectSliderScale(range).adjusted(origin, by: dx / 600))
                    } else {
                        set(origin + dx * (range.upperBound - range.lowerBound) / 600)
                    }
                }.onEnded { _ in finish() })
                .onTapGesture { draft = String(value.wrappedValue); typing = true }
                .onDisappear { finish() }
            if let reset {
                StudioToolButton(title: "重置", icon: "arrow.counterclockwise", action: reset)
            }
        }.alert("輸入數值", isPresented: $typing) {
            TextField("數值", text: $draft)
            Button("取消", role: .cancel) {}
            Button("套用") {
                if let number = Double(draft.replacingOccurrences(of: ",", with: ".")), number.isFinite {
                    editing(true); set(number); editing(false)
                }
            }
        }
    }

    private func set(_ number: Double) {
        value.wrappedValue = min(range.upperBound, max(range.lowerBound, number))
    }

    private func finish() {
        if origin != nil { origin = nil; editing(false) }
    }
}
