import SwiftUI

/// One mood board: its pictures, the look Moodroll read from them, and the way to matches.
struct BoardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var boardID: UUID
    @Binding var path: [Route]
    @State private var adding = false
    @State private var renaming = false
    @State private var confirmDelete = false
    @State private var newName = ""

    var body: some View {
        Group {
            if let board = model.board(boardID) {
                GeometryReader { geo in
                    ScrollView {
                        BoardContent(board: board, width: geo.size.width - Theme.margin * 2, add: { adding = true },
                                     remove: { model.removeImage($0, from: boardID) })
                            .padding(.horizontal, Theme.margin)
                            .padding(.bottom, 110)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    FindMatchesBar(count: board.images.count) {
                        model.findMatches(for: boardID)
                        path.append(.matches(boardID))
                    }
                }
            } else {
                Theme.background
            }
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { adding = true } label: { Label("Add pictures", systemImage: "plus") }
                    Button { newName = model.board(boardID)?.name ?? ""; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete board", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Theme.ink)
                }
            }
        }
        .sheet(isPresented: $adding) { AddInspirationView(boardID: boardID) }
        .alert("Rename board", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { model.rename(boardID, to: newName) }
        }
        .confirmationDialog("Delete this board and its pictures?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete board", role: .destructive) { model.deleteBoard(boardID); dismiss() }
        } message: {
            Text("Photos in your camera roll are not touched.")
        }
        .onAppear { if model.board(boardID)?.images.isEmpty == true { adding = true } }
    }
}

struct BoardContent: View {
    var board: MoodBoard
    var width: CGFloat
    var add: () -> Void
    var remove: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(board.name).font(.screenTitle).foregroundStyle(Theme.ink).padding(.top, 4)
            if let profile = board.profile {
                VStack(alignment: .leading, spacing: 10) {
                    LookWords(words: profile.words, font: .system(size: 15, weight: .medium), color: Theme.ink)
                    PaletteStrip(swatches: profile.palette)
                    if board.images.count < 5 {
                        Text("Add a few more pictures for a steadier read of the look. 10 to 30 works best.")
                            .font(.caption).foregroundStyle(Theme.inkFaint)
                    }
                }
            }
            HStack {
                SectionLabel("Pictures", trailing: "\(board.images.count)")
                Button(action: add) { Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent) }
                    .padding(.leading, 10)
            }
            if board.images.isEmpty {
                Button(action: add) {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.stack").font(.system(size: 26)).foregroundStyle(Theme.inkSoft)
                        Text("Add pins, boards or screenshots").font(.label).foregroundStyle(Theme.inkSoft)
                    }
                    .frame(maxWidth: .infinity).frame(height: 180)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Masonry(items: board.images, width: width, aspect: { $0.aspect }) { image in
                    BoardImageView(board: board.id, image: image.id)
                        .contextMenu {
                            Button(role: .destructive) { remove(image.id) } label: { Label("Remove from board", systemImage: "trash") }
                        }
                }
            }
        }
    }
}

/// The pinned main action on a board.
struct FindMatchesBar: View {
    var count: Int
    var action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) { Label("Find matches in my photos", systemImage: "sparkle.magnifyingglass") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(count == 0)
                .padding(.horizontal, Theme.margin)
                .padding(.top, 12)
                .padding(.bottom, 8)
        }
        .background(Theme.background.opacity(0.96))
    }
}
