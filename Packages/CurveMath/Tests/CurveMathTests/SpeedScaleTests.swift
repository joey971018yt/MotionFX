import XCTest
import CurveMath

final class SpeedScaleTests: XCTestCase {
    func testPiecewiseRoundTripAndStops() {
        for (i, rate) in [0.1, 1, 2, 5, 10].enumerated() {
            let x = Double(i) / 4
            XCTAssertEqual(SpeedScale.position(rate), x)
            for delta in [-0.03, 0, 0.03] { XCTAssertEqual(SpeedScale.speed(x + delta), rate) }
            if i < 4 { XCTAssertNotEqual(SpeedScale.speed(x + 0.031), rate) }
        }
        for rate in [0.35, 0.95, 1.75, 2.7, 8.5] {
            XCTAssertEqual(SpeedScale.speed(SpeedScale.position(rate), snap: false), rate, accuracy: 1e-9)
        }
        XCTAssertEqual(SpeedScale.speed(-1), 0.1)
        XCTAssertEqual(SpeedScale.speed(3), 10)
        XCTAssertEqual(SpeedScale.position(-1), 0)
        XCTAssertEqual(SpeedScale.position(12), 1)
    }
}
