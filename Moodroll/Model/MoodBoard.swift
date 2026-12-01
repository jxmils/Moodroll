import CoreGraphics
import Foundation

/// One inspiration picture on a board.
struct MoodImage: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    /// Where it came from: a link, or "Photos".
    var source: String
    var addedAt: Date
    var aspect: Double
    var signature: ImageSignature
}

struct MoodBoard: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    var images: [MoodImage]
    var weights: MatchWeights

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), images: [MoodImage] = [], weights: MatchWeights = MatchWeights()) {
        self.id = id; self.name = name; self.createdAt = createdAt; self.images = images; self.weights = weights
    }

    var profile: AestheticProfile? { AestheticProfile(signatures: images.map(\.signature)) }
}

/// Boards and their pictures, stored in the app's own folder. Nothing leaves the phone.
final class BoardStore: @unchecked Sendable {
    let root: URL
    private let lock = NSLock()

    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("Boards"), withIntermediateDirectories: true)
    }

    static var standard: BoardStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return BoardStore(root: support.appendingPathComponent("Moodroll", isDirectory: true))
    }

    private var indexURL: URL { root.appendingPathComponent("boards.json") }

    func imageURL(board: UUID, image: UUID) -> URL {
        root.appendingPathComponent("Boards/\(board.uuidString)/\(image.uuidString).jpg")
    }

    func load() -> [MoodBoard] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        // Dates use the default (exact seconds as a number); ISO 8601 would drop fractions of a second.
        let decoder = JSONDecoder()
        return (try? decoder.decode([MoodBoard].self, from: data)) ?? []
    }

    func save(_ boards: [MoodBoard]) {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(boards) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// Saves the picture's file and returns its entry. The board itself is updated by the caller.
    func addImage(_ image: CGImage, to board: UUID, source: String, useVision: Bool = true) async throws -> MoodImage {
        let id = UUID()
        let url = imageURL(board: board, image: id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = ImageFile.jpeg(image) else { throw ImportError.badImage }
        try data.write(to: url, options: .atomic)
        let signature = await ImageAnalyzer.signature(of: image, useVision: useVision)
        return MoodImage(id: id, source: source, addedAt: Date(), aspect: Double(image.width) / Double(max(image.height, 1)),
                         signature: signature)
    }

    func removeFiles(board: UUID, image: UUID? = nil) {
        if let image {
            try? FileManager.default.removeItem(at: imageURL(board: board, image: image))
        } else {
            try? FileManager.default.removeItem(at: root.appendingPathComponent("Boards/\(board.uuidString)"))
        }
    }

    func cgImage(board: UUID, image: UUID, maxSide: Int = 900) -> CGImage? {
        guard let data = try? Data(contentsOf: imageURL(board: board, image: image)) else { return nil }
        return ImageFile.downsample(data, maxSide: maxSide)
    }
}

/// Signatures of camera-roll photos, kept between scans so only new or edited photos are analysed again.
final class SignatureCache: @unchecked Sendable {
    struct Entry: Codable {
        var modified: Date?
        var created: Date?
        var signature: ImageSignature
    }

    let url: URL
    private(set) var entries: [String: Entry]
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url), let decoded = try? PropertyListDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    static var standard: SignatureCache {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SignatureCache(url: support.appendingPathComponent("Moodroll/camera-roll.plist"))
    }

    func signature(id: String, modified: Date?) -> ImageSignature? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[id], entry.modified == modified else { return nil }
        return entry.signature
    }

    func store(id: String, modified: Date?, created: Date?, signature: ImageSignature) {
        lock.lock(); defer { lock.unlock() }
        entries[id] = Entry(modified: modified, created: created, signature: signature)
    }

    /// Drops photos that are no longer in the library, then writes the cache.
    func save(keeping ids: Set<String>? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let ids { entries = entries.filter { ids.contains($0.key) } }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(entries) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    func clear() {
        lock.lock(); entries = [:]; lock.unlock()
        try? FileManager.default.removeItem(at: url)
    }
}
