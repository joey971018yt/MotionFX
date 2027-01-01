import Foundation

#if canImport(Metal)
import Metal
#if os(iOS)
import os
#endif

/// 供跨 actor（MediaDecodeActor / ExportBakeActor / RenderActor）安全傳遞唯讀或獨佔寫入 MTLTexture 之封裝。
public struct SendableTextureBox: @unchecked Sendable {
    public let texture: any MTLTexture
    // NV12 stores luma in texture and interleaved CbCr here. The frame owns both CV bindings.
    var chroma: (any MTLTexture)?
    var yuvCoefficients = SIMD4<Float>.zero
    var decoderStatus: String?
    // Per-render auxiliary inputs, keyed by effect instance. Never mutate cached boxes.
    var auxiliary: [UUID: [SendableTextureBox]] = [:]

    // Keep Core Video's binding alive independently of the decoder LRU.
    var hasRetainedBacking: Bool { backing != nil }
    let presentationDrawable: (any MTLDrawable)?
    private let backing: AnyObject?
    public init(_ texture: any MTLTexture, retaining backing: AnyObject? = nil,
                presenting drawable: (any MTLDrawable)? = nil) {
        self.presentationDrawable = drawable
        self.backing = backing
        self.texture = texture
    }
}

/// 分桶快取鍵值（避免每幀重複配置與釋放 MTLTexture 造成記憶體碎片與掉幀）。
public struct TextureKey: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public let pixelFormatRaw: UInt
    public let usageRaw: UInt

    public init(width: Int, height: Int, pixelFormat: MTLPixelFormat, usage: MTLTextureUsage) {
        self.width = width
        self.height = height
        self.pixelFormatRaw = pixelFormat.rawValue
        self.usageRaw = usage.rawValue
    }
}

/// 統一 FP16 紋理複用池，搭配 Jetsam 可用記憶體監控自動釋放閒置資源。
public final class TexturePool: @unchecked Sendable {
    private let device: any MTLDevice
    private let lock = NSLock()
    private var buckets: [TextureKey: [any MTLTexture]] = [:]
    private let maxCachedPerBucket: Int
    private var estimatedCachedBytes: Int64 = 0
    private let maxPoolBytes: Int64

    public init(
        device: any MTLDevice,
        maxCachedPerBucket: Int = 6,
        maxPoolBytes: Int64 = 192 * 1024 * 1024
    ) {
        self.device = device
        self.maxCachedPerBucket = max(1, maxCachedPerBucket)
        self.maxPoolBytes = maxPoolBytes
    }

    public func checkout(
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat = .rgba16Float,
        usage: MTLTextureUsage = [.shaderRead, .shaderWrite, .renderTarget]
    ) throws -> any MTLTexture {
        let safeW = max(1, width)
        let safeH = max(1, height)
        let key = TextureKey(width: safeW, height: safeH, pixelFormat: pixelFormat, usage: usage)

        lock.lock()
        if var list = buckets[key], let reused = list.popLast() {
            buckets[key] = list
            estimatedCachedBytes -= Int64(reused.allocatedSize)
            lock.unlock()
            return reused
        }
        lock.unlock()

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: safeW,
            height: safeH,
            mipmapped: false
        )
        desc.usage = usage
        desc.storageMode = .private
        if isUnderMemoryPressure() { purgeUnused() }
        if let texture = device.makeTexture(descriptor: desc) { return texture }
        purgeUnused()
        guard let texture = device.makeTexture(descriptor: desc) else {
            throw LayerTextureError.textureAllocationFailed(width: safeW, height: safeH)
        }
        return texture
    }

    public func recycle(_ texture: any MTLTexture) {
        lock.lock()
        defer { lock.unlock() }
        if isUnderMemoryPressure() {
            buckets.removeAll()
            estimatedCachedBytes = 0
            return
        }
        let key = TextureKey(
            width: texture.width,
            height: texture.height,
            pixelFormat: texture.pixelFormat,
            usage: texture.usage
        )
        let bytes = Int64(texture.allocatedSize)
        guard bytes <= maxPoolBytes else { return }
        if estimatedCachedBytes + bytes > maxPoolBytes { purgeHalf() }
        guard estimatedCachedBytes + bytes <= maxPoolBytes else { return }

        var list = buckets[key] ?? []
        guard list.count < maxCachedPerBucket else { return }
        list.append(texture)
        buckets[key] = list
        estimatedCachedBytes += bytes
    }

    public func purgeUnused() {
        lock.lock()
        defer { lock.unlock() }
        buckets.removeAll()
        estimatedCachedBytes = 0
    }

    public func availableMemoryBytes() -> UInt64 {
        #if os(iOS)
        return UInt64(os_proc_available_memory())
        #else
        return 2 * 1024 * 1024 * 1024
        #endif
    }

    public func isUnderMemoryPressure() -> Bool {
        availableMemoryBytes() < 300 * 1024 * 1024
    }

    private func purgeHalf() {
        for (key, list) in buckets {
            let keep = list.count / 2
            for item in list.dropLast(keep) { estimatedCachedBytes -= Int64(item.allocatedSize) }
            buckets[key] = keep == 0 ? nil : Array(list.suffix(keep))
        }
    }
}
#endif
