import Foundation

/// What a mood board looks like, learned from its images.
struct AestheticProfile: Codable, Hashable, Sendable {
    var toneMean: [Double]
    var toneSpread: [Double]
    var palette: [Swatch]
    /// Feature prints of the board's images, for "does it show the same kind of thing".
    var featurePrints: [[Float]]
    /// Typical feature-print distance between two board images; candidates are judged against it.
    var featureReference: Double
    var imageCount: Int

    var tone: Tone { Tone(vector: toneMean) }

    init?(signatures: [ImageSignature]) {
        guard !signatures.isEmpty else { return nil }
        let vectors = signatures.map(\.tone.vector)
        toneMean = (0..<6).map { i in vectors.map { $0[i] }.mean }
        toneSpread = (0..<6).map { i in max(vectors.map { $0[i] }.standardDeviation, Tone.spreadFloor[i]) }
        // Pool every image's palette (each image counts equally) and cluster again for the board palette.
        let pooled = signatures.flatMap { s in s.palette.map { ($0.color, $0.weight) } }
        palette = Palette.cluster(pooled, k: 6)
        featurePrints = signatures.compactMap(\.featurePrint)
        var pairwise: [Double] = []
        for i in signatures.indices {
            for j in signatures.indices where j > i {
                if let d = signatures[i].featureDistance(to: signatures[j]) { pairwise.append(d) }
            }
        }
        featureReference = pairwise.isEmpty ? AestheticProfile.defaultFeatureReference : max(pairwise.median, 0.35)
        imageCount = signatures.count
    }

    static let defaultFeatureReference = 0.9

    /// Short words that describe the look, e.g. ["Warm", "Muted", "Airy", "Soft"].
    var words: [String] {
        let t = tone
        var out: [String] = []
        if t.warmth > 9 { out.append("Warm") } else if t.warmth < -4 { out.append("Cool") } else { out.append("Neutral") }
        if t.saturation < 14 { out.append("Muted") } else if t.saturation > 32 { out.append("Vivid") } else { out.append("Natural colour") }
        if t.brightness > 66 { out.append("Airy") } else if t.brightness < 38 { out.append("Moody") } else { out.append("Balanced light") }
        if t.contrast < 16 { out.append("Soft") } else if t.contrast > 27 { out.append("Punchy") }
        if t.shadows > 22 { out.append("Faded") }
        return out
    }
}

/// How much each part of the match counts. `subject` slides weight between colour/tone and what is in the photo.
struct MatchWeights: Codable, Hashable, Sendable {
    /// 0 = only the look (colour and tone), 1 = mostly what is in the picture.
    /// 0.6 was best on a held-out test of five real Are.na aesthetics (mean AUC 0.95, see Tools/calibrate).
    var subject: Double = 0.6

    var palette: Double { 0.45 * (1 - subject) }
    var tone: Double { 0.45 * (1 - subject) }
    var content: Double { 0.9 * subject }
    var quality: Double { 0.05 }
}

/// One camera-roll photo scored against a board.
struct Match: Hashable, Sendable, Identifiable {
    var id: String
    var score: Double
    var paletteScore: Double
    var toneScore: Double
    var contentScore: Double?
    var qualityScore: Double?
    var reasons: [String]
    var date: Date?

    var percent: Int { Int((score * 100).rounded()) }
}

enum Matcher {
    static func toneScore(_ tone: Tone, profile: AestheticProfile) -> Double {
        let v = tone.vector
        var sum = 0.0
        for i in v.indices {
            let z = (v[i] - profile.toneMean[i]) / profile.toneSpread[i]
            sum += z * z
        }
        // Mean squared z-score across the six numbers; 1 z on every number gives ~0.78.
        return exp(-0.25 * sum / Double(v.count))
    }

    static func paletteScore(_ palette: [Swatch], profile: AestheticProfile) -> Double {
        exp(-Palette.distance(palette, profile.palette) / 16)
    }

    /// 1 when the photo is as close to its nearest board images as board images are to each other; falls off beyond.
    static func contentScore(_ signature: ImageSignature, profile: AestheticProfile) -> Double? {
        guard let print = signature.featurePrint, !profile.featurePrints.isEmpty else { return nil }
        let distances = profile.featurePrints.compactMap { ImageSignature.distance(print, $0) }.sorted()
        guard !distances.isEmpty else { return nil }
        let nearest = Array(distances.prefix(3)).mean
        let ratio = nearest / profile.featureReference
        return 1 / (1 + exp((ratio - 1.12) / 0.09))
    }

    static func match(id: String, signature: ImageSignature, date: Date? = nil, profile: AestheticProfile,
                      weights: MatchWeights = MatchWeights()) -> Match {
        let p = paletteScore(signature.palette, profile: profile)
        let t = toneScore(signature.tone, profile: profile)
        let c = contentScore(signature, profile: profile)
        let q = signature.quality.map { min(1, max(0, ($0 + 1) / 2)) }
        var total = weights.palette * p + weights.tone * t
        var weight = weights.palette + weights.tone
        if let c { total += weights.content * c; weight += weights.content }
        if let q { total += weights.quality * q; weight += weights.quality }
        let score = weight > 0 ? total / weight : 0
        return Match(id: id, score: score, paletteScore: p, toneScore: t, contentScore: c, qualityScore: q,
                     reasons: reasons(signature: signature, profile: profile, palette: p, tone: t, content: c), date: date)
    }

    /// Up to three plain reasons, strongest first.
    static func reasons(signature: ImageSignature, profile: AestheticProfile, palette: Double, tone: Double, content: Double?) -> [String] {
        var out: [(String, Double)] = []
        if palette > 0.55 { out.append(("Same colours", palette)) }
        let t = signature.tone, m = profile.tone
        let s = profile.toneSpread
        if abs(t.warmth - m.warmth) < s[3] { out.append((m.warmth > 9 ? "Warm like the board" : m.warmth < -4 ? "Cool like the board" : "Neutral tones", 0.6 + tone / 3)) }
        if abs(t.brightness - m.brightness) < s[0] { out.append((m.brightness > 66 ? "Bright and airy" : m.brightness < 38 ? "Dark and moody" : "Same light", 0.55 + tone / 3)) }
        if abs(t.saturation - m.saturation) < s[2] { out.append((m.saturation < 14 ? "Muted" : m.saturation > 32 ? "Vivid" : "Same colour strength", 0.5 + tone / 3)) }
        if abs(t.shadows - m.shadows) < s[5], m.shadows > 22 { out.append(("Faded blacks", 0.5 + tone / 3)) }
        if let content, content > 0.6 { out.append(("Similar scene", content + 0.1)) }
        return out.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
    }

    /// Ranked matches, best first. Utility images (screenshots, receipts) are left out.
    static func rank(_ candidates: [(id: String, signature: ImageSignature, date: Date?)], profile: AestheticProfile,
                     weights: MatchWeights = MatchWeights()) -> [Match] {
        candidates
            .filter { !$0.signature.isUtility }
            .map { match(id: $0.id, signature: $0.signature, date: $0.date, profile: profile, weights: weights) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
    }

    /// A post-sized set: the best matches, skipping near-duplicates (bursts and retakes) of photos already picked.
    static func suggestedSet(from ranked: [Match], signatures: [String: ImageSignature], count: Int = 6,
                             minimumScore: Double = 0.5) -> [Match] {
        var picked: [Match] = []
        for m in ranked where m.score >= minimumScore {
            guard picked.count < count else { break }
            let sig = signatures[m.id]
            let duplicate = picked.contains { p in
                if let a = m.date, let b = p.date, abs(a.timeIntervalSince(b)) < 3 { return true }
                guard let sig, let other = signatures[p.id] else { return false }
                if let d = sig.featureDistance(to: other) { return d < 0.3 }
                return Palette.distance(sig.palette, other.palette) < 2.5 && abs(sig.tone.brightness - other.tone.brightness) < 1.5
            }
            if !duplicate { picked.append(m) }
        }
        return picked
    }
}
