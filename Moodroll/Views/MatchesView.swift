import SwiftUI

/// Your camera-roll photos ranked by how well they fit a board.
struct MatchesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var boardID: UUID
    @Binding var path: [Route]
    @State private var detail: Match?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                MatchesContent(boardID: boardID, width: geo.size.width - Theme.margin * 2,
                               openSettings: { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } },
                               showDetail: { detail = $0 })
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 110)
            }
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !model.picks.isEmpty {
                Button { path.append(.post(boardID)) } label: {
                    Text(model.picks.count == 1 ? "Preview post with 1 photo" : "Preview post with \(model.picks.count) photos")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, Theme.margin).padding(.top, 12).padding(.bottom, 8)
                .background(Theme.background.opacity(0.96))
            }
        }
        .sheet(item: $detail) { match in MatchDetail(match: match).presentationDetents([.medium, .large]) }
        .onAppear {
            model.refreshAccess()
            if model.matchedBoardID != boardID || model.scanState == .idle { model.findMatches(for: boardID) }
        }
        .onDisappear { if case .scanning = model.scanState { model.cancelScan() } }
    }
}

struct MatchesContent: View {
    @Environment(AppModel.self) private var model
    var boardID: UUID
    var width: CGFloat
    var openSettings: () -> Void
    var showDetail: (Match) -> Void
    /// The grid stops here; past this the photos no longer fit the look and only slow the screen down.
    static let shownLimit = 240

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Matches").font(.screenTitle).foregroundStyle(Theme.ink)
                if let board = model.board(boardID) {
                    Text("for \(board.name)").font(.system(size: 15)).foregroundStyle(Theme.inkSoft)
                }
            }
            .padding(.top, 4)

            Picker("Photos from", selection: $model.scanRange) {
                ForEach(ScanRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: model.scanRange) { _, _ in model.findMatches(for: boardID) }

            switch model.access {
            case .denied:
                AccessNeeded(openSettings: openSettings)
            default:
                if model.access == .limited { LimitedNote(openSettings: openSettings) }
                status
                if !model.suggested.isEmpty { SuggestedPost(matches: model.suggested, width: width) }
                if !model.matches.isEmpty {
                    TuneLook(boardID: boardID)
                    SectionLabel("Best fits", trailing: model.matches.count > Self.shownLimit ? "Top \(Self.shownLimit)" : "\(model.matches.count)")
                    MatchGrid(matches: Array(model.matches.prefix(Self.shownLimit)), width: width, showDetail: showDetail)
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.scanState {
        case .scanning(let done, let total):
            VStack(alignment: .leading, spacing: 8) {
                Text(total == 0 ? "Opening your photos" : "Looking through \(total.formatted()) photos")
                    .font(.label).foregroundStyle(Theme.ink)
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(max(total, 1))).tint(Theme.accent)
                    Text("The first look takes a while. After that, only new photos are read.")
                        .font(.caption).foregroundStyle(Theme.inkFaint)
                } else {
                    ProgressView().tint(Theme.accent)
                }
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        case .finished(let scanned) where model.matches.isEmpty:
            Text(scanned == 0 ? "No photos in this period. Try a longer one." : "Nothing here fits this look yet. Try a longer period.")
                .font(.label).foregroundStyle(Theme.inkSoft)
        default:
            EmptyView()
        }
    }
}

/// The best few photos, already de-duplicated: one tap to use them as the post.
struct SuggestedPost: View {
    @Environment(AppModel.self) private var model
    var matches: [Match]
    var width: CGFloat

    var body: some View {
        let side = (width - 28 - Theme.gutter * 2) / 3
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Suggested post").font(.cardTitle).foregroundStyle(Theme.ink)
                Spacer()
                Text("\(matches.count) photos").font(.caption).foregroundStyle(Theme.inkFaint)
            }
            VStack(spacing: Theme.gutter) {
                ForEach(Array(stride(from: 0, to: matches.count, by: 3)), id: \.self) { row in
                    HStack(spacing: Theme.gutter) {
                        ForEach(matches[row..<min(row + 3, matches.count)]) { m in
                            PhotoThumb(id: m.id)
                                .frame(width: side, height: side * 4 / 3)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            Button(model.picks == matches.map(\.id) ? "Picked" : "Use these \(matches.count)") { model.useSuggested() }
                .buttonStyle(QuietButtonStyle())
                .disabled(model.picks == matches.map(\.id))
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// One slider: match on colour and light only, or also on what is in the photo.
struct TuneLook: View {
    @Environment(AppModel.self) private var model
    var boardID: UUID

    var body: some View {
        let value = Binding(get: { model.board(boardID)?.weights.subject ?? MatchWeights().subject },
                            set: { model.setSubjectWeight($0, board: boardID) })
        VStack(spacing: 4) {
            Slider(value: value, in: 0...1).tint(Theme.accent)
            HStack {
                Text("Colour and light").font(.caption).foregroundStyle(Theme.inkFaint)
                Spacer()
                Text("Also the subject").font(.caption).foregroundStyle(Theme.inkFaint)
            }
        }
    }
}

/// Three columns of square photos with their match score. Tap to pick; press and hold for why.
struct MatchGrid: View {
    @Environment(AppModel.self) private var model
    var matches: [Match]
    var width: CGFloat
    var showDetail: (Match) -> Void

    var body: some View {
        let side = (width - Theme.gutter * 2) / 3
        LazyVStack(spacing: Theme.gutter) {
            ForEach(Array(stride(from: 0, to: matches.count, by: 3)), id: \.self) { row in
                HStack(spacing: Theme.gutter) {
                    ForEach(matches[row..<min(row + 3, matches.count)]) { m in cell(m, side: side) }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func cell(_ m: Match, side: CGFloat) -> some View {
        let number = model.picks.firstIndex(of: m.id).map { $0 + 1 }
        return PhotoThumb(id: m.id)
            .frame(width: side, height: side)
            .overlay(alignment: .bottomLeading) { ScoreBadge(percent: m.percent).padding(6) }
            .overlay(alignment: .topTrailing) { PickMark(number: number).padding(6) }
            .overlay {
                if number != nil {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { model.togglePick(m.id) }
            .onLongPressGesture { showDetail(m) }
            .accessibilityLabel("Photo, \(m.percent) percent match")
            .accessibilityAddTraits(number == nil ? .isButton : [.isButton, .isSelected])
    }
}

/// Why a photo fits, part by part.
struct MatchDetail: View {
    @Environment(AppModel.self) private var model
    var match: Match

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PhotoThumb(id: match.id)
                .frame(height: 240).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            HStack(alignment: .firstTextBaseline) {
                Text("\(match.percent)% match").font(.screenTitle).foregroundStyle(Theme.ink)
                Spacer()
                if let date = match.date { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.inkFaint) }
            }
            if !match.reasons.isEmpty { LookWords(words: match.reasons, color: Theme.accent) }
            part("Colours", match.paletteScore)
            part("Light and tone", match.toneScore)
            if let c = match.contentScore { part("Subject", c) }
            if let q = match.qualityScore { part("Photo quality", q) }
            Button(model.picks.contains(match.id) ? "Remove from post" : "Add to post") { model.togglePick(match.id) }
                .buttonStyle(PrimaryButtonStyle())
            Spacer(minLength: 0)
        }
        .padding(Theme.margin)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private func part(_ name: String, _ value: Double) -> some View {
        HStack {
            Text(name).font(.label).foregroundStyle(Theme.inkSoft).frame(width: 120, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.raised)
                    Capsule().fill(Theme.accent).frame(width: geo.size.width * min(1, max(0.02, value)))
                }
            }
            .frame(height: 6)
            Text("\(Int((value * 100).rounded()))").font(.caption.monospacedDigit()).foregroundStyle(Theme.inkFaint).frame(width: 30, alignment: .trailing)
        }
    }
}

struct AccessNeeded: View {
    var openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Moodroll needs to see your photos").font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Photos are read on this iPhone to find the ones that fit. Nothing is uploaded.")
                .font(.system(size: 14)).foregroundStyle(Theme.inkSoft)
            Button("Open Settings", action: openSettings).buttonStyle(PrimaryButtonStyle())
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

struct LimitedNote: View {
    var openSettings: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(Theme.inkSoft)
            VStack(alignment: .leading, spacing: 4) {
                Text("Moodroll can only see the photos you selected.").font(.label).foregroundStyle(Theme.ink)
                Button("Allow all photos in Settings", action: openSettings).font(.label).foregroundStyle(Theme.accent)
            }
        }
    }
}
