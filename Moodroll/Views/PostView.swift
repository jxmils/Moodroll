import SwiftUI
import UIKit

/// The picked photos as a post: order, a gentle colour match to the board, a grid preview and sharing.
struct PostView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var boardID: UUID
    @State private var shareFiles: [URL] = []
    @State private var sharing = false
    @State private var working = false
    @State private var cover: UIImage?
    @State private var gradedCover: UIImage?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                PostContent(boardID: boardID, width: geo.size.width - Theme.margin * 2,
                            cover: gradedCover ?? cover ?? model.picks.first.flatMap { model.cachedImage($0) },
                            working: working, share: share, openInstagram: openInstagram, save: save)
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 40)
            }
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $sharing) { ShareSheet(items: shareFiles).ignoresSafeArea() }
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

    private func share() {
        working = true
        Task {
            shareFiles = await model.postFiles()
            working = false
            if !shareFiles.isEmpty { sharing = true }
        }
    }

    private func openInstagram() {
        working = true
        Task {
            let url = await model.openInInstagram()
            working = false
            guard let url else { return }
            if UIApplication.shared.canOpenURL(url) {
                openURL(url)
            } else {
                model.message = "Instagram isn't installed. Use Share instead."
            }
        }
    }

    private func save() {
        working = true
        Task { await model.saveToPhotos(); working = false }
    }
}

struct PostContent: View {
    @Environment(AppModel.self) private var model
    var boardID: UUID
    var width: CGFloat
    var cover: UIImage?
    var working: Bool
    var share: () -> Void
    var openInstagram: () -> Void
    var save: () -> Void

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 20) {
            Text("Your post").font(.screenTitle).foregroundStyle(Theme.ink).padding(.top, 4)

            // Feed posts show at 4:5; the first photo sets the crop for the whole carousel.
            FillImage(image: cover)
                .frame(width: width, height: width * 5 / 4)
                .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if model.picks.count > 1 {
                        Text("1/\(model.picks.count)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.black.opacity(0.55), in: Capsule()).padding(10)
                    }
                }

            PickStrip(width: width)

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

            VStack(spacing: 10) {
                Button(action: share) {
                    HStack(spacing: 8) {
                        if working { ProgressView().tint(Theme.onAccent) }
                        Text("Share to Instagram")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(working || model.picks.isEmpty)
                HStack(spacing: 10) {
                    Button("Open Instagram", action: openInstagram).buttonStyle(QuietButtonStyle())
                    Button("Save to Photos", action: save).buttonStyle(QuietButtonStyle())
                }
                .disabled(working || model.picks.isEmpty)
                Text("Share opens the share sheet: choose Instagram, then Feed for a carousel or Stories. Open Instagram starts a new post with the first photo.")
                    .font(.caption).foregroundStyle(Theme.inkFaint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The picks in post order. Tap one to make it the first photo; tap the x to drop it.
struct PickStrip: View {
    @Environment(AppModel.self) private var model
    var width: CGFloat

    var body: some View {
        let side: CGFloat = 54
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Order", trailing: "Tap a photo to put it first")
            ViewThatFits(in: .horizontal) {
                row(side: side)
                ScrollView(.horizontal, showsIndicators: false) { row(side: side) }
            }
        }
    }

    private func row(side: CGFloat) -> some View {
        HStack(spacing: Theme.gutter) {
            ForEach(Array(model.picks.enumerated()), id: \.element) { i, id in
                PhotoThumb(id: id)
                    .frame(width: side, height: side * 5 / 4)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        if i == 0 { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2) }
                    }
                    .overlay(alignment: .topTrailing) {
                        Button { model.togglePick(id) } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                                .symbolRenderingMode(.palette).foregroundStyle(.white, Color.black.opacity(0.6))
                        }
                        .padding(3)
                    }
                    .onTapGesture { if i > 0 { model.movePick(from: IndexSet(integer: i), to: 0) } }
            }
        }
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

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
