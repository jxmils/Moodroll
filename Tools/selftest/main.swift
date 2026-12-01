import CoreGraphics
import Foundation
import SwiftUI
import UIKit

// Moodroll self-test. Runs as Mac Catalyst against the real app model (no simulator needed).
// Usage: selftest <output dir>   (writes AppIcon.png there)

nonisolated(unsafe) var passed = 0
nonisolated(unsafe) var failed: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    if condition() { passed += 1 } else { failed.append(detail().isEmpty ? name : "\(name): \(detail())"); print("FAIL \(name) \(detail())") }
}

func approx(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= tolerance }

let now = Date(timeIntervalSince1970: 1_796_000_000)

@main
struct SelfTest {
    static func main() async {
        let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/selftest")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        colourMath()
        links()
        await analysisAndRanking()
        lookTransfer()
        await storage()
        await appFlow()
        await MainActor.run { renderIcon(to: out) }
        print("\(passed) checks passed, \(failed.count) failed")
        if !failed.isEmpty { failed.forEach { print("  - \($0)") }; exit(1) }
        print("SELFTEST PASSED")
    }

    // MARK: Colour maths

    static func colourMath() {
        let white = LabColor.fromSRGB(r: 1, g: 1, b: 1)
        check(approx(white.l, 100, 0.05) && approx(white.a, 0, 0.05) && approx(white.b, 0, 0.05), "white is L100 a0 b0", "\(white)")
        let red = LabColor.fromSRGB(r: 1, g: 0, b: 0)
        check(approx(red.l, 53.24, 0.1) && approx(red.a, 80.09, 0.2) && approx(red.b, 67.20, 0.2), "sRGB red matches the CIE reference", "\(red)")
        let teal = LabColor.fromSRGB(r: 0.2, g: 0.6, b: 0.55)
        let back = teal.srgb
        check(approx(back.r, 0.2, 0.002) && approx(back.g, 0.6, 0.002) && approx(back.b, 0.55, 0.002), "Lab round-trips to sRGB")
        let table = LabColor.linearTable
        check(table.count == 256 && approx(table[255], 1, 1e-9) && approx(table[128], 0.2158605, 1e-6), "linear-light table")

        let points: [(LabColor, Double)] = [
            (LabColor(l: 80, a: 5, b: 20), 3), (LabColor(l: 82, a: 4, b: 22), 2),
            (LabColor(l: 20, a: 0, b: -30), 1), (LabColor(l: 22, a: 2, b: -28), 1),
        ]
        let p1 = Palette.cluster(points, k: 2), p2 = Palette.cluster(points, k: 2)
        check(p1 == p2, "palette clustering is deterministic")
        check(p1.count == 2 && approx(p1.map(\.weight).reduce(0, +), 1, 1e-9) && approx(p1[0].weight, 5.0 / 7, 1e-9),
              "palette weights are shares, heaviest first", "\(p1)")
        check(Palette.distance(p1, p1) == 0 && Palette.distance(p1, [Swatch(color: LabColor(l: 50, a: 60, b: 0), weight: 1)]) > 30,
              "palette distance is zero to itself and large to a different palette")
        check([1.0, 2, 3, 4].median == 2.5 && approx([2.0, 4, 4, 4, 5, 5, 7, 9].standardDeviation, 2.138, 0.001), "median and standard deviation")
        check(Masonry<MoodImage, EmptyView>.split([1, 1, 0.5, 1], columns: 2) == [[0, 2], [1, 3]], "masonry puts each picture in the shortest column")
    }

    // MARK: Links

    static func links() {
        func kind(_ s: String) -> InspirationLink? { InspirationLink.classify(URL(string: s)!) }
        check(kind("https://www.pinterest.com/pin/424605071146459340/") == .pinterestPin(URL(string: "https://www.pinterest.com/pin/424605071146459340/")!), "pin link")
        check(kind("https://pin.it/3xYz9AbC") == .pinterestPin(URL(string: "https://pin.it/3xYz9AbC")!), "pin.it share link")
        check(kind("https://www.pinterest.com/jane/summer-film/") == .pinterestBoard(user: "jane", board: "summer-film"), "board link")
        check(kind("https://uk.pinterest.com/jane/summer-film/beach/") == .pinterestBoard(user: "jane", board: "summer-film"), "regional board section link")
        check(kind("https://www.pinterest.co.uk/jane/summer-film.rss") == .pinterestBoard(user: "jane", board: "summer-film"), "board feed link")
        check(kind("https://www.pinterest.com/search/pins/?q=film") == .page(URL(string: "https://www.pinterest.com/search/pins/?q=film")!), "search is not a board")
        check(kind("https://www.are.na/someone/film-photography-appreciation") == .arenaChannel(slug: "film-photography-appreciation"), "Are.na channel")
        check(kind("https://example.com/photo.JPG") == .image(URL(string: "https://example.com/photo.JPG")!), "image link")
        check(kind("https://example.com/post/12") == .page(URL(string: "https://example.com/post/12")!), "other page")
        check(kind("ftp://example.com/a.jpg") == nil, "non-web link refused")
        check(InspirationLink.firstURL(in: "Check out this Pin on Pinterest! https://pin.it/3xYz9AbC  ") == URL(string: "https://pin.it/3xYz9AbC"),
              "finds the link in shared text")

        let small = URL(string: "https://i.pinimg.com/236x/32/68/65/3268658fe7973644e6e6e5be15266517.jpg")!
        check(InspirationParser.largePinterestImage(small).absoluteString == "https://i.pinimg.com/736x/32/68/65/3268658fe7973644e6e6e5be15266517.jpg", "pin image upsized to 736x")
        let original = URL(string: "https://i.pinimg.com/originals/fc/55/ae/fc55aecdbe09c64ee7e0a6318ce382a4.png")!
        check(InspirationParser.largePinterestImage(original).absoluteString == "https://i.pinimg.com/736x/fc/55/ae/fc55aecdbe09c64ee7e0a6318ce382a4.jpg", "original PNG becomes the 736x JPEG")
        check(InspirationParser.largePinterestImage(URL(string: "https://example.com/236x/a.jpg")!).absoluteString == "https://example.com/236x/a.jpg", "other hosts untouched")

        // The shape of a real board feed (fetched 2026-12-01), with a repeat and a second size of the same image.
        let rss = """
        <rss version="2.0"><channel><title>Summer film</title>
        <item><link>https://www.pinterest.com/pin/1/</link><description>&lt;a href=&quot;https://www.pinterest.com/pin/1/&quot;&gt;&lt;img src=&quot;https://i.pinimg.com/236x/32/68/65/3268658fe7973644e6e6e5be15266517.jpg&quot;&gt;&lt;/a&gt;Beach</description></item>
        <item><link>https://www.pinterest.com/pin/2/</link><description>&lt;img src=&quot;https://i.pinimg.com/236x/dc/59/c7/dc59c78056607f0250deb7611d387731.jpg&quot;&gt;</description></item>
        <item><description>&lt;img src=&quot;https://i.pinimg.com/474x/32/68/65/3268658fe7973644e6e6e5be15266517.jpg&quot;&gt;</description></item>
        </channel></rss>
        """
        let board = InspirationParser.boardImages(rss: rss)
        check(board.map(\.absoluteString) == ["https://i.pinimg.com/736x/32/68/65/3268658fe7973644e6e6e5be15266517.jpg",
                                              "https://i.pinimg.com/736x/dc/59/c7/dc59c78056607f0250deb7611d387731.jpg"],
              "board feed gives each pin once, at 736x", "\(board)")

        // Real pin pages put content before property; other sites use the opposite order or single quotes.
        let pinPage = #"<head><meta content="https://i.pinimg.com/736x/fc/55/ae/fc55aecdbe09c64ee7e0a6318ce382a4.jpg" data-app="true" name="og:image" property="og:image"/></head>"#
        check(InspirationParser.previewImage(html: pinPage)?.absoluteString == "https://i.pinimg.com/736x/fc/55/ae/fc55aecdbe09c64ee7e0a6318ce382a4.jpg", "pin page preview image")
        let blog = "<meta property='og:image' content='/img/hero.jpg?w=1200&amp;q=80'><meta name=\"twitter:image\" content=\"https://x.test/t.jpg\">"
        check(InspirationParser.previewImage(html: blog, base: URL(string: "https://blog.test/post/1")!)?.absoluteString == "https://blog.test/img/hero.jpg?w=1200&q=80",
              "relative og:image with escaped ampersand, preferred over twitter:image")
        check(InspirationParser.previewImage(html: "<meta name=\"description\" content=\"x\">") == nil, "page with no preview image")
        let oembed = Data(#"{"type":"rich","thumbnail_url":"https://i.pinimg.com/236x/fc/55/ae/fc55aecdbe09c64ee7e0a6318ce382a4.jpg"}"#.utf8)
        check(InspirationParser.oEmbedImage(json: oembed)?.absoluteString.contains("/736x/") == true, "oEmbed fallback upsized")
        let arena = Data(#"{"contents":[{"class":"Image","image":{"display":{"url":"https://images.are.na/a.jpg"}}},{"class":"Text"},{"class":"Link","image":{"large":{"url":"https://images.are.na/b.jpg"}}}]}"#.utf8)
        check(InspirationParser.arenaImages(json: arena).map(\.absoluteString) == ["https://images.are.na/a.jpg", "https://images.are.na/b.jpg"], "Are.na image blocks")
    }

    // MARK: Analysis and ranking

    static func analysisAndRanking() async {
        let beige = ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(.warmBeige, seed: 1))
        let blue = ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(.coolBlue, seed: 1))
        let neon = ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(.neonNight, seed: 1))
        check(beige.tone.warmth > 9 && beige.tone.brightness > 60, "warm beige reads warm and light", "\(beige.tone)")
        check(blue.tone.warmth < -4, "cool blue reads cool", "\(blue.tone)")
        check(neon.tone.brightness < 30 && neon.tone.saturation > beige.tone.saturation, "neon night reads dark and more colourful", "\(neon.tone)")
        check(beige.palette.count == 5 && approx(beige.palette.map(\.weight).reduce(0, +), 1, 1e-9), "five-colour palette per photo")

        // Board: eight warm beige photos. Candidates: held-out beige, golden hour (close), and three different looks.
        let boardSigs = (0..<8).map { ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(.warmBeige, seed: UInt64(100 + $0))) }
        let profile = AestheticProfile(signatures: boardSigs)!
        check(profile.words.contains("Warm") && profile.words.contains("Airy"), "board described as warm and airy", "\(profile.words)")
        check(profile.featureReference == AestheticProfile.defaultFeatureReference, "no feature prints: default reference")
        var candidates: [(id: String, signature: ImageSignature, date: Date?)] = []
        for i in 0..<6 { candidates.append(("beige-\(i)", ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(.warmBeige, seed: UInt64(500 + i))), nil)) }
        for (look, tag) in [(SampleLook.coolBlue, "blue"), (.neonNight, "neon"), (.greenery, "green"), (.darkMoody, "dark")] {
            for i in 0..<6 { candidates.append(("\(tag)-\(i)", ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(look, seed: UInt64(700 + i))), nil)) }
        }
        let ranked = Matcher.rank(candidates, profile: profile)
        check(ranked.prefix(6).allSatisfy { $0.id.hasPrefix("beige") }, "the six beige photos rank first", "\(ranked.prefix(8).map(\.id))")
        check(ranked.first!.score > 0.7 && ranked.last!.score < 0.3, "scores spread from strong to weak", "\(ranked.first!.score) \(ranked.last!.score)")
        check(ranked.first!.reasons.contains("Warm like the board"), "reasons name the warmth", "\(ranked.first!.reasons)")
        check(ranked.allSatisfy { (0...1).contains($0.score) }, "scores stay within 0...1")

        // Utility images (screenshots, documents) are left out.
        var doc = ImageAnalyzer.colorSignature(of: SyntheticPhoto.document(seed: 3)); doc.isUtility = true
        check(!Matcher.rank(candidates + [("doc", doc, nil)], profile: profile).contains { $0.id == "doc" }, "utility images are left out")

        // Near-duplicates: a burst (same second) and a re-take with the same colours count once.
        var sigs: [String: ImageSignature] = [:]
        for c in candidates { sigs[c.id] = c.signature }
        sigs["beige-0-burst"] = sigs["beige-0"]
        let t0 = now
        let burst = [Match(id: "beige-0", score: 0.9, paletteScore: 0, toneScore: 0, reasons: [], date: t0),
                     Match(id: "beige-0-burst", score: 0.89, paletteScore: 0, toneScore: 0, reasons: [], date: t0.addingTimeInterval(1)),
                     Match(id: "beige-1", score: 0.85, paletteScore: 0, toneScore: 0, reasons: [], date: t0.addingTimeInterval(600)),
                     Match(id: "blue-0", score: 0.3, paletteScore: 0, toneScore: 0, reasons: [], date: nil)]
        check(Matcher.suggestedSet(from: burst, signatures: sigs).map(\.id) == ["beige-0", "beige-1"], "suggested post skips bursts and weak matches")
        var dup = burst; dup[1].date = nil
        check(Matcher.suggestedSet(from: dup, signatures: sigs).map(\.id) == ["beige-0", "beige-1"], "suggested post skips identical re-takes")

        // The subject slider: with feature prints, the content part follows the board's own spread.
        var withPrints = boardSigs
        for i in withPrints.indices { withPrints[i].featurePrint = unit([1, Float(i) * 0.05, 0]) }
        let p2 = AestheticProfile(signatures: withPrints)!
        check(p2.featureReference >= 0.35, "feature reference never collapses to zero")
        var near = boardSigs[0]; near.featurePrint = unit([1, 0.1, 0])
        var far = boardSigs[0]; far.featurePrint = unit([0, 0, 1])
        let cn = Matcher.contentScore(near, profile: p2)!, cf = Matcher.contentScore(far, profile: p2)!
        check(cn > 0.9 && cf < 0.05, "subject score: close prints high, unrelated low", "\(cn) \(cf)")
        let lookOnly = Matcher.match(id: "far", signature: far, profile: p2, weights: MatchWeights(subject: 0))
        let subjectHeavy = Matcher.match(id: "far", signature: far, profile: p2, weights: MatchWeights(subject: 1))
        check(lookOnly.score > subjectHeavy.score + 0.3, "sliding toward subject demotes same-colour, different-subject photos")

        // Vision on this Mac: feature prints and aesthetics scores come back.
        let vision = await ImageAnalyzer.signature(of: SyntheticPhoto.make(.goldenHour, seed: 9))
        check((vision.featurePrint?.count ?? 0) >= 128, "Vision feature print", "\(vision.featurePrint?.count ?? 0)")
        if let fp = vision.featurePrint { check(approx(Double(fp.reduce(0) { $0 + $1 * $1 }), 1, 1e-3), "feature print is unit length") }
        check(vision.quality.map { (-1...1).contains($0) } ?? false, "Vision aesthetics score", "\(String(describing: vision.quality))")
    }

    static func unit(_ v: [Float]) -> [Float] { let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot(); return v.map { $0 / n } }

    // MARK: Look transfer

    static func lookTransfer() {
        let board = (0..<6).map { ImageAnalyzer.colorSignature(of: SyntheticPhoto.make(.warmBeige, seed: UInt64(30 + $0))) }
        let profile = AestheticProfile(signatures: board)!
        let photo = SyntheticPhoto.make(.coolBlue, seed: 77)
        let before = ImageAnalyzer.tone(of: ImageAnalyzer.labPixels(of: photo))
        check(LookTransfer.adjustments(from: before, to: profile.tone, strength: 0).isIdentity, "strength 0 changes nothing")
        func gap(_ t: Tone) -> Double { 1 - Matcher.toneScore(t, profile: profile) }
        var last = gap(before)
        var gaps: [Double] = [last]
        for s in [0.5, 1.0] {
            guard let graded = LookTransfer.match(photo, to: profile, strength: s) else { check(false, "grading at \(s) produced an image"); continue }
            check(graded.width == photo.width && graded.height == photo.height, "graded image keeps its size")
            let t = ImageAnalyzer.tone(of: ImageAnalyzer.labPixels(of: graded))
            gaps.append(gap(t))
            check(gap(t) < last, "grading at \(Int(s * 100))% moves the tone toward the board", "\(gaps)")
            check(t.warmth > before.warmth, "grading warms a cool photo toward a warm board", "\(before.warmth) -> \(t.warmth)")
            last = gap(t)
        }
        let faded = Tone(brightness: 60, contrast: 18, saturation: 12, warmth: 8, tint: 2, shadows: 35)
        let crisp = Tone(brightness: 55, contrast: 28, saturation: 30, warmth: 2, tint: 0, shadows: 4)
        let adj = LookTransfer.adjustments(from: crisp, to: faded, strength: 1)
        check(adj.blackLift > 0.1 && adj.saturation < 1, "faded, muted board lifts blacks and lowers saturation", "\(adj)")
    }

    // MARK: Storage

    static func storage() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("moodroll-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BoardStore(root: root)
        var board = MoodBoard(name: "Test")
        guard let entry = try? await store.addImage(SyntheticPhoto.make(.warmBeige, seed: 2), to: board.id, source: "Photos", useVision: false) else {
            check(false, "store saves a picture"); return
        }
        board.images.append(entry)
        store.save([board])
        let reloaded = store.load()
        check(reloaded == [board], "boards round-trip through disk")
        check(store.cgImage(board: board.id, image: entry.id) != nil && approx(entry.aspect, 0.8, 0.01), "picture file readable, aspect kept")
        store.removeFiles(board: board.id)
        check(store.cgImage(board: board.id, image: entry.id) == nil, "deleting a board deletes its files")

        let cache = SignatureCache(url: root.appendingPathComponent("cache.plist"))
        let modified = now
        cache.store(id: "a", modified: modified, created: modified, signature: entry.signature)
        cache.store(id: "b", modified: modified, created: modified, signature: entry.signature)
        cache.save(keeping: ["a"])
        let again = SignatureCache(url: root.appendingPathComponent("cache.plist"))
        check(again.signature(id: "a", modified: modified) == entry.signature, "scan cache survives a relaunch")
        check(again.signature(id: "a", modified: modified.addingTimeInterval(5)) == nil, "edited photo is analysed again")
        check(again.signature(id: "b", modified: modified) == nil, "deleted photos leave the cache")
    }

    // MARK: Whole app flow

    @MainActor
    static func appFlow() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("moodroll-flow-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = SamplePhotoSource()
        let looks: [(SampleLook, String)] = [(.warmBeige, "beige"), (.goldenHour, "golden"), (.coolBlue, "blue"), (.neonNight, "neon"), (.greenery, "green")]
        for (n, (look, tag)) in looks.enumerated() {
            for i in 0..<8 {
                library.add("\(tag)-\(i)", SyntheticPhoto.make(look, seed: UInt64(1000 + n * 50 + i)), created: now.addingTimeInterval(-Double(n * 8 + i) * 86_400))
            }
        }
        library.add("old-beige", SyntheticPhoto.make(.warmBeige, seed: 4242), created: now.addingTimeInterval(-400 * 86_400))
        let model = AppModel(store: BoardStore(root: root), cache: SignatureCache(url: root.appendingPathComponent("c.plist")),
                             photos: library, useVision: false)
        check(model.boards.isEmpty, "fresh install has no boards")
        let board = model.createBoard(named: "  Summer film ")
        check(model.board(board.id)?.name == "Summer film", "board name trimmed")
        await model.addImages((0..<6).map { SyntheticPhoto.make(.warmBeige, seed: UInt64(10 + $0)) }, to: board.id, source: "Photos")
        check(model.board(board.id)?.images.count == 6 && model.importJob == nil, "six pictures added, import finished")
        check(model.boardThumbnail(board: board.id, image: model.board(board.id)!.images[0].id) != nil, "board thumbnail available")

        model.scanRange = .year
        model.findMatches(for: board.id)
        for _ in 0..<400 { if case .finished = model.scanState { break }; try? await Task.sleep(for: .milliseconds(10)) }
        check(model.scanState == .finished(scanned: 40), "scan of the last year reads 40 photos, not the old one", "\(model.scanState)")
        check(model.matches.prefix(8).allSatisfy { $0.id.hasPrefix("beige") }, "beige photos lead the matches", "\(model.matches.prefix(10).map(\.id))")
        check(!model.suggested.isEmpty && model.suggested.count <= 6 && model.suggested.allSatisfy { $0.score >= 0.5 }, "suggested post of strong matches", "\(model.suggested.map(\.id))")

        model.useSuggested()
        check(model.picks == model.suggested.map(\.id), "using the suggestion picks those photos")
        model.togglePick(model.picks[0])
        check(model.picks.count == model.suggested.count - 1, "tapping a pick removes it")
        for m in model.matches { model.togglePick(m.id) }
        check(model.picks.count == AppModel.maxPicks && model.message != nil, "picks stop at 20 with a message")
        model.picks = Array(model.picks.prefix(3))
        model.movePick(from: IndexSet(integer: 2), to: 0)
        check(model.picks.count == 3, "reordering keeps the picks")

        // The ending: one question, save fresh copies or not.
        check(model.saveState == .asking, "the save question is asked")
        model.saveState = .declined
        check(library.saved.isEmpty, "declining saves nothing")
        model.lookStrength = 0.6
        let saved = await model.saveCopies()
        check(saved == 3 && library.saved.count == 3 && model.saveState == .saved(3), "yes saves three copies", "\(model.saveState)")
        if let copy = library.saved.first, let originalImage = await library.image(id: model.picks[0], maxSide: 2160) {
            let a = ImageAnalyzer.tone(of: ImageAnalyzer.labPixels(of: copy)), b = ImageAnalyzer.tone(of: ImageAnalyzer.labPixels(of: originalImage))
            check(a != b, "saved copies carry the matched look")
        }
        model.picks.removeLast()
        check(model.saveState == .asking, "changing the picks asks again")
        model.lookStrength = 0

        // Second scan is served from the cache.
        let started = Date()
        model.findMatches(for: board.id)
        for _ in 0..<400 { if case .finished = model.scanState { break }; try? await Task.sleep(for: .milliseconds(5)) }
        check(model.cache.entries.count == 40 && Date().timeIntervalSince(started) < 1.5, "repeat scan comes from the cache")

        model.setSubjectWeight(2, board: board.id)
        check(model.board(board.id)?.weights.subject == 1, "subject weight clamped to 0...1")
        let firstImage = model.board(board.id)!.images[0].id
        model.removeImage(firstImage, from: board.id)
        check(model.board(board.id)?.images.count == 5, "picture removed from board")
        model.deleteBoard(board.id)
        check(model.boards.isEmpty && model.matches.isEmpty && model.picks.isEmpty, "deleting the board clears its matches")

        library.grantedAccess = .denied
        let denied = AppModel(store: BoardStore(root: root.appendingPathComponent("d")), cache: SignatureCache(url: root.appendingPathComponent("d.plist")),
                              photos: library, useVision: false)
        let b2 = denied.createBoard(named: "x")
        await denied.addImages([SyntheticPhoto.make(.coolBlue, seed: 1)], to: b2.id, source: "Photos")
        denied.findMatches(for: b2.id)
        for _ in 0..<100 { if denied.scanState == .idle { break }; try? await Task.sleep(for: .milliseconds(5)) }
        check(denied.scanState == .idle && denied.matches.isEmpty && denied.access == .denied, "no photo access: no scan, access shown as denied")

        let bad = await model.addLink("not a link at all", to: UUID())
        check(bad == 0 && model.message == ImportError.unsupportedLink.localizedDescription, "unreadable link explained")
    }

    // MARK: Icon

    @MainActor
    static func renderIcon(to out: URL) {
        let renderer = ImageRenderer(content: AppIconArt().frame(width: 1024, height: 1024))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage, let data = ImageFile.jpeg(image, quality: 1) else { check(false, "icon renders"); return }
        // App Store icons must have no alpha channel; re-encode the JPEG pixels as an opaque PNG.
        let opaque = UIImage(data: data)!
        check(image.width == 1024 && image.height == 1024, "icon is 1024 px")
        try? opaque.pngData()?.write(to: out.appendingPathComponent("AppIcon.png"))
    }
}
