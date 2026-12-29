import Foundation
#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
func speedHaptic() {
    #if canImport(UIKit)
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    #endif
}

@MainActor
struct SpeedNumberField: View {
    let value: Double
    let unit: String
    let commit: (Double) -> Void
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 5) {
            TextField(String(format: "%.3g", value), text: $draft)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 84)
                .onSubmit(apply)
            Text(unit)
            if !draft.isEmpty {
                Button("套用", action: apply)
            }
        }.font(.callout.monospacedDigit())
    }

    private func apply() {
        if let v = Double(draft.replacingOccurrences(of: ",", with: ".")), v.isFinite { commit(v) }
        draft = ""
    }
}

#endif
