import Foundation

public enum SpeedScale {
    public static let stops = [0.1, 1, 2, 5, 10]
    public static func speed(_ position: Double, snap: Bool = true) -> Double {
        let x = (position.isFinite ? position : 0.25).clamped(to: 0...1) * 4
        if snap && abs(x - x.rounded()) <= 0.120000001 { return stops[Int(x.rounded())] }
        let i = min(3, Int(x))
        return stops[i].lerp(to: stops[i + 1], t: x - Double(i))
    }

    public static func position(_ speed: Double) -> Double {
        let v = (speed.isFinite ? speed : 1).clamped(to: 0.1...10)
        let i = stops.lastIndex(where: { $0 <= v }) ?? 0
        if i == 4 { return 1 }
        return (Double(i) + (v - stops[i]) / (stops[i + 1] - stops[i])) / 4
    }
}
