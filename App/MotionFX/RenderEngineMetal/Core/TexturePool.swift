import Foundation

#if canImport(Metal)
import Metal
#if os(iOS)
import os
#endif

/// 供跨 actor（MediaDecodeActor / ExportBakeActor / RenderActor）安全傳遞唯讀或獨佔寫入 MTLTexture 之封裝。
public struct SendableTextureBox: @unchecked Sendable {
    public let texture: any MTLTexture

    // Retain the backing CVMetalTexture and pixel buffer for uncached previews.
    private let backing: AnyObject?
    public init(_ texture: any MTLTexture, retaining backing: AnyObject? = nil) {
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
        maxPoolBytes: Int64 = 512 * 1024 * 1024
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
    ) -> any MTLTexture {
        let safeW = max(1, width)
        let safeH = max(1, height)
        let key = TextureKey(width: safeW, height: safeH, pixelFormat: pixelFormat, usage: usage)

        lock.lock()
        if var list = buckets[key], let reused = list.popLast() {
            buckets[key] = list
            estimatedCachedBytes -= Self.estimateBytes(width: safeW, height: safeH, format: pixelFormat)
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
        guard let texture = device.makeTexture(descriptor: desc) else {
            preconditionFailure("Failed to allocate MTLTexture \(safeW)x\(safeH)")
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
        let bytes = Self.estimateBytes(width: texture.width, height: texture.height, format: texture.pixelFormat)
        if estimatedCachedBytes + bytes > maxPoolBytes {
            purgeHalf()
        }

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
        for (key, list) in buckets where list.count > 1 {
            let trimmed = Array(list.suffix(list.count / 2))
            buckets[key] = trimmed
        }
        recomputeEstimatedBytes()
    }

    private func recomputeEstimatedBytes() {
        var total: Int64 = 0
        for (key, list) in buckets {
            let format = MTLPixelFormat(rawValue: key.pixelFormatRaw) ?? .rgba16Float
            total += Int64(list.count) * Self.estimateBytes(width: key.width, height: key.height, format: format)
        }
        estimatedCachedBytes = total
    }

    private static func estimateBytes(width: Int, height: Int, format: MTLPixelFormat) -> Int64 {
        let bpp: Int64
        switch format {
        case .rgba16Float: bpp = 8
        case .rg16Float, .depth32Float, .bgra8Unorm, .rgba8Unorm: bpp = 4
        case .rgba32Float: bpp = 16
        default: bpp = 8
        }
        return Int64(width) * Int64(height) * bpp
    }
}
#endif
