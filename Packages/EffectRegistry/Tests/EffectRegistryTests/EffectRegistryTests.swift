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

    func testExpandedEffectParametersDefaultsAndLegacyEvaluation() {
        let registry = EffectRegistry.shared
        XCTAssertEqual(BuiltinEffectCatalog.all.count, 29)

        let expectedParams: [String: [String]] = [
            "distort.turbulent_displace": ["aspectRatio", "randomSeed"],
            "fx.chromatic_warp": ["angle", "center", "greenScale", "wrapMode"],
            "color.basic": ["highlights", "shadows", "vibrance", "tint"],
            "fx.deep_bloom": ["originalMix"],
            "fx.prism_glow": ["thresholdSmooth", "aspectRatio", "tint", "originalMix"],
            "fx.exposure_flicker": ["waveMode", "bias", "phase"],
            "stylize.vignette": ["roundness", "center"],
            "stylize.film_grain": ["monochrome", "seed"],
            "generate.fill": ["blendMode"]
        ]

        for (effectID, keys) in expectedParams {
            guard let desc = registry.descriptor(for: effectID) else {
                XCTFail("Missing descriptor for \(effectID)")
                continue
            }
            for key in keys {
                guard let param = desc.parameters.first(where: { $0.key == key }) else {
                    XCTFail("Missing expanded parameter \(effectID).\(key)")
                    continue
                }
                XCTAssertTrue(
                    param.matchesValueType(param.defaultValue),
                    "Type mismatch on default value for \(effectID).\(key)"
                )
            }
        }

        // Legacy instance omitting newly added parameters validates cleanly and falls back to defaults
        let legacyTurbulent = EffectInstance(
            effectID: "distort.turbulent_displace",
            parameters: ["amount": AnimatableProperty(staticValue: .double(42.0))]
        )
        XCTAssertTrue(registry.validate(instance: legacyTurbulent).isEmpty)
        let evalTurb = registry.evaluate(instance: legacyTurbulent, at: .zero)
        XCTAssertEqual(evalTurb.double("amount"), 42.0, accuracy: 1e-6)
        XCTAssertEqual(evalTurb.double("aspectRatio"), 1.0, accuracy: 1e-6)
        XCTAssertEqual(evalTurb.double("randomSeed"), 0.0, accuracy: 1e-6)

        let legacyFill = EffectInstance(
            effectID: "generate.fill",
            parameters: ["opacity": AnimatableProperty(staticValue: .double(60.0))]
        )
        XCTAssertTrue(registry.validate(instance: legacyFill).isEmpty)
        let evalFill = registry.evaluate(instance: legacyFill, at: .zero)
        XCTAssertEqual(evalFill.double("opacity"), 60.0, accuracy: 1e-6)
        XCTAssertEqual(evalFill.string("blendMode"), "normal")
    }
}
