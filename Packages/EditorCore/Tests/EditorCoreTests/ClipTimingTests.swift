import XCTest
import CurveMath
import EditorCore

final class ClipTimingTests: XCTestCase {
    private func clip(_ audio: Bool = false) -> Layer {
        Layer(name: "trim", type: audio ? .audio : .video, inPoint: .fromSeconds(4),
              outPoint: .fromSeconds(10), startTime: .fromSeconds(2),
              payload: audio ? .audio(assetID: UUID(), volumeDB: -3)
                : .video(assetID: UUID(), sourceDuration: .fromSeconds(20)))
    }

    func testLinearClampAndContinuousUndo() {
        let original = Project(name: "test", compositions: [Composition(layers: [clip()])])
        let doc = EditorDocument(project: original)
        doc.beginContinuousEdit(label: "調整變速")
        for value in [-1.0, 12, 2] {
            doc.applyContinuousEdit { $0.compositions[0].layers[0].setLinearSpeed(value) }
            let layer = doc.project.compositions[0].layers[0]
            let rate = min(10, max(0.1, value))
            XCTAssertEqual(layer.stretch, 1 / rate)
            XCTAssertEqual(layer.inPoint.seconds, 4)
            XCTAssertEqual(layer.startTime.seconds, 4 - 2 / rate, accuracy: 1e-6)
            XCTAssertEqual(layer.outputSpan, 6 / rate, accuracy: 1e-6)
            XCTAssertEqual(layer.sourceWindow.head, 2, accuracy: 1e-6)
        }
        doc.commitContinuousEdit()
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.project, original)
        XCTAssertFalse(doc.undo())
    }

    func testExclusiveCurveRetainsLinearAndPoints() {
        var l = clip()
        l.setLinearSpeed(2)
        l.setCurveEnabled(true)
        XCTAssertEqual(l.timeRemap?.curveStyle, .simpleCapCut)
        XCTAssertEqual(l.outputSpan, 6)
        let points = l.timeRemap?.simplePoints
        l.setLinearSpeed(9)
        l.stretch = 0.25
        XCTAssertEqual(ClipTimeMap(l, duration: 20).source(at: 6), 4, accuracy: 1e-6)
        l.stretch = 0.5
        l.setCurveEnabled(false)
        XCTAssertEqual(l.outputSpan, 3)
        XCTAssertEqual(l.linearSpeed, 2)
        XCTAssertEqual(l.timeRemap?.mode, .disabled)
        l.setCurveEnabled(true)
        XCTAssertEqual(l.timeRemap?.simplePoints, points)
    }

    func testAllTemplatesConserveAndNeverOvershoot() {
        XCTAssertEqual(SpeedTemplate.allCases.count, 7)
        for preset in SpeedTemplate.allCases {
            var l = clip()
            let points = preset.points
            let input = TimeRemapTrack(mode: .speedRamp, simplePoints: points)
            l.applyTrack(input)
            let ramp = input.simpleIntegrator
            var average = 0.0
            for (a, b) in zip(points, points.dropFirst()) {
                let dt = b.normalizedTime - a.normalizedTime
                XCTAssertGreaterThan(dt, 0)
                average += dt * (a.speed + b.speed) / 2
                for i in 0...100 {
                    let v = ramp.instantSpeed(atOutputTime: a.normalizedTime + dt * Double(i)/100)
                    XCTAssertGreaterThanOrEqual(v, min(a.speed,b.speed) - 1e-9)
                    XCTAssertLessThanOrEqual(v, max(a.speed,b.speed) + 1e-9)
                }
            }
            XCTAssertEqual(l.outputSpan, 6 / average, accuracy: 0.00002)
            let map = ClipTimeMap(l, duration: 20)
            XCTAssertEqual(map.source(at: l.inPoint.seconds), 2)
            XCTAssertEqual(map.source(at: l.outPoint.seconds), 8)
            XCTAssertLessThan(map.source(at: l.outPoint.seconds - 0.001), 8)
        }
        XCTAssertEqual(SimpleSpeedPoint(normalizedTime: -1, speed: -2).speed, 0.1)
        XCTAssertEqual(SimpleSpeedPoint(normalizedTime: 2, speed: 20).speed, 10)
    }

    func testReverseWindowsAndInterpolationIndices() {
        for audio in [true, false] {
            var l = clip(audio)
            l.setLinearSpeed(2)
            l.isReversed = true
            for style in 0...3 {
                if style == 1 { l.applyTrack(.init(mode: .speedRamp, simplePoints: SpeedTemplate.hero.points)) }
                if style == 2 { l.applyTrack(.init(mode: .speedRamp, curveStyle: .proAE)) }
                if style == 3 { l.applyTrack(.init(mode: .keyframeMap)) }
                let map = ClipTimeMap(l, duration: 20)
                XCTAssertEqual(map.source(at: 4), 8, accuracy: 1e-7)
                XCTAssertEqual(map.source(at: l.outPoint.seconds), 2, accuracy: 1e-7)
                for i in -1...101 {
                    let t = 4 + Double(i) * l.outputSpan / 100
                    let s = map.sample(at: t, fps: 30)
                    XCTAssertTrue((2...8).contains(s.sourceTime))
                    XCTAssertGreaterThanOrEqual(s.sourceFrameIndex0, 60)
                    XCTAssertLessThanOrEqual(s.sourceFrameIndex1, 240)
                }
            }
        }
    }

    func testProfessionalNegativeSpeedStartsAtTrimTail() {
        for audio in [false, true] {
            var layer = clip(audio)
            layer.applyTrack(.init(mode: .speedRamp, speedPoints: [
                SpeedPoint(outputTime: .fromSeconds(4), speed: -1),
                SpeedPoint(outputTime: .fromSeconds(10), speed: -1)
            ]))
            let map = ClipTimeMap(layer, duration: 20)
            // Deliberately seek out of order, as preview scrubbing and export do.
            for t in [7.0, 10, 4, 5.25, 6, 8] {
                let sample = map.sample(at: t, fps: 24)
                XCTAssertEqual(sample.sourceTime, 12 - t, accuracy: 1e-6)
                XCTAssertEqual(sample.sourceFrameIndex0, Int((12 - t) * 24))
                XCTAssertEqual(sample.instantSpeed, -1)
            }
            layer.isReversed = true
            let mirrored = ClipTimeMap(layer, duration: 20)
            XCTAssertEqual(mirrored.source(at: 4), 2, accuracy: 1e-6)
            XCTAssertEqual(mirrored.source(at: 7), 5, accuracy: 1e-6)
            XCTAssertEqual(mirrored.source(at: 10), 8, accuracy: 1e-6)
        }
    }

    func testProfessionalNegativeToPositiveTurnsWithoutJumping() {
        var layer = clip()
        layer.applyTrack(.init(mode: .speedRamp, speedPoints: [
            SpeedPoint(outputTime: .fromSeconds(4), speed: -1),
            SpeedPoint(outputTime: .fromSeconds(7), speed: 0),
            SpeedPoint(outputTime: .fromSeconds(10), speed: 1)
        ]))
        let map = ClipTimeMap(layer, duration: 20)
        XCTAssertEqual(map.source(at: 4), 8, accuracy: 1e-6)
        XCTAssertEqual(map.source(at: 7), 6.5, accuracy: 1e-6)
        XCTAssertEqual(map.source(at: 10), 8, accuracy: 1e-6)
        for i in 1...180 {
            let dt = Double(i) / 60
            XCTAssertEqual(map.source(at: 7 - dt), map.source(at: 7 + dt), accuracy: 1e-5)
            XCTAssertLessThanOrEqual(map.source(at: 7 + dt) - map.source(at: 7 + dt - 1.0 / 60), 0.017)
        }
    }

    func testProfessionalHoldThenNegativeSpeed() {
        var layer = clip()
        layer.applyTrack(.init(mode: .speedRamp, speedPoints: [
            SpeedPoint(outputTime: .fromSeconds(4), speed: 0),
            SpeedPoint(outputTime: .fromSeconds(5), speed: 0),
            SpeedPoint(outputTime: .fromSeconds(7), speed: -0.5)
        ]))
        let map = ClipTimeMap(layer, duration: 20)
        XCTAssertEqual(map.source(at: 4), 8, accuracy: 1e-6)
        XCTAssertEqual(map.source(at: 5), 8, accuracy: 1e-6)
        XCTAssertEqual(map.source(at: 7), 7.5, accuracy: 1e-6)
        XCTAssertEqual(map.source(at: 9), 6.5, accuracy: 1e-6)
        layer.timeRemap?.speedPoints[2].speed = 0
        let held = ClipTimeMap(layer, duration: 20)
        XCTAssertEqual(held.source(at: 4), 2)
        XCTAssertEqual(held.source(at: 9), 2)
    }

    func testProfessionalDirectionChangesReleaseBothTrimLimits() {
        for sign in [1.0, -1.0] {
            var layer = clip()
            layer.applyTrack(.init(mode: .speedRamp, speedPoints: [
                SpeedPoint(outputTime: .fromSeconds(4), speed: sign * 2),
                SpeedPoint(outputTime: .fromSeconds(8), speed: sign * 2),
                SpeedPoint(outputTime: .fromSeconds(9), speed: -sign * 2)
            ]))
            let map = ClipTimeMap(layer, duration: 20)
            let edge = sign > 0 ? 8.0 : 2.0
            XCTAssertEqual(map.source(at: 8.5), edge, accuracy: 1e-6)
            XCTAssertGreaterThan(sign * (edge - map.source(at: 8.75)), 0.01)
            XCTAssertEqual(map.source(at: 9) - map.source(at: 9.5), sign, accuracy: 1e-6)
        }
    }

    func testProfessionalNegativeSinglePointRespectsShortMediaAndPrecomp() {
        var layer = clip()
        layer.applyTrack(.init(mode: .speedRamp, speedPoints: [
            SpeedPoint(outputTime: .fromSeconds(7), speed: -2)
        ]))
        let map = ClipTimeMap(layer, duration: 6)
        XCTAssertEqual(map.source(at: 4), 6)
        XCTAssertEqual(map.source(at: 5), 4)
        XCTAssertEqual(map.source(at: 10), 2)
        XCTAssertEqual(map.childTime(at: .fromSeconds(5)).seconds, 4)
    }

    func testProfessionalFreezeAndReturn() {
        var l = clip()
        l.applyTrack(.init(mode: .keyframeMap))
        l.timeRemap?.sourceTimeKeyframes.keyframes = [
            Keyframe(time: .fromSeconds(4), value: 6, interpolation: .hold),
            Keyframe(time: .fromSeconds(6), value: 6, interpolation: .linear),
            Keyframe(time: .fromSeconds(10), value: 2, interpolation: .linear)]
        let map = ClipTimeMap(l, duration: 20)
        XCTAssertEqual(map.source(at: 5), 6)
        XCTAssertEqual(map.source(at: 8), 4, accuracy: 1e-6)
        l.applyTrack(.init(mode: .speedRamp, speedPoints: [
            SpeedPoint(outputTime: .fromSeconds(4), speed: 2),
            SpeedPoint(outputTime: .fromSeconds(7), speed: 0),
            SpeedPoint(outputTime: .fromSeconds(10), speed: -2)]))
        let ramp = ClipTimeMap(l, duration: 20)
        XCTAssertEqual(ramp.source(at: 4), 2)
        XCTAssertEqual(ramp.source(at: 7), 5, accuracy: 0.0001)
        XCTAssertEqual(ramp.source(at: 10), 2, accuracy: 0.0001)
    }

    func testCompoundAtomicAndRecursiveAudio() throws {
        let base = clip()
        var video = clip(), audio = clip(true), kept = clip()
        video.parentID = base.id
        video.applyTrack(.init(mode: .speedRamp, curveStyle: .proAE))
        audio.parentID = video.id
        audio.shiftClip(by: .fromSeconds(2))
        kept.parentID = video.id
        let root = Composition(name: "root", width: 1024, height: 768, fps: 24, layers: [base, video, kept, audio])
        let project = Project(name: "test", compositions: [root, Composition(name: "複合片段 1")])
        let doc = EditorDocument(project: project)
        doc.mutate(label: "建立複合片段") { _ = $0.createCompoundClip(selected: [audio.id, video.id]) }
        var parent = doc.project.compositions[0]
        let child = try XCTUnwrap(doc.project.compositions.last)
        XCTAssertEqual(child.name, "複合片段 2")
        XCTAssertEqual(child.duration.seconds, 8)
        XCTAssertEqual(child.width, 1024)
        XCTAssertEqual(child.height, 768)
        XCTAssertEqual(child.fps, 24)
        XCTAssertEqual(child.backgroundColor.a, 0)
        XCTAssertEqual(child.layers.map(\.id), [video.id, audio.id])
        XCTAssertNil(child.layers[0].parentID)
        XCTAssertEqual(child.layers[1].parentID, video.id)
        XCTAssertEqual(child.layers[0].startTime.seconds, -2)
        XCTAssertEqual(child.layers[1].inPoint.seconds, 2)
        XCTAssertEqual(child.layers[0].timeRemap?.speedPoints.first?.outputTime, .zero)
        XCTAssertEqual(child.layers[0].timeRemap?.sourceTimeKeyframes.keyframes.last?.time.seconds, 6)
        XCTAssertEqual(parent.layers.map(\.type), [.video, .precomp, .video])
        XCTAssertNil(parent.layers[2].parentID)
        XCTAssertEqual(parent.layers[1].startTime.seconds, 4)
        XCTAssertEqual(parent.layers[1].outPoint.seconds, 12)
        parent.layers[1].setLinearSpeed(2)
        let paths = AudioLayerPath.collect(parent, in: [parent, child])
        let path = try XCTUnwrap(paths.first { $0.layer.id == audio.id })
        XCTAssertNil(path.localTime(at: 4.9))
        XCTAssertEqual(path.localTime(at: 5.5), 3)
        XCTAssertNil(path.localTime(at: 8))
        parent.layers[1].setCurveEnabled(true)
        let simple = AudioLayerPath.collect(parent, in: [parent, child])
        XCTAssertEqual(simple.first { $0.layer.id == audio.id }?.localTime(at: 7), 3)
        parent.layers[1].isEnabled = false
        XCTAssertEqual(AudioLayerPath.collect(parent, in: [parent, child]).count, 2)
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.project, project)
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.project.compositions.last, child)
    }

    func testFractionalTrimDoesNotDecodeNextFrame() {
        var layer = clip()
        layer.inPoint = .fromSeconds(4.002)
        layer.outPoint = .fromSeconds(9.999)
        layer.isReversed = true
        let map = ClipTimeMap(layer, duration: 20)
        for fps in [24.0, 29.97, 60] {
            for t in [map.start, map.end] {
                let decoded = map.sample(at: t, fps: fps).nearestSourceTime(fps: fps)
                XCTAssertTrue((map.head...map.tail).contains(decoded))
            }
        }
    }

    func testNestedAudioDepthAndCycleGuards() {
        var comps = (0..<6).map { Composition(name: String($0), duration: .fromSeconds(10), layers: [clip(true)]) }
        for i in comps.indices {
            let next = comps[(i + 1) % comps.count].id
            comps[i].layers.append(Layer(name: "child", type: .precomp, inPoint: .zero, outPoint: .fromSeconds(10),
                                         payload: .precomp(compositionID: next)))
        }
        XCTAssertEqual(AudioLayerPath.collect(comps[0], in: comps).count, 5)
        let first = comps[0].id
        comps[1].layers[1].payload = .precomp(compositionID: first)
        XCTAssertEqual(AudioLayerPath.collect(comps[0], in: comps).count, 2)
    }

    func testCompoundEndHoldRemainsVisible() {
        var layer = clip()
        layer.applyTrack(.init(mode: .keyframeMap))
        layer.timeRemap?.sourceTimeKeyframes.keyframes[0].value = 8
        let map = ClipTimeMap(layer, duration: 8)
        XCTAssertLessThan(map.childTime(at: .fromSeconds(5)).seconds, 8)
        XCTAssertGreaterThan(map.childSeconds(at: 5), 7.999)
    }

    func testLegacyTrack() throws {
        let data = Data(#"{"mode":"speedRamp","speedPoints":[],"sourceTimeKeyframes":{"staticValue":0,"keyframes":[]}}"#.utf8)
        let old = try JSONDecoder().decode(TimeRemapTrack.self, from: data)
        XCTAssertEqual(old.curveStyle, .proAE)
        XCTAssertTrue(old.simplePoints.isEmpty)
        XCTAssertNil(old.simplePresetID)
        XCTAssertNil(old.sourceHead)
        var l = clip()
        l.applyTrack(.init(mode: .speedRamp, simplePoints: SpeedTemplate.hero.points))
        XCTAssertEqual(try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(l)), l)
    }
}
