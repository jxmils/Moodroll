import SwiftUI
import UIKit

/// The end of the flow: the picked photos, an optional colour match to the board, a grid preview,
/// and one question — save fresh copies to Photos so they're easy to find when posting?
struct PostView: View {
    @Environment(AppModel.self) private var model
    var boardID: UUID
    @State private var cover: UIImage?
    @State private var gradedCover: UIImage?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                PostContent(boardID: boardID, width: geo.size.width - Theme.margin * 2,
                            cover: gradedCover ?? cover ?? model.picks.first.flatMap { model.cachedImage($0) },
                            save: { Task { await model.saveCopies() } },
                            decline: { model.saveState = .declined })
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 40)
            }
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.picks.first) { await loadCover() }
        .task(id: model.lookStrength) {
            // Wait for the slider to settle before grading the preview.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            await gradeCover()
        }
    }

    private func loadCover() async {
        guard let first = model.picks.first, let image = await model.photos.image(id: first, maxSide: 900) else { cover = nil; return }
        cover = UIImage(cgImage: image)
        await gradeCover()
    }

    private func gradeCover() async {
        guard let base = cover?.cgImage, model.lookStrength > 0, let profile = model.board(boardID)?.profile else { gradedCover = nil; return }
        let strength = model.lookStrength
        let graded = await Task.detached(priority: .userInitiated) { LookTransfer.match(base, to: profile, strength: strength) }.value
        gradedCover = graded.map { UIImage(cgImage: $0) }
    }
}

struct PostContent: View {
    @Environment(AppModel.self) private var model
    var boardID: UUID
    var width: CGFloat
    var cover: UIImage?
    var save: () -> Void
    var decline: () -> Void

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your picks").font(.screenTitle).foregroundStyle(Theme.ink)
                Text(model.picks.count == 1 ? "1 photo" : "\(model.picks.count) photos")
                    .font(.system(size: 15)).foregroundStyle(Theme.inkSoft)
            }
            .padding(.top, 4)

            // Feed posts show at 4:5; the first photo sets the crop for a carousel.
            FillImage(image: cover)
                .frame(width: width, height: width * 5 / 4)
                .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))

            PickGrid(width: width)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Match the look").font(.cardTitle).foregroundStyle(Theme.ink)
                    Spacer()
                    Text(model.lookStrength == 0 ? "Off" : "\(Int((model.lookStrength * 100).rounded()))%")
                        .font(.label.monospacedDigit()).foregroundStyle(Theme.inkSoft)
                }
                Slider(value: $model.lookStrength, in: 0...1, step: 0.05).tint(Theme.accent)
                if let profile = model.board(boardID)?.profile { PaletteStrip(swatches: profile.palette, height: 14) }
                Text("Nudges light, contrast and colour toward the board. Your originals are not changed.")
                    .font(.caption).foregroundStyle(Theme.inkFaint).fixedSize(horizontal: false, vertical: true)
            }

            GridPreview(boardID: boardID, width: width, cover: cover)

            SaveQuestion(save: save, decline: decline)
        }
    }
}

/// The last step: save fresh copies (dated now, in a Moodroll album) or leave the originals where they are.
struct SaveQuestion: View {
    @Environment(AppModel.self) private var model
    var save: () -> Void
    var decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.saveState {
            case .asking, .saving:
                Text("Save fresh copies to Photos?").font(.cardTitle).foregroundStyle(Theme.ink)
                Text("The copies go to the top of your camera roll and into a Moodroll album, so they're easy to find when you post\(model.lookStrength > 0 ? ", with the matched look" : ""). Your originals stay as they are.")
                    .font(.system(size: 14)).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(action: save) {
                        HStack(spacing: 8) {
                            if model.saveState == .saving { ProgressView().tint(Theme.onAccent) }
                            Text("Yes, save copies")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("No thanks", action: decline).buttonStyle(QuietButtonStyle())
                }
                .disabled(model.saveState == .saving || model.picks.isEmpty)
            case .saved(let count):
                Label(count == 1 ? "Saved 1 copy" : "Saved \(count) copies", systemImage: "checkmark.circle.fill")
                    .font(.cardTitle).foregroundStyle(Theme.accent)
                Text("Find them at the top of your camera roll or in the Moodroll album.")
                    .font(.system(size: 14)).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            case .declined:
                Text("No copies saved").font(.cardTitle).foregroundStyle(Theme.ink)
                Text("Your picks are in your camera roll where they were taken. Changed your mind?")
                    .font(.system(size: 14)).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
                Button("Save copies after all", action: save).buttonStyle(QuietButtonStyle())
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// Every pick in post order, three to a row. Tap one to put it first; tap the x to drop it.
struct PickGrid: View {
    @Environment(AppModel.self) private var model
    var width: CGFloat

    var body: some View {
        let side = (width - Theme.gutter * 2) / 3
        let picks = model.picks
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Order", trailing: picks.count > 1 ? "Tap a photo to put it first" : nil)
            VStack(spacing: Theme.gutter) {
                ForEach(Array(stride(from: 0, to: picks.count, by: 3)), id: \.self) { row in
                    HStack(spacing: Theme.gutter) {
                        ForEach(row..<min(row + 3, picks.count), id: \.self) { i in cell(picks[i], index: i, side: side) }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func cell(_ id: String, index i: Int, side: CGFloat) -> some View {
        PhotoThumb(id: id)
            .frame(width: side, height: side * 5 / 4)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if i == 0 { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2) }
            }
            .overlay(alignment: .topLeading) { PickMark(number: i + 1).padding(6) }
            .overlay(alignment: .topTrailing) {
                Button { model.togglePick(id) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, Color.black.opacity(0.6))
                }
                .padding(4)
                .accessibilityLabel("Remove photo \(i + 1)")
            }
            .contentShape(Rectangle())
            .onTapGesture { if i > 0 { model.movePick(from: IndexSet(integer: i), to: 0) } }
    }
}

/// How the post will sit on a profile grid (3:4 tiles): the new photo first, then the board as the rest of the feed.
struct GridPreview: View {
    @Environment(AppModel.self) private var model
    var boardID: UUID
    var width: CGFloat
    var cover: UIImage?

    var body: some View {
        let side = (width - 2) / 3
        let board = model.board(boardID)
        let rest = Array((board?.images ?? []).prefix(5))
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("On your grid", trailing: "Next to your board")
            VStack(spacing: 1) {
                HStack(spacing: 1) {
                    FillImage(image: cover).frame(width: side, height: side * 4 / 3).clipped()
                    tile(rest.count > 0 ? rest[0] : nil, side: side, board: board?.id)
                    tile(rest.count > 1 ? rest[1] : nil, side: side, board: board?.id)
                }
                HStack(spacing: 1) {
                    tile(rest.count > 2 ? rest[2] : nil, side: side, board: board?.id)
                    tile(rest.count > 3 ? rest[3] : nil, side: side, board: board?.id)
                    tile(rest.count > 4 ? rest[4] : nil, side: side, board: board?.id)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    @ViewBuilder private func tile(_ image: MoodImage?, side: CGFloat, board: UUID?) -> some View {
        Group {
            if let image, let board { BoardImageView(board: board, image: image.id) } else { Theme.surface }
        }
        .frame(width: side, height: side * 4 / 3).clipped()
    }
}
