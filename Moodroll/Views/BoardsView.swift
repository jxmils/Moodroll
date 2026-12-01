import SwiftUI

enum Route: Hashable {
    case board(UUID)
    case matches(UUID)
    case post(UUID)
}

/// Home: your mood boards.
struct BoardsView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [Route]
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                BoardsContent(width: geo.size.width - Theme.margin * 2,
                              open: { path.append(.board($0)) },
                              newBoard: { newName = ""; naming = true })
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 40)
            }
        }
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .alert("New board", isPresented: $naming) {
            TextField("Name, e.g. Summer film", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { path.append(.board(model.createBoard(named: newName).id)) }
        } message: {
            Text("A board holds the pictures whose look you want your posts to match.")
        }
    }
}

struct BoardsContent: View {
    @Environment(AppModel.self) private var model
    var width: CGFloat
    var open: (UUID) -> Void
    var newBoard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Moodroll").font(.wordmark).foregroundStyle(Theme.ink)
                Text("Find the photos in your camera roll that fit your feed.")
                    .font(.system(size: 15)).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 12)

            if model.boards.isEmpty {
                EmptyHome(newBoard: newBoard)
            } else {
                ForEach(model.boards) { board in
                    Button { open(board.id) } label: { BoardCard(board: board, width: width) }
                        .buttonStyle(.plain)
                }
                Button(action: newBoard) { Label("New board", systemImage: "plus") }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }
}

/// First run: what Moodroll does, in three steps.
struct EmptyHome: View {
    var newBoard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            step(1, "Collect the look", "Paste a Pinterest board or pin, or add screenshots of posts you love.")
            step(2, "Find your matches", "Moodroll reads the colours, light and subjects, then ranks your own photos by how well they fit.")
            step(3, "Pick and post", "Choose your favourites, preview them on a grid, nudge the colours to match, and save fresh copies so they're easy to find when you post.")
            Button("Start a board", action: newBoard).buttonStyle(PrimaryButtonStyle()).padding(.top, 6)
            Text("Everything is analysed on your phone. Your photos are never uploaded.")
                .font(.caption).foregroundStyle(Theme.inkFaint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.hairline))
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.system(size: 15, weight: .bold).monospacedDigit()).foregroundStyle(Theme.accent).frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.cardTitle).foregroundStyle(Theme.ink)
                Text(detail).font(.system(size: 14)).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A board on the home screen: a three-picture collage, its name and its look in words.
struct BoardCard: View {
    var board: MoodBoard
    var width: CGFloat

    var body: some View {
        let images = Array(board.images.prefix(3))
        let height: CGFloat = 188
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                cell(images.first).frame(width: width * 0.62 - 2, height: height)
                VStack(spacing: 4) {
                    cell(images.dropFirst().first).frame(width: width * 0.38 - 2, height: height / 2 - 2)
                    cell(images.dropFirst(2).first).frame(width: width * 0.38 - 2, height: height / 2 - 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            HStack(alignment: .firstTextBaseline) {
                Text(board.name).font(.cardTitle).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer()
                Text(board.images.count == 1 ? "1 picture" : "\(board.images.count) pictures")
                    .font(.caption).foregroundStyle(Theme.inkFaint)
            }
            if let profile = board.profile {
                LookWords(words: profile.words)
            } else {
                Text("No pictures yet").font(.label).foregroundStyle(Theme.inkFaint)
            }
        }
    }

    @ViewBuilder private func cell(_ image: MoodImage?) -> some View {
        if let image { BoardImageView(board: board.id, image: image.id) } else { Theme.surface }
    }
}
