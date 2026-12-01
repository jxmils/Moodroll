import CoreGraphics
import Foundation
import Vision

/// The six tone numbers Moodroll compares. All come from the Lab pixels of a small copy of the image.
struct Tone: Codable, Hashable, Sendable {
    /// Mean lightness, 0 (black) ... 100 (white).
    var brightness: Double
    /// Spread of lightness: low is soft and flat, high is punchy.
    var contrast: Double
    /// Mean colourfulness: low is muted, high is vivid.
    var saturation: Double
    /// Mean b*: positive is warm (yellow/orange), negative is cool (blue).
    var warmth: Double
    /// Mean a*: positive leans pink/magenta, negative leans green.
    var tint: Double
    /// Lightness of the darkest 5%: high means faded, lifted blacks (a film look).
    var shadows: Double

    var vector: [Double] { [brightness, contrast, saturation, warmth, tint, shadows] }

    init(brightness: Double, contrast: Double, saturation: Double, warmth: Double, tint: Double, shadows: Double) {
        self.brightness = brightness; self.contrast = contrast; self.saturation = saturation
        self.warmth = warmth; self.tint = tint; self.shadows = shadows
    }

    init(vector v: [Double]) {
        self.init(brightness: v[0], contrast: v[1], saturation: v[2], warmth: v[3], tint: v[4], shadows: v[5])
    }

    /// The smallest spread Moodroll assumes for each number, so a board of near-identical images is not impossibly strict.
    static let spreadFloor: [Double] = [7, 4.5, 5, 4, 3, 5]
    static let names = ["brightness", "contrast", "saturation", "warmth", "tint", "shadows"]
}

/// Everything Moodroll knows about one image.
struct ImageSignature: Codable, Hashable, Sendable {
    var tone: Tone
    var palette: [Swatch]
    /// Unit-length Vision feature print (what is in the picture and how it is framed). Nil if Vision was unavailable.
    var featurePrint: [Float]?
    /// Apple's aesthetics score, -1 ... 1. Nil if unavailable.
    var quality: Double?
    /// Vision thinks this is a utility image: a screenshot, receipt, document or similar.
    var isUtility: Bool

    func featureDistance(to other: ImageSignature) -> Double? {
        guard let a = featurePrint, let b = other.featurePrint else { return nil }
        return ImageSignature.distance(a, b)
    }

    /// Euclidean distance between two feature prints of the same length.
    static func distance(_ a: [Float], _ b: [Float]) -> Double? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        var sum: Float = 0
        for i in a.indices { let d = a[i] - b[i]; sum += d * d }
        return Double(sum.squareRoot())
    }
}

enum ImageAnalyzer {
    /// Side of the small copy the colour statistics are taken from.
    static let sampleSide = 64

    /// Lab pixels of `image` drawn at `side` x `side` (aspect ignored; it does not change colour statistics much).
    static func labPixels(of image: CGImage, side: Int = sampleSide) -> [LabColor] {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }
        // A table turns each 8-bit channel into linear light once, instead of per pixel.
        var pixels: [LabColor] = []
        pixels.reserveCapacity(side * side)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let t = LabColor.linearTable
            pixels.append(LabColor.fromLinear(r: t[Int(bytes[i])], g: t[Int(bytes[i + 1])], b: t[Int(bytes[i + 2])]))
        }
        return pixels
    }

    static func tone(of pixels: [LabColor]) -> Tone {
        let lightness = pixels.map(\.l)
        let sorted = lightness.sorted()
        let p5 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count / 20)]
        return Tone(brightness: lightness.mean, contrast: lightness.standardDeviation,
                    saturation: pixels.map(\.chroma).mean, warmth: pixels.map(\.b).mean,
                    tint: pixels.map(\.a).mean, shadows: p5)
    }

    static func palette(of pixels: [LabColor], k: Int = 5) -> [Swatch] {
        // Bin first (4 L units x 6 a/b units) so k-means runs on a few hundred weighted points, not 4,096 pixels.
        var bins: [Int: (LabColor, Double)] = [:]
        for p in pixels {
            let key = Int((p.l / 4).rounded()) &* 1_000_003 &+ Int((p.a / 6).rounded()) &* 1_009 &+ Int((p.b / 6).rounded())
            if let existing = bins[key] {
                let w = existing.1 + 1
                bins[key] = (LabColor(l: existing.0.l + (p.l - existing.0.l) / w, a: existing.0.a + (p.a - existing.0.a) / w,
                                      b: existing.0.b + (p.b - existing.0.b) / w), w)
            } else {
                bins[key] = (p, 1)
            }
        }
        let points = bins.sorted { $0.key < $1.key }.map(\.value)
        return Palette.cluster(points, k: k)
    }

    /// Colour-only signature (no Vision). Fast and fully deterministic; the self-test leans on it.
    static func colorSignature(of image: CGImage) -> ImageSignature {
        let pixels = labPixels(of: image)
        return ImageSignature(tone: tone(of: pixels), palette: palette(of: pixels), featurePrint: nil, quality: nil, isUtility: false)
    }

    /// Full signature: colour plus Vision's feature print and aesthetics score.
    static func signature(of image: CGImage, useVision: Bool = true) async -> ImageSignature {
        var signature = colorSignature(of: image)
        guard useVision else { return signature }
        if let print = try? await GenerateImageFeaturePrintRequest().perform(on: image) {
            signature.featurePrint = unitVector(print)
        }
        if let scores = try? await CalculateImageAestheticsScoresRequest().perform(on: image) {
            signature.quality = Double(scores.overallScore)
            signature.isUtility = scores.isUtility
        }
        return signature
    }

    static func unitVector(_ print: FeaturePrintObservation) -> [Float]? {
        var values: [Float]
        switch print.elementType {
        case .float:
            values = print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(print.elementCount)) }
        case .double:
            values = print.data.withUnsafeBytes { $0.bindMemory(to: Double.self).prefix(print.elementCount).map { Float($0) } }
        @unknown default:
            return nil
        }
        let norm = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 0 else { return nil }
        for i in values.indices { values[i] /= norm }
        return values
    }
}
