import XCTest
@testable import EffectRegistry
import EditorCore

final class EffectRegistryTests: XCTestCase {
    func testUniqueIDsAndDefaultParameterConsistency() {
        let catalog = BuiltinEffectCatalog.all
        XCTAssertGreaterThanOrEqual(catalog.count, 25)

        let ids = catalog.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Duplicate effectID found")

        for desc in catalog {
            let paramKeys = desc.parameters.map(\.key)
            XCTAssertEqual(paramKeys.count, Set(paramKeys).count, "Duplicate param key in \(desc.id)")
            for param in desc.parameters {
                XCTAssertTrue(
                    param.matchesValueType(param.defaultValue),
                    "Default value mismatch in \(desc.id).\(param.key)"
                )
            }
        }
    }

    func testAliasSearchAndRanking() {
        let registry = EffectRegistry.shared

        let blurMo = registry.search(query: "S_BlurMoCurves")
        XCTAssertEqual(blurMo.first?.id, "fx.motion_curve_blur")

        let deepGlow = registry.search(query: "Deep Glow")
        XCTAssertEqual(deepGlow.first?.id, "fx.deep_bloom")

        let xShake = registry.search(query: "X-Shake")
        XCTAssertEqual(xShake.first?.id, "fx.multi_octave_shake")

        let turbulent = registry.search(query: "置換")
        XCTAssertTrue(turbulent.contains { $0.id == "distort.turbulent_displace" })

        let fsr = registry.search(query: "rcas")
        XCTAssertEqual(fsr.first?.id, "upscale.fsr1")

        let metalfx = registry.search(query: "metalfx")
        XCTAssertEqual(metalfx.first?.id, "upscale.metalfx")
    }

    func testMakeDefaultInstancePassesValidation() {
        let registry = EffectRegistry.shared
        for desc in registry.allDescriptors {
            guard let instance = registry.makeDefaultInstance(effectID: desc.id) else {
                XCTFail("Failed to create default instance for \(desc.id)")
                continue
            }
            let errors = registry.validate(instance: instance)
            XCTAssertTrue(errors.isEmpty, "Validation errors for \(desc.id): \(errors)")
        }
    }

    func testValidationDetectsUnknownEffectAndTypeMismatch() {
        let registry = EffectRegistry.shared
        let unknown = EffectInstance(effectID: "future.unknown_fx")
        XCTAssertEqual(registry.validate(instance: unknown), [.unknownEffectID("future.unknown_fx")])

        let bad = EffectInstance(
            effectID: "blur.gaussian",
            parameters: ["radius": AnimatableProperty(staticValue: .bool(true))]
        )
        let errors = registry.validate(instance: bad)
        XCTAssertEqual(
            errors,
            [.typeMismatch(effectID: "blur.gaussian", parameterKey: "radius", expected: .float)]
        )
    }
}
