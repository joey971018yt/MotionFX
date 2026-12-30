import SwiftUI

@MainActor
struct StudioMicroSlider: View {
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let onEditingChanged: (Bool) -> Void
    @State private var dragging = false

    init(value: Binding<Double>, in range: ClosedRange<Double>, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.value = value
        self.range = range
        self.onEditingChanged = onEditingChanged
    }

    private var span: Double { range.upperBound - range.lowerBound }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - 8)
            let t = min(1, max(0, (value.wrappedValue - range.lowerBound) / max(span, 1e-12)))
            ZStack(alignment: .leading) {
                Rectangle().fill(Studio.strong).frame(height: 1.5)
                Rectangle().fill(Studio.accent).frame(width: w * t, height: 1.5)
                ForEach(0..<5) { index in
                    Rectangle().fill(Studio.secondary).frame(width: 1, height: index == 2 ? 7 : 4)
                        .offset(x: w * CGFloat(index) / 4)
                }
                RoundedRectangle(cornerRadius: 2).fill(Studio.primary)
                    .frame(width: 6, height: 14).offset(x: w * t - 3)
            }
            .padding(.horizontal, 4).frame(height: 28).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                if !dragging { dragging = true; onEditingChanged(true) }
                let fraction = min(1, max(0, (event.location.x - 4) / w))
                value.wrappedValue = range.lowerBound + Double(fraction) * span
            }.onEnded { _ in finish() })
        }
        .frame(height: 28).onDisappear { finish() }
        .accessibilityElement().accessibilityValue(String(format: "%.2f", value.wrappedValue))
        .accessibilityAdjustableAction { direction in
            onEditingChanged(true)
            let next = value.wrappedValue + (direction == .increment ? 1 : -1) * span / 100
            value.wrappedValue = min(range.upperBound, max(range.lowerBound, next))
            onEditingChanged(false)
        }
    }

    private func finish() {
        if dragging { dragging = false; onEditingChanged(false) }
    }
}
