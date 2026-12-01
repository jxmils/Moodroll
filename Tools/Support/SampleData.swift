import CoreGraphics
import Foundation

/// Deterministic random numbers, so every run draws the same sample photos.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// A colour look for synthetic photos: sky top, sky bottom, ground, a light, and an accent object.
struct SampleLook {
    var name: String
    var colors: [UInt32]

    static let warmBeige = SampleLook(name: "warm beige", colors: [0xE9DCCB, 0xD8C2A6, 0xB89A78, 0xF4E7D3, 0x8C6B4F])
    static let goldenHour = SampleLook(name: "golden hour", colors: [0xF2C38B, 0xE59A62, 0x7A4E36, 0xFFE2B0, 0x4A3226])
    static let coolBlue = SampleLook(name: "cool blue", colors: [0x9EC3E6, 0x5E8FC4, 0x2D4A6B, 0xE8F2FB, 0x1F3550])
    static let neonNight = SampleLook(name: "neon night", colors: [0x1B0B3A, 0x3A0F6B, 0x0A0A14, 0xFF2BD6, 0x18E6FF])
    static let greenery = SampleLook(name: "greenery", colors: [0xBFE3B4, 0x7FB86E, 0x2F5A2A, 0xF0F7D8, 0x3E7D35])
    static let darkMoody = SampleLook(name: "dark moody", colors: [0x2A2522, 0x3B322C, 0x15110F, 0x6E5A48, 0x0C0A09])
}

enum SyntheticPhoto {
    static func srgb(_ hex: UInt32, _ jitter: Double = 0, _ rng: inout SeededRandom) -> CGColor {
        func c(_ shift: UInt32) -> CGFloat {
            let base = Double((hex >> shift) & 0xFF) / 255
            return CGFloat(min(1, max(0, base + Double.random(in: -jitter...jitter, using: &rng))))
        }
        return CGColor(srgbRed: c(16), green: c(8), blue: c(0), alpha: 1)
    }

    /// A soft landscape-like picture in `look`'s colours. Different seeds move the horizon, light and objects.
    static func make(_ look: SampleLook, seed: UInt64, width: Int = 600, height: Int = 750) -> CGImage {
        var rng = SeededRandom(seed)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let horizon = h * CGFloat(Double.random(in: 0.28...0.55, using: &rng))
        let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                             colors: [srgb(look.colors[0], 0.04, &rng), srgb(look.colors[1], 0.04, &rng)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: horizon), options: [.drawsAfterEndLocation])
        // The light: a soft disc above the horizon.
        let r = w * CGFloat(Double.random(in: 0.08...0.16, using: &rng))
        let center = CGPoint(x: w * CGFloat(Double.random(in: 0.2...0.8, using: &rng)), y: horizon + h * CGFloat(Double.random(in: 0.12...0.3, using: &rng)))
        let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [srgb(look.colors[3], 0.03, &rng), srgb(look.colors[3], 0.03, &rng).copy(alpha: 0)!] as CFArray, locations: [0.35, 1])!
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: r * 2.2, options: [])
        // Ground with a gentle hill.
        ctx.setFillColor(srgb(look.colors[2], 0.05, &rng))
        let ground = CGMutablePath()
        ground.move(to: CGPoint(x: 0, y: 0))
        ground.addLine(to: CGPoint(x: 0, y: horizon))
        ground.addQuadCurve(to: CGPoint(x: w, y: horizon * CGFloat(Double.random(in: 0.8...1.15, using: &rng))),
                            control: CGPoint(x: w * 0.5, y: horizon * CGFloat(Double.random(in: 1.0...1.35, using: &rng))))
        ground.addLine(to: CGPoint(x: w, y: 0))
        ctx.addPath(ground); ctx.fillPath()
        // A few objects in the accent colour.
        for _ in 0..<Int.random(in: 1...3, using: &rng) {
            ctx.setFillColor(srgb(look.colors[4], 0.05, &rng))
            let ow = w * CGFloat(Double.random(in: 0.06...0.2, using: &rng)), oh = h * CGFloat(Double.random(in: 0.1...0.35, using: &rng))
            let ox = w * CGFloat(Double.random(in: 0.05...0.85, using: &rng))
            ctx.addPath(CGPath(roundedRect: CGRect(x: ox, y: horizon * 0.6, width: ow, height: oh), cornerWidth: ow * 0.3, cornerHeight: ow * 0.3, transform: nil))
            ctx.fillPath()
        }
        return ctx.makeImage()!
    }

    /// A screenshot-like picture: white page, grey text bars.
    static func document(seed: UInt64) -> CGImage {
        var rng = SeededRandom(seed)
        let ctx = CGContext(data: nil, width: 600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 1000))
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.22, alpha: 1))
        var y: CGFloat = 920
        while y > 60 { ctx.fill(CGRect(x: 40, y: y, width: CGFloat(Int.random(in: 300...520, using: &rng)), height: 14)); y -= 34 }
        return ctx.makeImage()!
    }
}

/// An in-memory photo library for the self-test and the screen renders.
final class SamplePhotoSource: PhotoSource, @unchecked Sendable {
    struct Entry { var image: CGImage; var created: Date }
    var entries: [String: Entry] = [:]
    var order: [String] = []
    var grantedAccess: PhotoAccess = .full
    private(set) var saved: [CGImage] = []
    private let lock = NSLock()

    func add(_ id: String, _ image: CGImage, created: Date) {
        lock.withLock {
            entries[id] = Entry(image: image, created: created)
            order.append(id)
        }
    }

    func access() -> PhotoAccess { grantedAccess }
    func requestAccess() async -> PhotoAccess { grantedAccess }

    func photos(in range: ScanRange, limit: Int) async -> [PhotoRef] {
        let since = range.since(Date(timeIntervalSince1970: 1_796_000_000))
        return lock.withLock { order.compactMap { id -> PhotoRef? in
            guard let e = entries[id] else { return nil }
            if let since, e.created < since { return nil }
            return PhotoRef(id: id, created: e.created, modified: e.created)
        }
        .sorted { $0.created! > $1.created! }
        .prefix(limit).map { $0 } }
    }

    func image(id: String, maxSide: Int) async -> CGImage? {
        let image = lock.withLock { entries[id]?.image }
        return image.map { ImageFile.resized($0, maxSide: maxSide) }
    }

    func save(_ images: [CGImage]) async throws -> [String] {
        lock.withLock {
            saved.append(contentsOf: images)
            return images.indices.map { "saved-\(saved.count - images.count + $0)" }
        }
    }
}
