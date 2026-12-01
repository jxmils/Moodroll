import SwiftUI

/// The board's colours as one flat strip; each colour is as wide as its share of the board.
struct PaletteStrip: View {
    var swatches: [Swatch]
    var height: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(swatches.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(Color(s.color)).frame(width: max(6, geo.size.width * s.weight))
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// Plain words in a row, separated by dots ("Warm · Muted · Airy").
struct LookWords: View {
    var words: [String]
    var font: Font = .label
    var color: Color = Theme.inkSoft

    var body: some View {
        Text(words.joined(separator: "  ·  ")).font(font).foregroundStyle(color).lineLimit(1)
    }
}

/// A masonry layout that keeps each picture's shape. Built from stacks with an explicit width, so it sizes
/// correctly inside a ScrollView and also renders off-screen.
struct Masonry<Item: Identifiable, Cell: View>: View {
    var items: [Item]
    var width: CGFloat
    var columns = 2
    var aspect: (Item) -> Double
    @ViewBuilder var cell: (Item) -> Cell

    var body: some View {
        let columnWidth = (width - Theme.gutter * CGFloat(columns - 1)) / CGFloat(columns)
        let split = Self.split(items.map { aspect($0) }, columns: columns)
        HStack(alignment: .top, spacing: Theme.gutter) {
            ForEach(0..<columns, id: \.self) { c in
                VStack(spacing: Theme.gutter) {
                    ForEach(split[c], id: \.self) { i in
                        cell(items[i])
                            .frame(width: columnWidth, height: columnWidth / CGFloat(Self.clampAspect(aspect(items[i]))))
                            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                    }
                }
                .frame(width: columnWidth, alignment: .top)
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    static func clampAspect(_ a: Double) -> Double { max(0.5, min(2.0, a)) }

    /// Item indices per column: each item goes to the currently shortest column.
    static func split(_ aspects: [Double], columns: Int) -> [[Int]] {
        var heights = [Double](repeating: 0, count: columns)
        var out = [[Int]](repeating: [], count: columns)
        for (i, a) in aspects.enumerated() {
            let c = heights.indices.min { heights[$0] < heights[$1] }!
            out[c].append(i)
            heights[c] += 1 / clampAspect(a)
        }
        return out
    }

    /// Height of the layout at `width`, so callers can size it without a GeometryReader.
    static func height(_ aspects: [Double], columns: Int, width: CGFloat) -> CGFloat {
        let columnWidth = (width - Theme.gutter * CGFloat(columns - 1)) / CGFloat(columns)
        let split = split(aspects, columns: columns)
        return split.map { col in
            col.reduce(CGFloat(0)) { $0 + columnWidth / CGFloat(clampAspect(aspects[$1])) } + Theme.gutter * CGFloat(max(0, col.count - 1))
        }.max() ?? 0
    }
}

/// A picture filling its frame, or a flat placeholder while it loads.
struct FillImage: View {
    var image: UIImage?

    var body: some View {
        if let image {
            Color.clear.overlay(Image(uiImage: image).resizable().scaledToFill()).clipped()
        } else {
            Theme.surface
        }
    }
}

/// A board picture, decoded once and cached by the model.
struct BoardImageView: View {
    @Environment(AppModel.self) private var model
    var board: UUID
    var image: UUID

    var body: some View {
        FillImage(image: model.boardThumbnail(board: board, image: image))
    }
}

/// A camera-roll photo, loaded on demand.
struct PhotoThumb: View {
    @Environment(AppModel.self) private var model
    var id: String
    @State private var loaded: UIImage?

    var body: some View {
        FillImage(image: loaded ?? model.cachedImage(id))
            .task(id: id) { loaded = await model.thumbnail(photo: id) }
    }
}

/// Match score in the corner of a photo.
struct ScoreBadge: View {
    var percent: Int

    var body: some View {
        Text("\(percent)%")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.black.opacity(0.55), in: Capsule())
    }
}

/// The pick number on a selected photo, or an empty ring when it is not picked.
struct PickMark: View {
    var number: Int?

    var body: some View {
        ZStack {
            if let number {
                Circle().fill(Theme.accent)
                Text("\(number)").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(Theme.onAccent)
            } else {
                Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5).background(Circle().fill(Color.black.opacity(0.2)))
            }
        }
        .frame(width: 24, height: 24)
    }
}

/// A short line of grey text that explains a section.
struct SectionLabel: View {
    var text: String
    var trailing: String?

    init(_ text: String, trailing: String? = nil) { self.text = text; self.trailing = trailing }

    var body: some View {
        HStack {
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.inkSoft)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(Theme.inkFaint) }
        }
    }
}
