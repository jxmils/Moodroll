import PhotosUI
import SwiftUI

/// Adds pictures to a board from a link (Pinterest pin or board, Are.na, any page) or from Photos.
struct AddInspirationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var boardID: UUID
    @State private var link = ""
    @State private var picked: [PhotosPickerItem] = []
    @FocusState private var linkFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel("From a link")
                        HStack(spacing: 8) {
                            TextField("Pinterest pin or board link", text: $link)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .focused($linkFocused)
                                .onSubmit(addLink)
                                .padding(.horizontal, 12).padding(.vertical, 12)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
                            PasteButton(payloadType: String.self) { strings in
                                guard let text = strings.first else { return }
                                Task { @MainActor in link = text; addLink() }
                            }
                            .labelStyle(.iconOnly)
                            .buttonBorderShape(.roundedRectangle(radius: 12))
                            .tint(Theme.raised)
                        }
                        Button("Add from link", action: addLink)
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || model.importJob != nil)
                        LinkHelp()
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel("From Photos")
                        PhotosPicker(selection: $picked, maxSelectionCount: 40, matching: .images, photoLibrary: .shared()) {
                            Label("Choose screenshots or saved pins", systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(QuietButtonStyle())
                        .disabled(model.importJob != nil)
                        Text("Screenshots work well. Crop out app buttons and captions if you can.")
                            .font(.caption).foregroundStyle(Theme.inkFaint)
                    }

                    if let job = model.importJob { ImportProgress(job: job) }
                    if let message = model.message {
                        Text(message).font(.label).foregroundStyle(Theme.inkSoft)
                    }
                }
                .padding(Theme.margin)
            }
            .background(Theme.background)
            .navigationTitle("Add pictures")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.foregroundStyle(Theme.accent) }
            }
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await importPhotos(items) }
            }
            .onAppear { model.message = nil }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func addLink() {
        let text = link
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, model.importJob == nil else { return }
        linkFocused = false
        Task {
            let added = await model.addLink(text, to: boardID)
            if added > 0 { link = "" }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        var images: [CGImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let image = ImageFile.downsample(data) {
                images.append(image)
            }
        }
        await model.addImages(images, to: boardID, source: "Photos")
        model.message = images.count == 1 ? "Added 1 picture." : "Added \(images.count) pictures."
    }
}

/// Where to find each kind of link.
struct LinkHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            tip("Pin", "In Pinterest, tap Share, then Copy link.")
            tip("Board", "Open the board, tap Share, then Copy link. Moodroll reads up to 60 of its pins. The board must be public.")
            tip("Others", "Are.na channels, image links and most web pages work too.")
        }
    }

    private func tip(_ title: String, _ text: String) -> some View {
        (Text(title + "  ").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.inkSoft)
            + Text(text).font(.caption).foregroundColor(Theme.inkFaint))
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ImportProgress: View {
    var job: AppModel.ImportJob

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(job.label).font(.label).foregroundStyle(Theme.ink)
                Spacer()
                if job.total > 0 { Text("\(job.done) of \(job.total)").font(.caption.monospacedDigit()).foregroundStyle(Theme.inkFaint) }
            }
            if job.total > 0 {
                ProgressView(value: Double(job.done), total: Double(job.total)).tint(Theme.accent)
            } else {
                ProgressView().tint(Theme.accent)
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}
