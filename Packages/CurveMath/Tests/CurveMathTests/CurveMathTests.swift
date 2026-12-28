import XCTest
@testable import CurveMath

final class CurveMathTests: XCTestCase {
    func testLinearAndEasyEaseBoundaries() {
        for curve in [
            CubicBezierCurve.linear,
            CubicBezierCurve.easyEase,
            CubicBezierCurve.easeIn,
            CubicBezierCurve.easeOut,
            CubicBezierCurve.fastOutSlowIn,
            CubicBezierCurve.expoOut,
            CubicBezierCurve.overshoot,
            CubicBezierCurve.anticipate
        ] {
            XCTAssertEqual(curve.evaluate(atX: 0.0), 0.0, accuracy: 1e-9)
            XCTAssertEqual(curve.evaluate(atX: 1.0), 1.0, accuracy: 1e-9)
            for i in 0...50 {
                let x = Double(i) / 50.0
                let y = curve.evaluate(atX: x)
                let d = curve.derivativeYOverX(atX: x)
                XCTAssertTrue(y.isFinite, "y should be finite for x=\(x)")
                XCTAssertTrue(d.isFinite, "derivative should be finite for x=\(x)")
            }
        }

        for i in 0...20 {
            let x = Double(i) / 20.0
            XCTAssertEqual(CubicBezierCurve.linear.evaluate(atX: x), x, accuracy: 1e-6)
        }
    }

    func testOvershootExceedsUnitRange() {
        let curve = CubicBezierCurve.overshoot
        let maxValue = (0...100).map { curve.evaluate(atX: Double($0) / 100.0) }.max() ?? 0.0
        XCTAssertGreaterThan(maxValue, 1.0)
    }

    func testSteepCurvePrecision() {
        let steep = CubicBezierCurve(x1: 0.05, y1: 0.95, x2: 0.05, y2: 1.0)
        for i in 1..<100 {
            let x = Double(i) / 100.0
            let u = steep.solveT(forX: x)
            XCTAssertEqual(steep.sampleX(u), x, accuracy: 1e-6)
        }
    }

    func testValueAndSpeedGraphRoundTrip() {
        let original = CubicBezierCurve.fastOutSlowIn
        let deltaValue = 540.0
        let deltaTime = 0.75

        let handles = GraphConverter.speedHandles(from: original, deltaValue: deltaValue, deltaTime: deltaTime)
        let reconstructed = GraphConverter.bezierCurve(fromSpeedHandles: handles, deltaValue: deltaValue, deltaTime: deltaTime)

        XCTAssertEqual(reconstructed.p1.x, original.p1.x, accuracy: 1e-6)
        XCTAssertEqual(reconstructed.p1.y, original.p1.y, accuracy: 1e-6)
        XCTAssertEqual(reconstructed.p2.x, original.p2.x, accuracy: 1e-6)
        XCTAssertEqual(reconstructed.p2.y, original.p2.y, accuracy: 1e-6)
    }

    func testZeroDeltaValueProtection() {
        let handles = SpeedGraphHandles(outInfluence: 0.33, outSpeed: 100, inInfluence: 0.33, inSpeed: 50)
        let curve = GraphConverter.bezierCurve(fromSpeedHandles: handles, deltaValue: 0.0, deltaTime: 1.0)
        XCTAssertEqual(curve, .linear)
        let speed = GraphConverter.instantSpeed(deltaValue: 0.0, deltaTime: 1.0, curve: .easyEase, atNormalizedX: 0.5)
        XCTAssertEqual(speed, 0.0)
    }

    func testVelocityIntegratorConstantSpeedAndLinearRamp() {
        // 常速 2.0x，輸出 3 秒應對應來源 6 秒
        let constant = VelocityIntegrator(controlPoints: [
            SpeedControlPoint(outputTime: 0.0, speed: 2.0),
            SpeedControlPoint(outputTime: 3.0, speed: 2.0)
        ])
        XCTAssertEqual(constant.sourceTime(atOutputTime: 1.5), 3.0, accuracy: 1e-4)
        XCTAssertEqual(constant.sourceTime(atOutputTime: 3.0), 6.0, accuracy: 1e-4)

        // 線性斜坡 1x -> 5x，輸出 2 秒解析解 = 0.5*(1+5)*2 = 6.0 秒
        let linearRamp = VelocityIntegrator(controlPoints: [
            SpeedControlPoint(outputTime: 0.0, speed: 1.0, outInfluence: Vec2(x: 0.0, y: 0.0)),
            SpeedControlPoint(outputTime: 2.0, speed: 5.0, inInfluence: Vec2(x: 0.0, y: 1.0))
        ])
        XCTAssertEqual(linearRamp.sourceTime(atOutputTime: 2.0), 6.0, accuracy: 1e-4)
        // t=1.0 解析解 = 1*1 + 0.5*2*1^2 = 2.0 秒
        XCTAssertEqual(linearRamp.sourceTime(atOutputTime: 1.0), 2.0, accuracy: 1e-4)
    }

    func testVelocityIntegratorFreezeReverseAndRIFEFraction() {
        // 0~1s 定格 0x，1~2s 倒放 -1x
        let integrator = VelocityIntegrator(
            controlPoints: [
                SpeedControlPoint(outputTime: 0.0, speed: 0.0, outInfluence: Vec2(x: 0.0, y: 0.0)),
                SpeedControlPoint(outputTime: 1.0, speed: 0.0, outInfluence: Vec2(x: 0.0, y: 0.0), inInfluence: Vec2(x: 0.0, y: 1.0)),
                SpeedControlPoint(outputTime: 1.0001, speed: -1.0, outInfluence: Vec2(x: 0.0, y: 0.0), inInfluence: Vec2(x: 0.0, y: 1.0)),
                SpeedControlPoint(outputTime: 2.0, speed: -1.0, inInfluence: Vec2(x: 0.0, y: 1.0))
            ],
            initialSourceTime: 4.0
        )
        XCTAssertEqual(integrator.sourceTime(atOutputTime: 0.5, clampedTo: 10.0), 4.0, accuracy: 1e-3)
        XCTAssertLessThan(integrator.sourceTime(atOutputTime: 2.0, clampedTo: 10.0), 3.01)

        // 0.25x 慢動作確認 fractionT ∈ [0, 1)
        let slowMo = VelocityIntegrator(controlPoints: [
            SpeedControlPoint(outputTime: 0.0, speed: 0.25),
            SpeedControlPoint(outputTime: 4.0, speed: 0.25)
        ])
        let req = slowMo.sampleRequest(atOutputTime: 0.1, sourceFPS: 30.0, sourceDuration: 5.0)
        // sourceTime = 0.025s * 30fps = 0.75 frame -> index0 = 0, index1 = 1, fractionT = 0.75
        XCTAssertEqual(req.sourceFrameIndex0, 0)
        XCTAssertEqual(req.sourceFrameIndex1, 1)
        XCTAssertEqual(req.fractionT, 0.75, accuracy: 1e-4)
        XCTAssertGreaterThanOrEqual(req.fractionT, 0.0)
        XCTAssertLessThan(req.fractionT, 1.0)
    }
}
