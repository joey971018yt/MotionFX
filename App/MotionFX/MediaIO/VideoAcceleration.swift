import Foundation
@preconcurrency import AVFoundation
@preconcurrency import VideoToolbox

enum VideoAcceleration: String, CaseIterable {
    case automatic, hardware, software
    static let key = "motionfx.videoAcceleration"
    static let monitorKey = "motionfx.showPerformance"
    static let prefetchKey = "motionfx.readAhead"
    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .automatic
    }
    var title: String {
        switch self {
        case .automatic: "系統自動"
        case .hardware: "硬體優先"
        case .software: "軟體優先"
        }
    }
}

private func engine(_ session: VTSession, property: CFString) -> String {
    var value: CFTypeRef?
    let code = withUnsafeMutablePointer(to: &value) { VTSessionCopyProperty(session, key: property, allocator: nil, valueOut: $0) }
    guard code == noErr,
          let enabled = value as? Bool else { return "未回報" }
    return enabled ? "硬體" : "軟體"
}

// VideoToolbox callbacks may run on another thread. Read only after synchronization.
private final class Output<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?
    func put(_ v: T?) { lock.withLock { value = v } }
    func get() -> T? { lock.withLock { value } }
}

/// One sequential compressed reader per asset. Keep B frames in presentation order.
final class PreferredDecoder {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let session: VTDecompressionSession
    private var pending: [(Double,CVPixelBuffer)] = []
    private(set) var last = -Double.infinity
    var status: String { engine(session, property: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder) }

    init?(asset: AVAsset, track: AVAssetTrack, format: CMFormatDescription, start: Double,
          mode: VideoAcceleration, pixelFormat: OSType) {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start,preferredTimescale: 600), duration: .positiveInfinity)
        let specification = mode == .hardware
            ? [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true]
            : [kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: false]
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: pixelFormat,
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String:Any]]
        var vt: VTDecompressionSession?
        let creation = VTDecompressionSessionCreate(allocator: nil, formatDescription: format,
            decoderSpecification: specification as CFDictionary, imageBufferAttributes: attrs as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &vt)
        guard creation == noErr, let vt,
            reader.startReading() else { return nil }
        self.reader = reader
        self.output = output
        session = vt
    }

    deinit { reader.cancelReading(); VTDecompressionSessionInvalidate(session) }

    func frame(at target: Double) -> CVPixelBuffer? {
        let threshold = target - 1.0/600
        pending.removeAll { $0.0 < threshold }
        // A compressed seek may include sync-frame preroll. Bound work and fall back
        // to the system reader if the GOP cannot be decoded from the supplied samples.
        for _ in 0..<180 {
            if Task.isCancelled { return nil }
            if let first = pending.min(by: { $0.0 < $1.0 }), first.0 <= target + 0.0017 { break }
            guard let sample = output.copyNextSampleBuffer() else { break }
            // AVAssetReader may emit empty timing markers before compressed frames.
            if sample.numSamples == 0 || sample.dataBuffer == nil { continue }
            let pts = sample.presentationTimeStamp.seconds
            guard pts.isFinite else { return nil }
            let result = Output<CVPixelBuffer>()
            let code = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
                status, _, image, _, _ in
                if status == noErr { result.put(image) }
            }
            guard code == noErr else { return nil }
            if pts >= threshold, let image = result.get() { pending.append((pts,image)) }
            let dts = sample.decodeTimeStamp.seconds
            if !pending.isEmpty && (!dts.isFinite || dts >= target || pending.count >= 8) { break }
        }
        guard let index = pending.indices.min(by: { pending[$0].0 < pending[$1].0 }) else { return nil }
        let frame = pending.remove(at: index)
        last = frame.0
        return frame.1
    }
}

/// Pass compressed samples to AVAssetWriter for muxing. No frame reordering so
/// audio interleaving, cancellation and backpressure remain under the writer's control.
final class PreferredEncoder {
    private let session: VTCompressionSession
    let pool: CVPixelBufferPool
    let duration: CMTime
    var status: String { engine(session, property: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder) }

    init?(settings: [String: Any], attributes: [String: Any], mode: VideoAcceleration) {
        guard mode != .automatic, let codec = settings[AVVideoCodecKey] as? AVVideoCodecType,
              let w = settings[AVVideoWidthKey] as? Int, let h = settings[AVVideoHeightKey] as? Int,
              let compression = settings[AVVideoCompressionPropertiesKey] as? [String: Any],
              let fps = compression[AVVideoExpectedSourceFrameRateKey] as? Double, fps > 0 else { return nil }
        let spec = mode == .hardware
            ? [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
            : [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: false]
        var vt: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h),
                codecType: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                encoderSpecification: spec as CFDictionary, imageBufferAttributes: attributes as CFDictionary,
                compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &vt) == noErr,
              let vt else { return nil }
        var properties: [CFString:Any] = [kVTCompressionPropertyKey_AllowFrameReordering:false,
            kVTCompressionPropertyKey_ExpectedFrameRate:fps]
        properties[kVTCompressionPropertyKey_AverageBitRate] = compression[AVVideoAverageBitRateKey]
        properties[kVTCompressionPropertyKey_MaxKeyFrameInterval] = compression[AVVideoMaxKeyFrameIntervalKey]
        properties[kVTCompressionPropertyKey_ProfileLevel] = compression[AVVideoProfileLevelKey]
        if let color = settings[AVVideoColorPropertiesKey] as? [String:String] {
            properties[kVTCompressionPropertyKey_ColorPrimaries] = color[AVVideoColorPrimariesKey]
            properties[kVTCompressionPropertyKey_TransferFunction] = color[AVVideoTransferFunctionKey]
            properties[kVTCompressionPropertyKey_YCbCrMatrix] = color[AVVideoYCbCrMatrixKey]
        }
        guard VTSessionSetProperties(vt,propertyDictionary: properties as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(vt) == noErr,
              let pool = VTCompressionSessionGetPixelBufferPool(vt) else {
            VTCompressionSessionInvalidate(vt)
            return nil
        }
        self.pool = pool
        self.session = vt
        duration = CMTime(seconds: 1/fps,preferredTimescale: 60000)
    }
    deinit { VTCompressionSessionInvalidate(session) }

    // MP4 passthrough needs a format description before startWriting. Discard
    // the probe sample, then force the first real picture to be independent.
    func formatHint() -> CMFormatDescription? {
        var image: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &image) == noErr, let image else { return nil }
        CVPixelBufferLockBaseAddress(image, [])
        let planes = CVPixelBufferGetPlaneCount(image)
        if planes == 0, let base = CVPixelBufferGetBaseAddress(image) {
            memset(base,0,CVPixelBufferGetBytesPerRow(image)*CVPixelBufferGetHeight(image))
        }
        for i in 0..<planes {
            if let base = CVPixelBufferGetBaseAddressOfPlane(image,i) {
                memset(base,0,CVPixelBufferGetBytesPerRowOfPlane(image,i)*CVPixelBufferGetHeightOfPlane(image,i))
            }
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        return encode(image,pts: CMTimeSubtract(.zero,duration))?.formatDescription
    }

    func encode(_ buffer: CVPixelBuffer, pts: CMTime) -> CMSampleBuffer? {
        let result = Output<CMSampleBuffer>()
        let code = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: pts,
            duration: duration, frameProperties: pts == .zero ? [kVTEncodeFrameOptionKey_ForceKeyFrame:true] as CFDictionary : nil, infoFlagsOut: nil) { status, _, sample in
                if status == noErr { result.put(sample) }
            }
        guard code == noErr, VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: pts) == noErr else { return nil }
        return result.get()
    }
}

final class VideoSink {
    let input: AVAssetWriterInput
    private let system: AVAssetWriterInputPixelBufferAdaptor?
    private let encoder: PreferredEncoder?
    var pixelBufferPool: CVPixelBufferPool? { encoder?.pool ?? system?.pixelBufferPool }

    init(settings: [String:Any], attributes: [String:Any]) {
        let mode = VideoAcceleration.current
        let candidate = PreferredEncoder(settings: settings,attributes: attributes,mode: mode)
        let hint = candidate?.formatHint()
        let codec = hint != nil ? candidate : nil
        encoder = codec
        let input = AVAssetWriterInput(mediaType: .video,outputSettings: codec == nil ? settings : nil,sourceFormatHint: hint)
        input.expectsMediaDataInRealTime = false
        self.input = input
        system = codec == nil ? AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: attributes) : nil
        MediaMetrics.shared.setEncoder(codec?.status ?? (mode == .automatic ? "系統自動" : "系統回退"))
    }

    func append(_ buffer: CVPixelBuffer, withPresentationTime time: CMTime) -> Bool {
        if let system { return system.append(buffer,withPresentationTime: time) }
        guard let encoder, let sample = encoder.encode(buffer,pts: time) else { return false }
        return input.append(sample)
    }
}

final class MediaMetrics: @unchecked Sendable {
    static let shared = MediaMetrics()
    private let lock = NSLock()
    private var frames: [Double] = []
    private var gpuMS = 0.0
    private var decoding = "—"
    private var encoding = "—"
    private var cache = 0.0
    func presented(_ time: Double) {
        guard time > 0 else { return }
        lock.withLock {
            frames.removeAll { $0 < time-1 }
            frames.append(time)
        }
    }
    func rendered(_ duration: Double, sources: [UUID:SendableTextureBox], cached: Int64) {
        let states = Set(sources.values.compactMap { source in
            source.decoderStatus.map { $0 + (source.chroma == nil ? " RGB" : " NV12") }
        })
        lock.withLock {
            gpuMS = duration * 1000
            decoding = states.isEmpty ? "—" : states.sorted().joined(separator: " / ")
            cache = Double(cached)/1048576
        }
    }
    func setEncoder(_ value: String) { lock.withLock { encoding = value } }
    var encoder: String { lock.withLock { encoding } }
    func report(now: Double, playing: Bool) -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info)/MemoryLayout<integer_t>.stride)
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self,capacity: Int(count)) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        let memory = code == KERN_SUCCESS ? String(format: "%.0f", Double(info.phys_footprint)/1048576) : "—"
        return lock.withLock {
            let fps = frames.filter { $0 > now-1 }.count
            let pace = playing ? "\(fps) FPS" : "暫停"
            return pace + String(format:"  GPU %.2f ms",gpuMS)
                + "\n記憶體 \(memory) MiB  快取 " + String(format:"%.0f MiB",cache)
                + "\n解碼 \(decoding)  最近編碼 \(encoding)"
        }
    }
}
