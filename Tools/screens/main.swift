import SwiftUI
import UIKit

// Renders Moodroll's screens with sample data (synthetic photos, a real scan) to PNGs. Mac Catalyst, no simulator.
// Usage: screens <output dir>   -> screens.png (all side by side) and one PNG per screen.

let phone = CGSize(width: 393, height: 852)
let now = Date(timeIntervalSince1970: 1_796_000_000)

@MainActor
func sampleModel(root: URL) async -> (AppModel, UUID) {
    let library = SamplePhotoSource()
    let roll: [(SampleLook, Int)] = [(.goldenHour, 9), (.warmBeige, 9), (.coolBlue, 8), (.greenery, 7), (.neonNight, 5), (.darkMoody, 4)]
    var n = 0
    for (look, count) in roll {
        for i in 0..<count {
            let landscape = i % 3 == 1
            library.add("roll-\(n)", SyntheticPhoto.make(look, seed: UInt64(5000 + n), width: landscape ? 750 : 600, height: landscape ? 560 : 750),
                        created: now.addingTimeInterval(-Double(n) * 43_000))
            n += 1
        }
    }
    let model = AppModel(store: BoardStore(root: root), cache: SignatureCache(url: root.appendingPathComponent("c.plist")),
                         photos: library, useVision: false)
    func images(_ looks: [SampleLook], seed: UInt64, count: Int) -> [CGImage] {
        (0..<count).map { i in
            let tall = i % 4 != 2
            return SyntheticPhoto.make(looks[i % looks.count], seed: seed + UInt64(i), width: tall ? 600 : 720, height: tall ? 800 : 540)
        }
    }
    let night = model.createBoard(named: "Night out")
    await model.addImages(images([.neonNight], seed: 300, count: 6), to: night.id, source: "Photos")
    let blue = model.createBoard(named: "Blue hour")
    await model.addImages(images([.coolBlue], seed: 200, count: 7), to: blue.id, source: "Photos")
    let summer = model.createBoard(named: "Summer film")
    await model.addImages(images([.goldenHour, .warmBeige], seed: 100, count: 12), to: summer.id, source: "https://www.pinterest.com/jane/summer-film/")
    model.scanRange = .sixMonths
    model.findMatches(for: summer.id)
    for _ in 0..<600 { if case .finished = model.scanState { break }; try? await Task.sleep(for: .milliseconds(10)) }
    model.useSuggested()
    for m in model.matches { _ = await model.thumbnail(photo: m.id) }
    model.message = nil
    return (model, summer.id)
}

@MainActor
func screen<V: View>(_ content: V, model: AppModel) -> some View {
    VStack(spacing: 0) {
        StatusBar().frame(height: 54)
        content
            .padding(.horizontal, Theme.margin)
            .frame(width: phone.width, alignment: .top)
        Spacer(minLength: 0)
    }
    .frame(width: phone.width, height: phone.height, alignment: .top)
    .clipped()
    .background(Theme.background)
    .environment(model)
    .environment(\.colorScheme, .dark)
    .tint(Theme.accent)
}

/// A drawn status bar, so renders read as phone screens.
struct StatusBar: View {
    var body: some View {
        HStack {
            Text("9:41").font(.system(size: 16, weight: .semibold))
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "cellularbars"); Image(systemName: "wifi"); Image(systemName: "battery.100")
            }
            .font(.system(size: 14, weight: .semibold))
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 30)
        .padding(.top, 14)
    }
}

@MainActor
func write<V: View>(_ view: V, to url: URL, scale: CGFloat = 2) -> Bool {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    guard let image = renderer.uiImage, let data = image.pngData() else { print("render failed: \(url.lastPathComponent)"); return false }
    try? data.write(to: url)
    return true
}

@main
struct Screens {
    @MainActor
    static func main() async {
        let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/check")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("moodroll-screens-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, summer) = await sampleModel(root: root)
        let empty = AppModel(store: BoardStore(root: root.appendingPathComponent("empty")),
                             cache: SignatureCache(url: root.appendingPathComponent("e.plist")), photos: SamplePhotoSource(), useVision: false)
        let width = phone.width - Theme.margin * 2
        let board = model.board(summer)!
        let cover = model.picks.first.flatMap { model.cachedImage($0) }

        let screens: [(String, AnyView)] = [
            ("1-welcome", AnyView(screen(BoardsContent(width: width, open: { _ in }, newBoard: {}), model: empty))),
            ("2-boards", AnyView(screen(BoardsContent(width: width, open: { _ in }, newBoard: {}), model: model))),
            ("3-board", AnyView(screen(BoardContent(board: board, width: width, add: {}, remove: { _ in }), model: model))),
            ("4-matches", AnyView(screen(MatchesContent(boardID: summer, width: width, openSettings: {}, showDetail: { _ in }), model: model))),
            ("5-post", AnyView(screen(PostContent(boardID: summer, width: width, cover: cover, save: {}, decline: {}), model: model))),
            ("6-why", AnyView(screen(MatchDetail(match: model.matches[0]).padding(.horizontal, -Theme.margin), model: model))),
            ("8-save", AnyView(screen(VStack(alignment: .leading, spacing: 20) {
                PickGrid(width: width)
                GridPreview(boardID: summer, width: width, cover: cover)
                SaveQuestion(save: {}, decline: {})
            }, model: model))),
            ("7-add", AnyView(screen(VStack(alignment: .leading, spacing: 16) {
                Text("Add pictures").font(.screenTitle).foregroundStyle(Theme.ink)
                LinkHelp()
                ImportProgress(job: AppModel.ImportJob(label: "Reading Pinterest board", done: 23, total: 48))
            }, model: model))),
        ]
        var ok = true
        for (name, view) in screens { ok = write(view, to: out.appendingPathComponent("\(name).png")) && ok }
        let strip = HStack(alignment: .top, spacing: 24) { ForEach(screens.indices, id: \.self) { screens[$0].1 } }
            .padding(24).background(Color(hex: 0x2A2A2E))
        ok = write(strip, to: out.appendingPathComponent("screens.png"), scale: 1) && ok

        print("matches: \(model.matches.count), suggested: \(model.suggested.map { "\($0.id) \($0.percent)%" }.joined(separator: ", "))")
        print("board words: \(board.profile?.words.joined(separator: ", ") ?? "-")")
        print("top 10: \(model.matches.prefix(10).map { "\($0.id) \($0.percent)%" }.joined(separator: ", "))")
        if !ok { exit(1) }
    }
}
