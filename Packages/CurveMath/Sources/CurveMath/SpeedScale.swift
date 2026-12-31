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

    // Equal steps from reverse through 1×, with matching slope at the log transition.
    private static let proSpan = 3 + log(10.0)

    public static func proPosition(_ speed: Double) -> Double {
        let v = (speed.isFinite ? speed : 1).clamped(to: -2...10)
        return (v <= 1 ? v + 2 : 3 + log(v)) / proSpan
    }

    public static func proSpeed(_ position: Double) -> Double {
        let u = (position.isFinite ? position : proPosition(1)).clamped(to: 0...1) * proSpan
        return u <= 3 ? u - 2 : min(10, exp(u - 3))
    }
}
