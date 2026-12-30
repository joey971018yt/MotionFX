import Foundation
import EditorCore

#if canImport(SwiftUI)
import SwiftUI

/// 可重用的畫布像素尺寸與比例編輯區塊：支援任意像素寬高、任意比例輸入、比例鎖定、寬高互換、常用比例與短邊解析度縮放。
public struct CanvasSizeEditorSection: View {
    @Binding private var width: Int
    @Binding private var height: Int
    @Binding private var aspectLocked: Bool

    @State private var widthText: String = ""
    @State private var heightText: String = ""
    @State private var customRatioWText: String = ""
    @State private var customRatioHText: String = ""
    @State private var lockedRatio: Double = 9.0 / 16.0
    @State private var isSyncingFields: Bool = false

    private static let qualityPresets: [(label: String, shortEdge: Int)] = [
        ("720p", 720),
        ("1080p", 1080),
        ("2K", 1440),
        ("4K", 2160)
    ]

    public init(
        width: Binding<Int>,
        height: Binding<Int>,
        aspectLocked: Binding<Bool>
    ) {
        self._width = width
        self._height = height
        self._aspectLocked = aspectLocked
        let w = width.wrappedValue
        let h = height.wrappedValue
        let label = CanvasAspectRatio.displayRatioLabel(width: w, height: h)
        let parts = label.split(separator: ":")
        let rw = parts.count == 2 ? String(parts[0]) : "\(w)"
        let rh = parts.count == 2 ? String(parts[1]) : "\(h)"
        self._widthText = State(initialValue: "\(w)")
        self._heightText = State(initialValue: "\(h)")
        self._customRatioWText = State(initialValue: rw)
        self._customRatioHText = State(initialValue: rh)
        self._lockedRatio = State(initialValue: Double(Swift.max(w, 1)) / Double(Swift.max(h, 1)))
    }

    private var currentRatioLabel: String {
        CanvasAspectRatio.displayRatioLabel(width: width, height: height)
    }

    private var currentNumericRatio: Double {
        Double(Swift.max(width, 1)) / Double(Swift.max(height, 1))
    }

    public var body: some View {
        Group {
            Section("畫布尺寸與比例") {
                previewHeaderRow
                widthControlRow
                heightControlRow
                aspectLockRow

                Text("編碼相容範圍 \(CanvasDimensionLimits.minDimension)–\(CanvasDimensionLimits.maxDimension) px，套用時自動對齊偶數像素。")
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
            }

            Section("比例與解析度快捷") {
                customRatioRow
                commonRatioChips
                shortEdgeQualityChips
            }
        }
        .onChange(of: width) { _, _ in
            if !aspectLocked {
                lockedRatio = currentNumericRatio
            }
            syncTextFieldsFromBindings(includeRatio: false)
        }
        .onChange(of: height) { _, _ in
            if !aspectLocked {
                lockedRatio = currentNumericRatio
            }
            syncTextFieldsFromBindings(includeRatio: false)
        }
        .onChange(of: aspectLocked) { _, isLocked in
            if isLocked {
                lockedRatio = currentNumericRatio
            }
        }
    }

    // MARK: - Live Proportional Preview

    private var previewHeaderRow: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: Studio.radiusPanel, style: .continuous)
                    .fill(Color.black.opacity(0.32))
                    .frame(width: 112, height: 112)

                let box = previewBoxSize(in: CGSize(width: 92, height: 92))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Studio.accent.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(Studio.accent.opacity(0.85), lineWidth: 1.5)
                    )
                    .frame(width: box.width, height: box.height)
                    .overlay {
                        Text(currentRatioLabel)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Studio.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 3)
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("\(width) × \(height) px")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Color.primary)

                Text("目前比例：\(currentRatioLabel)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.secondary)

                Button {
                    swapWidthAndHeight()
                } label: {
                    Label("互換寬高", systemImage: "arrow.left.arrow.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Pixel Width / Height Controls

    private var widthControlRow: some View {
        HStack(spacing: 10) {
            Text("寬度 (px)")
                .font(.subheadline)
            Spacer(minLength: 8)
            TextField("寬度", text: $widthText)
                .multilineTextAlignment(.trailing)
                .font(.subheadline.monospacedDigit())
                .frame(width: 78)
                .textFieldStyle(.roundedBorder)
                #if canImport(UIKit)
                .keyboardType(.numberPad)
                #endif
                .onSubmit {
                    commitWidthText()
                }
                .onChange(of: widthText) { _, newValue in
                    guard !isSyncingFields, let parsed = Int(newValue.trimmingCharacters(in: .whitespaces)) else { return }
                    if parsed >= CanvasDimensionLimits.minDimension && parsed <= CanvasDimensionLimits.maxDimension {
                        applyWidthChange(parsed, snapEven: false)
                    }
                }

            Stepper(
                "",
                value: Binding(
                    get: { width },
                    set: { applyWidthChange($0, snapEven: true) }
                ),
                in: CanvasDimensionLimits.minDimension...CanvasDimensionLimits.maxDimension,
                step: 16
            )
            .labelsHidden()
        }
    }

    private var heightControlRow: some View {
        HStack(spacing: 10) {
            Text("高度 (px)")
                .font(.subheadline)
            Spacer(minLength: 8)
            TextField("高度", text: $heightText)
                .multilineTextAlignment(.trailing)
                .font(.subheadline.monospacedDigit())
                .frame(width: 78)
                .textFieldStyle(.roundedBorder)
                #if canImport(UIKit)
                .keyboardType(.numberPad)
                #endif
                .onSubmit {
                    commitHeightText()
                }
                .onChange(of: heightText) { _, newValue in
                    guard !isSyncingFields, let parsed = Int(newValue.trimmingCharacters(in: .whitespaces)) else { return }
                    if parsed >= CanvasDimensionLimits.minDimension && parsed <= CanvasDimensionLimits.maxDimension {
                        applyHeightChange(parsed, snapEven: false)
                    }
                }

            Stepper(
                "",
                value: Binding(
                    get: { height },
                    set: { applyHeightChange($0, snapEven: true) }
                ),
                in: CanvasDimensionLimits.minDimension...CanvasDimensionLimits.maxDimension,
                step: 16
            )
            .labelsHidden()
        }
    }

    private var aspectLockRow: some View {
        Toggle(isOn: $aspectLocked) {
            Label(
                aspectLocked ? "鎖定比例（\(currentRatioLabel)）" : "鎖定比例",
                systemImage: aspectLocked ? "lock.fill" : "lock.open"
            )
            .font(.subheadline)
            .foregroundStyle(aspectLocked ? Studio.accent : Color.primary)
        }
        .tint(Studio.accent)
    }

    // MARK: - Custom Ratio & Quick Chips

    private var customRatioRow: some View {
        HStack(spacing: 8) {
            Text("自訂比例")
                .font(.subheadline)

            Spacer(minLength: 4)

            TextField("W", text: $customRatioWText)
                .multilineTextAlignment(.center)
                .font(.subheadline.monospacedDigit())
                .frame(width: 56)
                .textFieldStyle(.roundedBorder)
                #if canImport(UIKit)
                .keyboardType(.decimalPad)
                #endif
                .onSubmit {
                    applyCustomRatio()
                }

            Text(":")
                .font(.headline.monospaced())
                .foregroundStyle(Color.secondary)

            TextField("H", text: $customRatioHText)
                .multilineTextAlignment(.center)
                .font(.subheadline.monospacedDigit())
                .frame(width: 56)
                .textFieldStyle(.roundedBorder)
                #if canImport(UIKit)
                .keyboardType(.decimalPad)
                #endif
                .onSubmit {
                    applyCustomRatio()
                }

            Button("套用比例") {
                applyCustomRatio()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private var commonRatioChips: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("常用比例")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CanvasAspectRatio.commonPresets) { preset in
                        let isSelected = preset.matches(width: width, height: height)
                        Button {
                            applyPresetRatio(preset)
                        } label: {
                            VStack(spacing: 2) {
                                Text(preset.label)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.black : Color.primary)
                                Text(preset.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(isSelected ? Color.black.opacity(0.75) : Color.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Studio.accent : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var shortEdgeQualityChips: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("短邊解析度縮放（保持目前比例）")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.secondary)

            HStack(spacing: 8) {
                ForEach(Self.qualityPresets, id: \.shortEdge) { preset in
                    let isSelected = Swift.min(width, height) == preset.shortEdge
                    Button {
                        applyShortEdgeScale(preset.shortEdge)
                    } label: {
                        Text(preset.label)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(isSelected ? Color.black : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Studio.accent : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Actions & Sync

    private func previewBoxSize(in bounds: CGSize) -> CGSize {
        let ratio = Swift.max(CGFloat(currentNumericRatio), 0.05)
        if ratio >= 1.0 {
            let w = bounds.width
            let h = Swift.max(20, w / ratio)
            return CGSize(width: w, height: Swift.min(bounds.height, h))
        } else {
            let h = bounds.height
            let w = Swift.max(20, h * ratio)
            return CGSize(width: Swift.min(bounds.width, w), height: h)
        }
    }

    private func syncTextFieldsFromBindings(includeRatio: Bool) {
        isSyncingFields = true
        widthText = "\(width)"
        heightText = "\(height)"
        if includeRatio {
            let label = CanvasAspectRatio.displayRatioLabel(width: width, height: height)
            let parts = label.split(separator: ":")
            if parts.count == 2 {
                customRatioWText = String(parts[0])
                customRatioHText = String(parts[1])
            } else {
                customRatioWText = "\(width)"
                customRatioHText = "\(height)"
            }
        }
        isSyncingFields = false
    }

    private func applyWidthChange(_ candidate: Int, snapEven: Bool) {
        let newW = snapEven
            ? CanvasDimensionLimits.sanitized(candidate)
            : Swift.min(Swift.max(candidate, CanvasDimensionLimits.minDimension), CanvasDimensionLimits.maxDimension)

        if aspectLocked {
            let safeRatio = lockedRatio > 1e-4 ? lockedRatio : currentNumericRatio
            let fitted = CanvasAspectRatio.dimensionsFitting(
                ratioWidth: safeRatio,
                ratioHeight: 1.0,
                anchorWidth: newW
            )
            isSyncingFields = true
            width = fitted.width
            height = fitted.height
            widthText = "\(fitted.width)"
            heightText = "\(fitted.height)"
            isSyncingFields = false
        } else {
            isSyncingFields = true
            width = newW
            if snapEven {
                widthText = "\(newW)"
            }
            lockedRatio = Double(Swift.max(newW, 1)) / Double(Swift.max(height, 1))
            isSyncingFields = false
        }
    }

    private func applyHeightChange(_ candidate: Int, snapEven: Bool) {
        let newH = snapEven
            ? CanvasDimensionLimits.sanitized(candidate)
            : Swift.min(Swift.max(candidate, CanvasDimensionLimits.minDimension), CanvasDimensionLimits.maxDimension)

        if aspectLocked {
            let safeRatio = lockedRatio > 1e-4 ? lockedRatio : currentNumericRatio
            let fitted = CanvasAspectRatio.dimensionsFitting(
                ratioWidth: safeRatio,
                ratioHeight: 1.0,
                anchorHeight: newH
            )
            isSyncingFields = true
            width = fitted.width
            height = fitted.height
            widthText = "\(fitted.width)"
            heightText = "\(fitted.height)"
            isSyncingFields = false
        } else {
            isSyncingFields = true
            height = newH
            if snapEven {
                heightText = "\(newH)"
            }
            lockedRatio = Double(Swift.max(width, 1)) / Double(Swift.max(newH, 1))
            isSyncingFields = false
        }
    }

    private func commitWidthText() {
        let trimmed = widthText.trimmingCharacters(in: .whitespaces)
        if let parsed = Int(trimmed) {
            applyWidthChange(parsed, snapEven: true)
        } else {
            syncTextFieldsFromBindings(includeRatio: false)
        }
    }

    private func commitHeightText() {
        let trimmed = heightText.trimmingCharacters(in: .whitespaces)
        if let parsed = Int(trimmed) {
            applyHeightChange(parsed, snapEven: true)
        } else {
            syncTextFieldsFromBindings(includeRatio: false)
        }
    }

    private func applyCustomRatio() {
        let rwString = customRatioWText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let rhString = customRatioHText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let rw = Double(rwString), rw.isFinite, rw > 0,
              let rh = Double(rhString), rh.isFinite, rh > 0 else {
            syncTextFieldsFromBindings(includeRatio: true)
            return
        }
        let fitted = CanvasAspectRatio.dimensionsFitting(
            ratioWidth: rw,
            ratioHeight: rh,
            baseShortEdge: Swift.min(width, height)
        )
        lockedRatio = rw / rh
        aspectLocked = true
        isSyncingFields = true
        width = fitted.width
        height = fitted.height
        widthText = "\(fitted.width)"
        heightText = "\(fitted.height)"
        isSyncingFields = false
    }

    private func applyPresetRatio(_ preset: CanvasAspectRatio) {
        let fitted = CanvasAspectRatio.dimensionsFitting(
            ratioWidth: preset.widthRatio,
            ratioHeight: preset.heightRatio,
            baseShortEdge: Swift.min(width, height)
        )
        lockedRatio = preset.numericRatio
        aspectLocked = true
        isSyncingFields = true
        width = fitted.width
        height = fitted.height
        widthText = "\(fitted.width)"
        heightText = "\(fitted.height)"
        let parts = preset.label.split(separator: ":")
        if parts.count == 2 {
            customRatioWText = String(parts[0])
            customRatioHText = String(parts[1])
        }
        isSyncingFields = false
    }

    private func applyShortEdgeScale(_ shortEdge: Int) {
        let scaled = CanvasAspectRatio.scaledDimensions(
            width: width,
            height: height,
            targetShortEdge: shortEdge
        )
        isSyncingFields = true
        width = scaled.width
        height = scaled.height
        widthText = "\(scaled.width)"
        heightText = "\(scaled.height)"
        isSyncingFields = false
    }

    private func swapWidthAndHeight() {
        let prevW = width
        let prevH = height
        isSyncingFields = true
        width = prevH
        height = prevW
        lockedRatio = Double(Swift.max(prevH, 1)) / Double(Swift.max(prevW, 1))
        widthText = "\(prevH)"
        heightText = "\(prevW)"
        let oldRW = customRatioWText
        customRatioWText = customRatioHText
        customRatioHText = oldRW
        isSyncingFields = false
    }
}
#endif
