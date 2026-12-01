import Foundation

/// A colour in CIE L*a*b* (D65). L is 0...100; a and b are roughly -128...127.
struct LabColor: Codable, Hashable, Sendable {
    var l: Double
    var a: Double
    var b: Double

    var chroma: Double { (a * a + b * b).squareRoot() }

    /// CIE76 distance. Simple, and good enough to compare palettes.
    func distance(to other: LabColor) -> Double {
        let dl = l - other.l, da = a - other.a, db = b - other.b
        return (dl * dl + da * da + db * db).squareRoot()
    }

    static func fromSRGB(r: Double, g: Double, b: Double) -> LabColor {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return fromLinear(r: linear(r), g: linear(g), b: linear(b))
    }

    /// From linear-light sRGB 0...1.
    static func fromLinear(r lr: Double, g lg: Double, b lb: Double) -> LabColor {
        let x = (0.4124564 * lr + 0.3575761 * lg + 0.1804375 * lb) / 0.95047
        let y = (0.2126729 * lr + 0.7151522 * lg + 0.0721750 * lb)
        let z = (0.0193339 * lr + 0.1191920 * lg + 0.9503041 * lb) / 1.08883
        func f(_ t: Double) -> Double { t > 216.0 / 24389.0 ? cbrt(t) : (24389.0 / 27.0 * t + 16) / 116 }
        let fx = f(x), fy = f(y), fz = f(z)
        return LabColor(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    /// Linear light for each 8-bit sRGB level, so pixels skip the power function.
    static let linearTable: [Double] = (0...255).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Back to sRGB 0...1, clamped. Used to draw palette swatches.
    var srgb: (r: Double, g: Double, b: Double) {
        let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        func finv(_ t: Double) -> Double { let t3 = t * t * t; return t3 > 216.0 / 24389.0 ? t3 : (116 * t - 16) / (24389.0 / 27.0) }
        let x = finv(fx) * 0.95047, y = finv(fy), z = finv(fz) * 1.08883
        let lr = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z
        let lg = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z
        let lb = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        func gamma(_ c: Double) -> Double {
            let v = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return min(1, max(0, v))
        }
        return (gamma(lr), gamma(lg), gamma(lb))
    }
}

/// One colour of a palette and the share of the image it covers.
struct Swatch: Codable, Hashable, Sendable {
    var color: LabColor
    var weight: Double
}

enum Palette {
    /// Weighted k-means in Lab with a deterministic farthest-point start, so the same pixels always give the same palette.
    static func cluster(_ points: [(LabColor, Double)], k: Int, iterations: Int = 12) -> [Swatch] {
        let points = points.filter { $0.1 > 0 }
        guard !points.isEmpty else { return [] }
        let k = min(k, points.count)
        // Start from the heaviest point, then repeatedly add the point farthest from all centres.
        var centres = [points.max { $0.1 < $1.1 }!.0]
        while centres.count < k {
            let next = points.max { lhs, rhs in
                centres.map { lhs.0.distance(to: $0) }.min()! < centres.map { rhs.0.distance(to: $0) }.min()!
            }!.0
            if centres.contains(next) { break }
            centres.append(next)
        }
        var assignment = [Int](repeating: 0, count: points.count)
        for _ in 0..<iterations {
            for (i, p) in points.enumerated() {
                var best = 0, bestD = Double.infinity
                for (c, centre) in centres.enumerated() {
                    let d = p.0.distance(to: centre)
                    if d < bestD { bestD = d; best = c }
                }
                assignment[i] = best
            }
            var sums = [(Double, Double, Double, Double)](repeating: (0, 0, 0, 0), count: centres.count)
            for (i, p) in points.enumerated() {
                let c = assignment[i], w = p.1
                sums[c].0 += p.0.l * w; sums[c].1 += p.0.a * w; sums[c].2 += p.0.b * w; sums[c].3 += w
            }
            for c in centres.indices where sums[c].3 > 0 {
                centres[c] = LabColor(l: sums[c].0 / sums[c].3, a: sums[c].1 / sums[c].3, b: sums[c].2 / sums[c].3)
            }
        }
        var weights = [Double](repeating: 0, count: centres.count)
        for (i, p) in points.enumerated() { weights[assignment[i]] += p.1 }
        let total = weights.reduce(0, +)
        return zip(centres, weights)
            .filter { $0.1 > 0 }
            .map { Swatch(color: $0.0, weight: $0.1 / total) }
            .sorted { $0.weight > $1.weight }
    }

    /// How far one palette is from another, in Lab units: the weighted mean distance from each colour of `a`
    /// to its nearest colour in `b`, averaged with the same the other way round.
    static func distance(_ a: [Swatch], _ b: [Swatch]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 100 }
        func oneWay(_ x: [Swatch], _ y: [Swatch]) -> Double {
            x.reduce(0) { sum, s in sum + s.weight * y.map { s.color.distance(to: $0.color) }.min()! }
        }
        return (oneWay(a, b) + oneWay(b, a)) / 2
    }
}

extension Array where Element == Double {
    var mean: Double { isEmpty ? 0 : reduce(0, +) / Double(count) }
    var standardDeviation: Double {
        guard count > 1 else { return 0 }
        let m = mean
        return (map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(count - 1)).squareRoot()
    }
    var median: Double {
        guard !isEmpty else { return 0 }
        let s = sorted(), mid = s.count / 2
        return s.count % 2 == 0 ? (s[mid - 1] + s[mid]) / 2 : s[mid]
    }
}
