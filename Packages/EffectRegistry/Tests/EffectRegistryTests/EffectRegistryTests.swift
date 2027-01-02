import XCTest
@testable import EffectRegistry
import EditorCore

final class EffectRegistryTests: XCTestCase {
    func testImpactRandomizationPreservesAnimationAndSource() throws {
        let registry = EffectRegistry.shared
        let effects = registry.search(query: "Film Impact")
        XCTAssertEqual(effects.count,22)
        for descriptor in effects {
            var fx = try XCTUnwrap(registry.makeDefaultInstance(effectID: descriptor.id))
            let original = fx.parameters
            if fx.parameters["intensity"] != nil {
                fx.parameters["intensity"]?.keyframes = [Keyframe(time: .zero,value: .double(45))]
            }
            fx.randomizeImpactControls(descriptor)
            for key in ["mode","sourceLayer","progress"] {
                XCTAssertEqual(original[key],fx.parameters[key])
            }
            if let intensity = fx.parameters["intensity"] {
                XCTAssertEqual(intensity.keyframes.first?.value,.double(45))
            }
            XCTAssertTrue(registry.validate(instance: fx).isEmpty)
        }
    }

    func testSingleAndMultipleStackCardsCanCollapse() {
        let roll = EffectInstance(effectID: "transition.film_roll")
        let second = EffectInstance(effectID: "transition.film_roll")
        var state = EffectStackExpansion()
        state.reset(effects: [roll], selected: roll.id)
        XCTAssertTrue(state.isExpanded(roll.id))
        XCTAssertFalse(state.toggle(roll.id))
        XCTAssertFalse(state.isExpanded(roll.id))
        XCTAssertTrue(state.toggle(roll.id))
        state.open(second.id)
        XCTAssertFalse(state.toggle(roll.id))
        XCTAssertTrue(state.isExpanded(second.id))
        state.reset(effects: [roll], selected: second.id)
        XCTAssertTrue(state.isExpanded(roll.id))
        XCTAssertFalse(state.isExpanded(second.id))
    }

    func testPluginFamiliesAndSearch() throws {
        let reg = EffectRegistry.shared
        for (query,id) in [
            ("S_GlowEdges","stylize.glow_edges"), ("S_WarpVortex","distort.vortex"),
            ("BCC Posterize","stylize.posterize"), ("S_Emboss","stylize.emboss"),
            ("AE Mirror","distort.mirror"), ("CC Kaleida","distort.kaleidoscope"),
            ("BCC Unsharp Mask","fx.micro_contrast_sharpen"), ("bccunsharp","fx.micro_contrast_sharpen"),
            ("BCC+ Diffusion","fx.pro_diffusion"), ("BCC 3 Way Color Grade","fx.color_wheels"),
            ("S Blur Mo Curves","fx.motion_curve_blur"), ("藍寶石震動","fx.multi_octave_shake"),
            ("sapphire ultra glow","fx.prism_glow"), ("S_Rays","fx.volumetric_rays"),
            ("AE Motion Tile","distort.motion_tile"), ("uni.glitch","fx.digital_glitch"),
            ("RE:Vision Twixtor","time.optical_flow_retime"), ("FI Film Roll","transition.film_roll")
        ] {
            XCTAssertEqual(reg.search(query: query).first?.id, id, query)
        }
        for family in EffectFamily.allCases {
            let results = reg.allDescriptors.filter { desc in reg.references(for: desc.id).contains { $0.family == family } }
            XCTAssertFalse(results.isEmpty, family.rawValue)
        }
        XCTAssertEqual(reg.search(query: "BCC").count, 11)
        XCTAssertEqual(Set(reg.search(query: "Sapphire").map(\.id)), Set(reg.search(query: "藍寶石").map(\.id)))
        XCTAssertEqual(reg.references(for: "fx.light_sweep",query: "BCC").map(\.family), [.continuum])
        XCTAssertEqual(reg.references(for: "fx.light_sweep",query: "Film Impact").map(\.family), [.impact])
        var groups = EffectGroupExpansion<EffectFamily>()
        groups.toggle(.continuum)
        groups.searchChanged("S_Shake")
        XCTAssertTrue(groups.isExpanded(.sapphire))
        groups.searchChanged("")
        XCTAssertTrue(groups.isExpanded(.continuum))
        XCTAssertFalse(groups.isExpanded(.sapphire))
    }

    func testCatalogExpansionRestoresManualGroupsAfterSearch() {
        var groups = EffectCatalogExpansion()
        XCTAssertFalse(EffectCategory.allCases.contains(where: groups.isExpanded))
        groups.toggle(.transition)
        groups.toggle(.blur)
        XCTAssertTrue(groups.isExpanded(.transition))
        XCTAssertTrue(groups.isExpanded(.blur))
        groups.searchChanged("glow")
        XCTAssertTrue(groups.isExpanded(.stylize))
        groups.toggle(.stylize)
        XCTAssertFalse(groups.isExpanded(.stylize))
        groups.searchChanged("gl")
        XCTAssertTrue(groups.isExpanded(.stylize))
        groups.searchChanged(" ")
        XCTAssertFalse(groups.isExpanded(.stylize))
        XCTAssertTrue(groups.isExpanded(.transition))
        XCTAssertTrue(groups.isExpanded(.blur))
    }

    func testEffectSliderEqualDecades() {
        let scale = EffectSliderScale(0...1000)
        let stops = [0.0, 1, 10, 100, 1000]
        XCTAssertEqual(scale.tickPositions, [0, 0.25, 0.5, 0.75, 1])
        for (index, value) in stops.enumerated() {
            let fraction = Double(index) / 4
            XCTAssertEqual(scale.position(of: value), fraction, accuracy: 1e-10)
            XCTAssertEqual(scale.value(at: fraction), value, accuracy: 1e-10)
            XCTAssertEqual(scale.adjusted(value, by: 0.25), stops[min(4, index + 1)], accuracy: 1e-10)
        }
        XCTAssertEqual(scale.value(at: 0.125), 0.5)
        XCTAssertEqual(scale.adjusted(10, by: -0.5), 0)
    }

    func testEffectSliderNegativeAndPartialRanges() {
        let angle = EffectSliderScale(-36000...36000)
        XCTAssertEqual(angle.position(of: 0), 0.5)
        XCTAssertEqual(angle.value(at: 0.5), 0)
        XCTAssertEqual(angle.value(at: 0.2), -angle.value(at: 0.8), accuracy: 1e-9)
        XCTAssertEqual(angle.adjusted(-35000, by: -0.5), -36000)
        XCTAssertEqual(angle.adjusted(35000, by: 0.5), 36000)
        XCTAssertEqual(EffectSliderScale(0...1).value(at: 0.42), 0.42)
        XCTAssertEqual(EffectSliderScale(10...1000).value(at: 0.5), 100, accuracy: 1e-10)
        for parameter in BuiltinEffectCatalog.all.flatMap({ $0.parameters }) {
            guard let lo = parameter.minValue, let hi = parameter.maxValue, hi > lo else { continue }
            let scale = EffectSliderScale(lo...hi)
            var previous = -Double.infinity
            for i in 0...100 {
                let position = Double(i) / 100
                let value = scale.value(at: position)
                XCTAssertGreaterThan(value, previous)
                XCTAssertEqual(scale.position(of: value), position, accuracy: 1e-9)
                previous = value
            }
        }
    }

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
        XCTAssertEqual(BuiltinEffectCatalog.all.count, 96)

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

extension EffectRegistryTests {
    func testCreativeEffectDiscoveryAndParameterRanges() throws {
        let registry = EffectRegistry.shared
        let aliases = [
            "Wave Warp": "distort.wave_warp", "Bulge": "distort.spherize",
            "Levels": "color.levels", "Tint": "color.tint", "Tritone": "color.tritone",
            "Mosaic": "stylize.mosaic", "Find Edges": "stylize.find_edges",
            "Color Range": "key.color_mask", "Threshold": "stylize.threshold", "Luma Key": "key.luma",
            "S_Glint": "fx.star_glint", "S_Rays": "fx.volumetric_rays",
            "S_ScanLines": "fx.crt_scanlines", "RGB Glitch": "fx.digital_glitch",
            "Universe VHS": "fx.vhs_tape", "Halation": "fx.film_halation",
            "Black Pro-Mist": "fx.pro_diffusion"
        ]
        for (alias, id) in aliases {
            XCTAssertEqual(registry.search(query: alias).first?.id, id)
            let descriptor = try XCTUnwrap(registry.descriptor(for: id))
            XCTAssertTrue(registry.descriptors(in: descriptor.category).contains(descriptor))
            let values = registry.evaluate(instance: EffectInstance(effectID: id), at: .zero)
            for parameter in descriptor.parameters {
                XCTAssertEqual(values.values[parameter.key], parameter.defaultValue)
                if let v = parameter.defaultValue.doubleValue {
                    let lo = try XCTUnwrap(parameter.minValue)
                    let hi = try XCTUnwrap(parameter.maxValue)
                    XCTAssertTrue(lo < hi && (lo...hi).contains(v), "\(id).\(parameter.key)")
                }
                if let option = parameter.defaultValue.enumValue {
                    XCTAssertTrue(try XCTUnwrap(parameter.enumOptions).contains(option))
                }
            }
        }
    }

    func testGlintAnimationSurvivesProjectEncoding() throws {
        let registry = EffectRegistry.shared
        let end = RationalTime.fromSeconds(1)
        var glint = try XCTUnwrap(registry.makeDefaultInstance(effectID: "fx.star_glint"))
        glint.parameters["angle"] = AnimatableProperty(staticValue: .double(0), keyframes: [
            Keyframe(time: .zero, value: .double(-12), interpolation: .linear),
            Keyframe(time: end, value: .double(18), interpolation: .linear)
        ])
        glint.parameters["points"] = AnimatableProperty(staticValue: .enumIndex("4"), keyframes: [
            Keyframe(time: .zero, value: .enumIndex("4"), interpolation: .hold),
            Keyframe(time: end, value: .enumIndex("8"), interpolation: .hold)
        ])
        let data = try JSONEncoder().encode(glint)
        let decoded = try JSONDecoder().decode(EffectInstance.self, from: data)
        XCTAssertTrue(registry.validate(instance: decoded).isEmpty)
        let mid = registry.evaluate(instance: decoded, at: .fromSeconds(0.5))
        XCTAssertEqual(mid.double("angle"), 3, accuracy: 1e-5)
        XCTAssertEqual(mid.string("points"), "4")
        XCTAssertEqual(registry.evaluate(instance: decoded, at: end).string("points"), "8")
    }
}

extension EffectRegistryTests {
    func testColorMaskModesAndDefaults() throws {
        let registry = EffectRegistry.shared
        var fx = try XCTUnwrap(registry.makeDefaultInstance(effectID: "key.color_mask"))
        let params = registry.evaluate(instance: fx, at: .zero)
        XCTAssertEqual(params.values.count, 12)
        XCTAssertEqual(params.string("colorSpace"), "hsv")
        XCTAssertEqual(params.string("outputMode"), "alphaMask")
        XCTAssertFalse(params.bool("invert"))
        XCTAssertEqual(params.double("hueTolerance"), 20)
        XCTAssertEqual(params.double("satTolerance"), 35)
        XCTAssertEqual(params.double("lumaTolerance"), 45)
        XCTAssertEqual(params.double("softness"), 15)
        XCTAssertEqual(params.double("blend"), 100)
        for mode in ["alphaMask", "colorIsolation", "mattePreview", "replaceTint"] {
            fx.parameters["outputMode"] = .init(staticValue: .enumIndex(mode))
            fx.parameters["invert"] = .init(staticValue: .bool(true))
            XCTAssertTrue(registry.validate(instance: fx).isEmpty)
            let value = registry.evaluate(instance: fx, at: .zero)
            XCTAssertTrue(value.bool("invert"))
            XCTAssertEqual(value.string("outputMode"), mode)
        }
    }

    func testRedGiantVFXSuiteDiscoveryAndDefaults() throws {
        let registry = EffectRegistry.shared
        let expected: [(String, String)] = [
            ("VFX Optical Glow", "fx.optical_glow"),
            ("Optical Glow", "fx.optical_glow"),
            ("VFX Chromatic Displacement", "fx.chromatic_displacement"),
            ("Real Lens Flares", "fx.lens_flare"),
            ("Knoll Light Factory", "fx.lens_flare"),
            ("VFX Reflection", "fx.planar_reflection"),
            ("VFX Shadow", "fx.drop_shadow_3d"),
            ("VFX Heat Wave", "fx.heat_distortion")
        ]
        for (query, id) in expected {
            XCTAssertEqual(registry.search(query: query).first?.id, id, query)
            let desc = try XCTUnwrap(registry.descriptor(for: id))
            XCTAssertTrue(registry.references(for: id).contains { $0.family == .vfx }, id)
            let instance = try XCTUnwrap(registry.makeDefaultInstance(effectID: id))
            XCTAssertTrue(registry.validate(instance: instance).isEmpty, id)
            for param in desc.parameters {
                if let val = param.defaultValue.doubleValue, let lo = param.minValue, let hi = param.maxValue {
                    XCTAssertTrue((lo...hi).contains(val), "\(id).\(param.key)")
                }
            }
        }
        let vfxItems = registry.allDescriptors.filter { desc in
            registry.references(for: desc.id).contains { $0.family == .vfx }
        }
        XCTAssertEqual(vfxItems.count, 6)
        let redGiantResults = Set(registry.search(query: "紅巨人").map(\.id))
        for (_, id) in expected {
            XCTAssertTrue(redGiantResults.contains(id), id)
        }
    }

    func testRedGiantMagicBulletSuiteDiscoveryAndDefaults() throws {
        let registry = EffectRegistry.shared
        let expected: [(String, String)] = [
            ("Magic Bullet Mojo", "fx.cinema_mojo"),
            ("Mojo II", "fx.cinema_mojo"),
            ("Magic Bullet Film", "fx.film_emulation"),
            ("Cosmo II", "fx.skin_retouch"),
            ("Renoiser", "fx.film_renoiser"),
            ("Colorista", "fx.colorista_grade"),
            ("Misfire", "fx.vintage_misfire")
        ]
        for (query, id) in expected {
            XCTAssertEqual(registry.search(query: query).first?.id, id, query)
            let desc = try XCTUnwrap(registry.descriptor(for: id))
            XCTAssertTrue(registry.references(for: id).contains { $0.family == .magic }, id)
            let instance = try XCTUnwrap(registry.makeDefaultInstance(effectID: id))
            XCTAssertTrue(registry.validate(instance: instance).isEmpty, id)
            for param in desc.parameters {
                if let val = param.defaultValue.doubleValue, let lo = param.minValue, let hi = param.maxValue {
                    XCTAssertTrue((lo...hi).contains(val), "\(id).\(param.key)")
                }
            }
        }
        let magicItems = registry.allDescriptors.filter { desc in
            registry.references(for: desc.id).contains { $0.family == .magic }
        }
        XCTAssertEqual(magicItems.count, 8)
        let redGiantResults = Set(registry.search(query: "紅巨人").map(\.id))
        for (_, id) in expected {
            XCTAssertTrue(redGiantResults.contains(id), id)
        }
    }

    func testRedGiantUniverseSuiteDiscoveryAndDefaults() throws {
        let registry = EffectRegistry.shared
        let expected: [(String, String)] = [
            ("Universe Ecto", "fx.uni_ecto"),
            ("uni.Ecto", "fx.uni_ecto"),
            ("Holomatrix II", "fx.uni_holomatrix"),
            ("Retrograde", "fx.uni_retrograde"),
            ("Prism Displacement", "fx.uni_prism_displacement"),
            ("Universe Chromatic Aberration", "fx.uni_chromatic_aberration"),
            ("Universe Finisher", "fx.uni_finisher")
        ]
        for (query, id) in expected {
            XCTAssertEqual(registry.search(query: query).first?.id, id, query)
            let desc = try XCTUnwrap(registry.descriptor(for: id))
            XCTAssertTrue(registry.references(for: id).contains { $0.family == .universe }, id)
            let instance = try XCTUnwrap(registry.makeDefaultInstance(effectID: id))
            XCTAssertTrue(registry.validate(instance: instance).isEmpty, id)
            for param in desc.parameters {
                if let val = param.defaultValue.doubleValue, let lo = param.minValue, let hi = param.maxValue {
                    XCTAssertTrue((lo...hi).contains(val), "\(id).\(param.key)")
                }
            }
        }
        let universeItems = registry.allDescriptors.filter { desc in
            registry.references(for: desc.id).contains { $0.family == .universe }
        }
        XCTAssertEqual(universeItems.count, 8)
        let redGiantResults = Set(registry.search(query: "紅巨人").map(\.id))
        for (_, id) in expected {
            XCTAssertTrue(redGiantResults.contains(id), id)
        }
    }
}
