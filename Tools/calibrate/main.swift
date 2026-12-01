// Real-image calibration: each channel's first 8 images form a board; its other images must outrank every
// other channel's images. Prints AUC per part (palette, tone, subject) and for the mixed score, then a weight sweep.
// Run with Tools/calibrate.sh (downloads public Are.na channels into build/calibrate; nothing is committed).
import Foundation
import CoreGraphics

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let channels = try! FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.sorted()
var sigs: [String: [ImageSignature]] = [:]
let sem = DispatchSemaphore(value: 0)
Task {
    for c in channels {
        let files = try! FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(c).path).filter { $0.hasSuffix(".img") }
            .sorted { Int($0.dropLast(4))! < Int($1.dropLast(4))! }
        var list: [ImageSignature] = []
        for f in files {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(c).appendingPathComponent(f)),
                  let img = ImageFile.downsample(data, maxSide: 512) else { continue }
            list.append(await ImageAnalyzer.signature(of: img))
        }
        sigs[c] = list
    }
    sem.signal()
}
sem.wait()
func auc(_ pos: [Double], _ neg: [Double]) -> Double {
    var s = 0.0; for p in pos { for n in neg { s += p > n ? 1 : (p == n ? 0.5 : 0) } }
    return s / Double(pos.count * neg.count)
}
print("vision prints:", sigs.values.flatMap { $0 }.filter { $0.featurePrint != nil }.count, "utility:", sigs.values.flatMap { $0 }.filter(\.isUtility).count)
var totals: [String: [Double]] = [:]
for c in channels {
    let all = sigs[c]!
    let board = Array(all.prefix(8)), held = Array(all.dropFirst(8))
    let profile = AestheticProfile(signatures: board)!
    let negs = channels.filter { $0 != c }.flatMap { sigs[$0]! }
    var line = "\(c.prefix(14)) ref=\(String(format: "%.2f", profile.featureReference)) words=\(profile.words.joined(separator: ","))\n   "
    for (name, f) in [("palette", { (s: ImageSignature) in Matcher.paletteScore(s.palette, profile: profile) }),
                      ("tone", { Matcher.toneScore($0.tone, profile: profile) }),
                      ("content", { Matcher.contentScore($0, profile: profile) ?? 0 }),
                      ("mix0", { Matcher.match(id: "", signature: $0, profile: profile, weights: MatchWeights(subject: 0)).score }),
                      ("mix35", { Matcher.match(id: "", signature: $0, profile: profile, weights: MatchWeights(subject: 0.35)).score }),
                      ("mix60", { Matcher.match(id: "", signature: $0, profile: profile, weights: MatchWeights(subject: 0.6)).score })] {
        let p = held.map(f), n = negs.map(f)
        let a = auc(p, n); totals[name, default: []].append(a)
        line += "\(name) auc=\(String(format: "%.2f", a)) pos=\(String(format: "%.2f", p.mean)) neg=\(String(format: "%.2f", n.mean))  "
    }
    print(line)
}
for k in ["palette", "tone", "content", "mix0", "mix35", "mix60"] { print(k, String(format: "%.3f", totals[k]!.mean)) }
print("--- sweep (wp, wt, wc, wq) -> mean AUC")
var results: [(String, Double)] = []
for wp in [0.0, 0.1, 0.2, 0.3] { for wt in [0.1, 0.2, 0.3, 0.4] { for wc in [0.2, 0.35, 0.5, 0.65] { for wq in [0.0, 0.1] {
    var aucs: [Double] = []
    for c in channels {
        let all = sigs[c]!; let board = Array(all.prefix(8)), held = Array(all.dropFirst(8))
        let profile = AestheticProfile(signatures: board)!
        let negs = channels.filter { $0 != c }.flatMap { sigs[$0]! }
        let f = { (s: ImageSignature) -> Double in
            wp * Matcher.paletteScore(s.palette, profile: profile) + wt * Matcher.toneScore(s.tone, profile: profile)
            + wc * (Matcher.contentScore(s, profile: profile) ?? 0) + wq * ((s.quality ?? 0) + 1) / 2 }
        aucs.append(auc(held.map(f), negs.map(f)))
    }
    results.append(("\(wp) \(wt) \(wc) \(wq) min=\(String(format: "%.2f", aucs.min()!))", aucs.mean))
}}}}
for r in results.sorted(by: { $0.1 > $1.1 }).prefix(8) { print(r.0, String(format: "%.3f", r.1)) }
