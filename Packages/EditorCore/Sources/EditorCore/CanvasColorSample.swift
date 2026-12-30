import CurveMath

public enum CanvasColorSample {
    /// Average the center 3x3 of the 9x9 sRGB loupe. Transparent pixels carry no color.
    public static func average(_ patch: [RGBA]) -> RGBA? {
        guard patch.count == 81 else { return nil }
        var sum = RGBA.clear
        for y in 3...5 {
            for x in 3...5 {
                let c = patch[y * 9 + x]
                sum.r += c.r * c.a
                sum.g += c.g * c.a
                sum.b += c.b * c.a
                sum.a += c.a
            }
        }
        guard sum.a > 0 else { return nil }
        return RGBA(r: sum.r / sum.a, g: sum.g / sum.a, b: sum.b / sum.a, a: 1)
    }
}
