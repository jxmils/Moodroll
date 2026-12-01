import SwiftUI

@main
struct MoodrollApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            BoardsView(path: $path)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .board(let id): BoardView(boardID: id, path: $path)
                    case .matches(let id): MatchesView(boardID: id, path: $path)
                    case .post(let id): PostView(boardID: id)
                    }
                }
        }
        .overlay(alignment: .top) { Toast() }
    }
}

/// Short messages ("Added 12 pictures.") that clear themselves, shown when no sheet is up to show them.
struct Toast: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let message = model.message {
            Text(message)
                .font(.label).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline))
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(3))
                    if model.message == message { withAnimation { model.message = nil } }
                }
                .onTapGesture { model.message = nil }
        }
    }
}
