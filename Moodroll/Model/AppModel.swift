import CoreGraphics
import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    // MARK: Dependencies
    let store: BoardStore
    let cache: SignatureCache
    let photos: any PhotoSource
    let fetcher: InspirationFetcher
    var useVision: Bool

    // MARK: Boards
    private(set) var boards: [MoodBoard] = []
    var message: String?

    /// Decoded board pictures and camera-roll thumbnails, by id. Not observed: views load their own picture,
    /// so one thumbnail arriving doesn't redraw every screen, and the cache can't grow without limit.
    @ObservationIgnored let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 150 * 1024 * 1024
        return cache
    }()

    func cachedImage(_ key: String) -> UIImage? { imageCache.object(forKey: key as NSString) }

    func cache(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        imageCache.setObject(image, forKey: key as NSString, cost: cost)
    }

    // MARK: Importing
    struct ImportJob: Equatable { var label: String; var done: Int; var total: Int }
    private(set) var importJob: ImportJob?

    // MARK: Matching
    enum ScanState: Equatable { case idle, scanning(done: Int, total: Int), finished(scanned: Int) }
    private(set) var scanState: ScanState = .idle
    private(set) var matches: [Match] = []
    private(set) var suggested: [Match] = []
    private(set) var matchedBoardID: UUID?
    var scanRange: ScanRange = .sixMonths
    var hideUtility = true
    private var signatures: [String: ImageSignature] = [:]
    private var refs: [String: PhotoRef] = [:]
    private var scanTask: Task<Void, Never>?
    private(set) var access: PhotoAccess

    // MARK: Posting
    /// Picked photos in post order.
    var picks: [String] = []
    var lookStrength: Double = 0
    static let maxPicks = 20

    init(store: BoardStore = .standard, cache: SignatureCache = .standard, photos: any PhotoSource = LibraryPhotoSource(),
         fetcher: InspirationFetcher = InspirationFetcher(), useVision: Bool = true) {
        self.store = store
        self.cache = cache
        self.photos = photos
        self.fetcher = fetcher
        self.useVision = useVision
        self.access = photos.access()
        boards = store.load()
    }

    func board(_ id: UUID) -> MoodBoard? { boards.first { $0.id == id } }

    // MARK: Board editing

    @discardableResult
    func createBoard(named name: String) -> MoodBoard {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let board = MoodBoard(name: trimmed.isEmpty ? "Untitled" : trimmed)
        boards.insert(board, at: 0)
        store.save(boards)
        return board
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.name = trimmed }
    }

    func deleteBoard(_ id: UUID) {
        boards.removeAll { $0.id == id }
        store.removeFiles(board: id)
        store.save(boards)
        if matchedBoardID == id { resetMatches() }
    }

    func removeImage(_ imageID: UUID, from boardID: UUID) {
        update(boardID) { $0.images.removeAll { $0.id == imageID } }
        store.removeFiles(board: boardID, image: imageID)
        imageCache.removeObject(forKey: imageID.uuidString as NSString)
        if matchedBoardID == boardID { rerank() }
    }

    func setSubjectWeight(_ value: Double, board id: UUID) {
        update(id) { $0.weights.subject = min(1, max(0, value)) }
        if matchedBoardID == id { rerank() }
    }

    private func update(_ id: UUID, _ change: (inout MoodBoard) -> Void) {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        change(&boards[i])
        store.save(boards)
    }

    // MARK: Adding inspiration

    /// Adds pictures already in hand (from Photos or the clipboard).
    func addImages(_ images: [CGImage], to boardID: UUID, source: String) async {
        importJob = ImportJob(label: "Adding pictures", done: 0, total: images.count)
        defer { importJob = nil }
        for image in images {
            await addOne(image, to: boardID, source: source)
            importJob?.done += 1
        }
    }

    /// Reads a pasted link (or text containing one) and adds its pictures. Returns how many were added.
    @discardableResult
    func addLink(_ text: String, to boardID: UUID) async -> Int {
        guard let url = InspirationLink.firstURL(in: text) ?? URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let link = InspirationLink.classify(url) else {
            message = ImportError.unsupportedLink.localizedDescription
            return 0
        }
        importJob = ImportJob(label: label(for: link), done: 0, total: 0)
        defer { importJob = nil }
        do {
            let urls = try await fetcher.imageURLs(for: link)
            importJob?.total = urls.count
            var added = 0
            for imageURL in urls {
                if let image = try? await fetcher.image(at: imageURL) {
                    await addOne(image, to: boardID, source: url.absoluteString)
                    added += 1
                }
                importJob?.done += 1
            }
            if added == 0 { throw ImportError.noImages }
            message = added == 1 ? "Added 1 picture." : "Added \(added) pictures."
            return added
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "Couldn't read that link. Check your connection and try again."
            return 0
        }
    }

    private func label(for link: InspirationLink) -> String {
        switch link {
        case .pinterestBoard: "Reading Pinterest board"
        case .pinterestPin: "Reading pin"
        case .arenaChannel: "Reading Are.na channel"
        case .image, .page: "Reading link"
        }
    }

    private func addOne(_ image: CGImage, to boardID: UUID, source: String) async {
        guard board(boardID) != nil, let entry = try? await store.addImage(image, to: boardID, source: source, useVision: useVision) else { return }
        cache(UIImage(cgImage: ImageFile.resized(image, maxSide: 600)), for: entry.id.uuidString)
        update(boardID) { $0.images.insert(entry, at: 0) }
        if matchedBoardID == boardID { rerank() }
    }

    func boardThumbnail(board: UUID, image: UUID) -> UIImage? {
        let key = image.uuidString
        if let cached = cachedImage(key) { return cached }
        guard let cg = store.cgImage(board: board, image: image, maxSide: 600) else { return nil }
        let ui = UIImage(cgImage: cg)
        cache(ui, for: key)
        return ui
    }

    // MARK: Camera roll

    func requestAccess() async {
        access = await photos.requestAccess()
    }

    func refreshAccess() { access = photos.access() }

    /// Scans the camera roll for `boardID`'s look. Earlier results come from the cache, so repeat scans are quick.
    func findMatches(for boardID: UUID) {
        scanTask?.cancel()
        guard let board = board(boardID), !board.images.isEmpty else { return }
        if matchedBoardID != boardID { picks = [] }
        matchedBoardID = boardID
        matches = []; suggested = []
        scanState = .scanning(done: 0, total: 0)
        let range = scanRange
        let scanner = CameraRollScanner(source: photos, cache: cache, useVision: useVision)
        scanTask = Task {
            if access == .notDetermined { await requestAccess() }
            guard access == .full || access == .limited else { scanState = .idle; return }
            let found = await photos.photos(in: range, limit: 5000)
            refs = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            scanState = .scanning(done: 0, total: found.count)
            let result = await scanner.signatures(for: found) { progress in
                Task { @MainActor [weak self] in
                    guard let self, case .scanning = self.scanState else { return }
                    self.scanState = .scanning(done: progress.done, total: progress.total)
                }
            }
            guard !Task.isCancelled else { return }
            signatures = result
            rerank()
            scanState = .finished(scanned: result.count)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanState = matches.isEmpty ? .idle : .finished(scanned: signatures.count)
    }

    /// Scores what has been scanned against the current board again (after the board or weights change).
    func rerank() {
        guard let id = matchedBoardID, let board = board(id), let profile = board.profile else { matches = []; suggested = []; return }
        let candidates = signatures.compactMap { key, sig -> (id: String, signature: ImageSignature, date: Date?)? in
            if !hideUtility && sig.isUtility {
                var visible = sig; visible.isUtility = false
                return (key, visible, refs[key]?.created)
            }
            return (key, sig, refs[key]?.created)
        }
        matches = Matcher.rank(candidates, profile: profile, weights: board.weights)
        suggested = Matcher.suggestedSet(from: matches, signatures: signatures, count: 6)
        picks = picks.filter { id in matches.contains { $0.id == id } }
    }

    func resetMatches() {
        scanTask?.cancel()
        matches = []; suggested = []; picks = []; matchedBoardID = nil; scanState = .idle
    }

    func match(_ id: String) -> Match? { matches.first { $0.id == id } }

    func thumbnail(photo id: String) async -> UIImage? {
        if let cached = cachedImage(id) { return cached }
        guard let cg = await photos.image(id: id, maxSide: 420) else { return nil }
        let ui = UIImage(cgImage: cg)
        cache(ui, for: id)
        return ui
    }

    // MARK: Picking

    func togglePick(_ id: String) {
        if let i = picks.firstIndex(of: id) { picks.remove(at: i) }
        else if picks.count < Self.maxPicks { picks.append(id) }
        else { message = "Instagram posts hold up to \(Self.maxPicks) photos." }
    }

    func useSuggested() { picks = suggested.map(\.id) }

    func movePick(from source: IndexSet, to destination: Int) { picks.move(fromOffsets: source, toOffset: destination) }

    // MARK: Posting

    /// Full-size copies of the picks, graded toward the board when `lookStrength` > 0.
    func preparePost(maxSide: Int = 2160) async -> [CGImage] {
        let profile = matchedBoardID.flatMap { board($0)?.profile }
        let strength = lookStrength
        var out: [CGImage] = []
        for id in picks {
            guard let image = await photos.image(id: id, maxSide: maxSide) else { continue }
            if strength > 0, let profile, let graded = LookTransfer.match(image, to: profile, strength: strength) {
                out.append(graded)
            } else {
                out.append(image)
            }
        }
        return out
    }

    /// JPEG files of the post, ready for the share sheet.
    func postFiles() async -> [URL] {
        let images = await preparePost()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Moodroll-post", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return images.enumerated().compactMap { i, image in
            let url = folder.appendingPathComponent(String(format: "Moodroll-%02d.jpg", i + 1))
            guard let data = ImageFile.jpeg(image, quality: 0.94), (try? data.write(to: url)) != nil else { return nil }
            return url
        }
    }

    /// Instagram's own entry point for a photo already in the library.
    static func instagramURL(for localIdentifier: String) -> URL? {
        var components = URLComponents()
        components.scheme = "instagram"
        components.host = "library"
        components.queryItems = [URLQueryItem(name: "LocalIdentifier", value: localIdentifier)]
        return components.url
    }

    /// Opens Instagram on the first pick. Graded copies are saved to Photos first, since Instagram reads from the library.
    func openInInstagram() async -> URL? {
        guard let first = picks.first else { return nil }
        if lookStrength > 0 {
            let images = await preparePost()
            do {
                let ids = try await photos.save(images)
                message = images.count == 1 ? "Saved the edited photo to Photos." : "Saved \(images.count) edited photos to Photos."
                return ids.first.flatMap(Self.instagramURL(for:))
            } catch {
                message = "Couldn't save to Photos. Allow Moodroll to add photos in Settings."
                return nil
            }
        }
        return Self.instagramURL(for: first)
    }

    func saveToPhotos() async {
        let images = await preparePost()
        do {
            _ = try await photos.save(images)
            message = images.count == 1 ? "Saved to Photos." : "Saved \(images.count) photos to Photos."
        } catch {
            message = "Couldn't save to Photos. Allow Moodroll to add photos in Settings."
        }
    }
}
