import CoreGraphics
import Foundation
import Photos
import UIKit

enum PhotoAccess: Equatable, Sendable { case notDetermined, full, limited, denied }

enum ScanRange: String, CaseIterable, Codable, Identifiable, Sendable {
    case month, sixMonths, year, all
    var id: String { rawValue }

    var title: String {
        switch self {
        case .month: "Month"
        case .sixMonths: "6 months"
        case .year: "Year"
        case .all: "All"
        }
    }

    func since(_ now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .month: calendar.date(byAdding: .month, value: -1, to: now)
        case .sixMonths: calendar.date(byAdding: .month, value: -6, to: now)
        case .year: calendar.date(byAdding: .year, value: -1, to: now)
        case .all: nil
        }
    }
}

/// A camera-roll photo before it is analysed.
struct PhotoRef: Hashable, Sendable {
    var id: String
    var created: Date?
    var modified: Date?
}

/// Where camera-roll photos come from: PhotoKit in the app, sample images in the self-test and renders.
protocol PhotoSource: Sendable {
    func access() -> PhotoAccess
    func requestAccess() async -> PhotoAccess
    /// Photos to consider, newest first. Screenshots are left out.
    func photos(in range: ScanRange, limit: Int) async -> [PhotoRef]
    func image(id: String, maxSide: Int) async -> CGImage?
    /// Saves copies to the library, dated now and in a "Moodroll" album, and returns their new ids.
    func save(_ images: [CGImage]) async throws -> [String]
}

/// The real photo library.
struct LibraryPhotoSource: PhotoSource {
    static func map(_ status: PHAuthorizationStatus) -> PhotoAccess {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func access() -> PhotoAccess { Self.map(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func requestAccess() async -> PhotoAccess {
        Self.map(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    func photos(in range: ScanRange, limit: Int) async -> [PhotoRef] {
        let options = PHFetchOptions()
        var predicates = [
            NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue),
            NSPredicate(format: "(mediaSubtypes & %d) == 0", PHAssetMediaSubtype.photoScreenshot.rawValue),
        ]
        if let since = range.since() { predicates.append(NSPredicate(format: "creationDate >= %@", since as NSDate)) }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit
        let result = PHAsset.fetchAssets(with: options)
        var refs: [PhotoRef] = []
        refs.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            refs.append(PhotoRef(id: asset.localIdentifier, created: asset.creationDate, modified: asset.modificationDate))
        }
        return refs
    }

    func image(id: String, maxSide: Int) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        if maxSide > 1000 { return await fullImage(asset, maxSide: maxSide) }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        let side = CGFloat(maxSide)
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFit, options: options) { image, info in
                // High-quality requests answer once, but be safe about degraded or cancelled callbacks.
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: image?.cgImage)
            }
        }
    }

    /// Large copies for posting come from the original data, so orientation and quality are right.
    private func fullImage(_ asset: PHAsset, maxSide: Int) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.version = .current
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data.flatMap { ImageFile.downsample($0, maxSide: maxSide) })
            }
        }
    }

    static let albumTitle = "Moodroll"

    func save(_ images: [CGImage]) async throws -> [String] {
        let album = Self.existingAlbum()
        var ids: [String] = []
        let now = Date()
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            for (i, image) in images.enumerated() {
                guard let data = ImageFile.jpeg(image, quality: 0.94) else { continue }
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
                // Dated now, a second apart in post order, so they sit together at the top of the camera roll.
                request.creationDate = now.addingTimeInterval(Double(i - images.count))
                if let placeholder = request.placeholderForCreatedAsset {
                    placeholders.append(placeholder)
                    ids.append(placeholder.localIdentifier)
                }
            }
            let albumRequest = album.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: Self.albumTitle)
            albumRequest.addAssets(placeholders as NSArray)
        }
        return ids
    }

    private static func existingAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", albumTitle)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }
}

/// Analyses camera-roll photos against a board, reusing earlier results.
struct CameraRollScanner: Sendable {
    var source: any PhotoSource
    var cache: SignatureCache
    var useVision = true
    /// Pixel size the analysis reads. Vision's feature print works at ~300 px, so more would only cost time.
    var analysisSide = 360

    struct Progress: Sendable { var done: Int; var total: Int }

    /// Signatures for `refs`, analysing up to four at a time. Calls `progress` on the way.
    func signatures(for refs: [PhotoRef], progress: @Sendable @escaping (Progress) -> Void) async -> [String: ImageSignature] {
        var out: [String: ImageSignature] = [:]
        var todo: [PhotoRef] = []
        for ref in refs {
            if let cached = cache.signature(id: ref.id, modified: ref.modified) { out[ref.id] = cached } else { todo.append(ref) }
        }
        var done = out.count
        progress(Progress(done: done, total: refs.count))
        await withTaskGroup(of: (PhotoRef, ImageSignature?).self) { group in
            var iterator = todo.makeIterator()
            func addNext() {
                guard let ref = iterator.next() else { return }
                group.addTask {
                    guard !Task.isCancelled, let image = await source.image(id: ref.id, maxSide: analysisSide) else { return (ref, nil) }
                    return (ref, await ImageAnalyzer.signature(of: image, useVision: useVision))
                }
            }
            for _ in 0..<4 { addNext() }
            while let (ref, signature) = await group.next() {
                if let signature {
                    out[ref.id] = signature
                    cache.store(id: ref.id, modified: ref.modified, created: ref.created, signature: signature)
                }
                done += 1
                if done % 8 == 0 || done == refs.count { progress(Progress(done: done, total: refs.count)) }
                if done % 200 == 0 { cache.save() }
                if !Task.isCancelled { addNext() }
            }
        }
        cache.save()
        return out
    }
}
