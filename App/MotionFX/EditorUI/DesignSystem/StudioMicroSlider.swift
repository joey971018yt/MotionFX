import SwiftUI
import EffectRegistry

extension EnvironmentValues {
    @Entry var preciseEffectDrag = false
}

@MainActor
struct StudioMicroSlider: View {
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let onEditingChanged: (Bool) -> Void
    @Environment(\.preciseEffectDrag) private var precise
    @State private var origin: Double?

    init(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.value = value
        self.range = range
        self.onEditingChanged = onEditingChanged
    }

    private var scale: EffectSliderScale? { precise ? EffectSliderScale(range) : nil }
    private var span: Double { range.upperBound - range.lowerBound }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 8)
            let mapping = scale
            let t = mapping?.position(of: value.wrappedValue)
                ?? min(1, max(0, (value.wrappedValue - range.lowerBound) / max(span, 1e-12)))
            let ticks = mapping?.tickPositions ?? [0, 0.25, 0.5, 0.75, 1]
            ZStack(alignment: .leading) {
                Rectangle().fill(Studio.strong).frame(height: 1.5)
                Rectangle().fill(Studio.accent).frame(width: w * t, height: 1.5)
                ForEach(ticks, id: \.self) { tick in
                    Rectangle().fill(Studio.secondary).frame(width: 1, height: tick == 0.5 ? 7 : 4)
                        .offset(x: w * tick)
                }
                RoundedRectangle(cornerRadius: 2).fill(Studio.primary)
                    .frame(width: 6, height: 14).offset(x: w * t - 3)
            }
            .padding(.horizontal, 4).frame(height: 28).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: precise ? 3 : 0).onChanged { event in
                let dx = Double(event.translation.width)
                if origin == nil {
                    if precise && abs(event.translation.height) > abs(event.translation.width) { return }
                    origin = value.wrappedValue
                    onEditingChanged(true)
                }
                if let mapping, let origin {
                    value.wrappedValue = mapping.adjusted(origin, by: dx / Double(w))
                } else {
                    let fraction = min(1, max(0, (event.location.x - 4) / w))
                    value.wrappedValue = range.lowerBound + Double(fraction) * span
                }
            }.onEnded { _ in finish() })
        }
        .frame(height: 28).onDisappear { finish() }
        .accessibilityElement().accessibilityValue(String(format: "%.2f", value.wrappedValue))
        .accessibilityAdjustableAction { direction in
            onEditingChanged(true)
            let fraction = direction == .increment ? 0.01 : -0.01
            let current = value.wrappedValue
            value.wrappedValue = scale?.adjusted(current, by: fraction)
                ?? min(range.upperBound, max(range.lowerBound, current + fraction * span))
            onEditingChanged(false)
        }
    }

    private func finish() {
        if origin != nil { origin = nil; onEditingChanged(false) }
    }
}
