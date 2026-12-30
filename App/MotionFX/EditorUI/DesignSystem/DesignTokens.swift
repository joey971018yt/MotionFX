import SwiftUI

enum Studio {
    static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    static let canvas = rgb(0x0D0D0D), base = rgb(0x141414), panel = rgb(0x1C1C1E)
    static let control = rgb(0x242426), hover = rgb(0x2E2E30)
    static let subtle = Color.white.opacity(0.06), strong = Color.white.opacity(0.12)
    static let primary = rgb(0xF2F2F2), secondary = rgb(0x9A9A9E), tertiary = rgb(0x636366)
    static let accent = rgb(0x3B82F6), pressed = rgb(0x2563EB), keyframe = rgb(0xF59E0B)
    static let danger = rgb(0xE5484D), success = rgb(0x30A46C)
    static let radiusControl: CGFloat = 4, radiusPanel: CGFloat = 8, radiusSheet: CGFloat = 12
    static let gap: CGFloat = 6
    static let title = Font.system(size: 13, weight: .semibold)
    static let section = Font.system(size: 11, weight: .semibold)
    static let label = Font.system(size: 12)
    static let number = Font.system(size: 11, weight: .medium).monospacedDigit()
}

@MainActor
struct StudioSectionHeader: View {
    let title: String
    @Binding var expanded: Bool
    var body: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: Studio.gap) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 12)
                Text(title).tracking(0.4)
                Spacer()
            }
            .font(Studio.section).foregroundStyle(Studio.primary)
            .frame(height: 30).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(Studio.subtle).frame(height: 1) }
        }.buttonStyle(.plain).accessibilityValue(expanded ? "已展開" : "已收合")
    }
}

@MainActor
struct StudioBadge: View {
    let text: String
    var body: some View {
        Text(text).font(Studio.number).lineLimit(1).foregroundStyle(Studio.primary)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Studio.hover, in: RoundedRectangle(cornerRadius: Studio.radiusControl))
    }
}

@MainActor
struct StudioToolButton: View {
    let title: String
    let icon: String
    var active = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Studio.accent : Studio.primary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(StudioToolStyle(active: active, hovering: hovering))
        .onHover { hovering = $0 }.help(title).accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct StudioToolStyle: ButtonStyle {
    let active: Bool
    let hovering: Bool
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Studio.radiusControl)
        let idle = active ? Studio.accent.opacity(0.16) : Color.clear
        configuration.label.background(configuration.isPressed || hovering ? Studio.hover : idle, in: shape)
            .overlay(shape.stroke(active ? Studio.accent : Color.clear, lineWidth: 1))
    }
}

enum StudioGrid {
    static func draw(in rect: CGRect, seconds: Double, context: inout GraphicsContext) {
        for i in 1..<16 {
            let fraction = CGFloat(i) / 16
            let x = rect.minX + fraction * rect.width
            let y = rect.minY + fraction * rect.height
            var lines = Path()
            lines.move(to: CGPoint(x: x, y: rect.minY))
            lines.addLine(to: CGPoint(x: x, y: rect.maxY))
            lines.move(to: CGPoint(x: rect.minX, y: y))
            lines.addLine(to: CGPoint(x: rect.maxX, y: y))
            let major = i.isMultiple(of: 4)
            context.stroke(lines, with: .color(major ? Studio.strong : Studio.subtle), lineWidth: major ? 1 : 0.5)
            if major && (rect.width > 200 || i == 8) {
                let label = Text(String(format: "%.2fs", seconds * Double(fraction)))
                    .font(Studio.number).foregroundColor(Studio.secondary)
                context.draw(label, at: CGPoint(x: x, y: rect.maxY - 2), anchor: .bottom)
            }
        }
    }
}
