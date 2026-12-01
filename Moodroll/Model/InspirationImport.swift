import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A link someone pasted or shared, and what Moodroll will do with it.
enum InspirationLink: Equatable {
    /// A whole Pinterest board: read through its public RSS feed.
    case pinterestBoard(user: String, board: String)
    /// One pin, or a pin.it share link (which redirects to one).
    case pinterestPin(URL)
    /// An Are.na channel, read through Are.na's public API.
    case arenaChannel(slug: String)
    /// A link straight to an image file.
    case image(URL)
    /// Any other web page: Moodroll uses its preview image (og:image).
    case page(URL)

    /// Pinterest paths that are not boards.
    static let pinterestReserved: Set<String> = ["pin", "search", "ideas", "today", "explore", "settings", "business",
                                                  "_", "categories", "topics", "videos", "shopping", "about", "login",
                                                  "password", "resource", "home", "news_hub", "notifications", "board"]

    static func classify(_ url: URL) -> InspirationLink? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if host == "pin.it" { return .pinterestPin(url) }
        if host.contains("pinterest.") {
            if parts.first == "pin", parts.count >= 2 { return .pinterestPin(url) }
            if parts.count >= 2, !pinterestReserved.contains(parts[0].lowercased()) {
                let board = parts[1].hasSuffix(".rss") ? String(parts[1].dropLast(4)) : parts[1]
                return .pinterestBoard(user: parts[0], board: board)
            }
            return parts.isEmpty ? nil : .page(url)
        }
        if host == "are.na" || host == "www.are.na", parts.count >= 2, parts[0] != "block" {
            return .arenaChannel(slug: parts[1])
        }
        if host.hasSuffix("pinimg.com") || ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(url.pathExtension.lowercased()) {
            return .image(url)
        }
        return .page(url)
    }

    /// The first http(s) link in some pasted text ("Check out this Pin! https://pin.it/abc").
    static func firstURL(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap(\.url).first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }
}

/// Pure text parsing, kept separate from networking so the self-test can feed it saved pages.
enum InspirationParser {
    /// Pinterest images come in fixed widths (/236x/, /474x/, /736x/, /originals/). 736 px is plenty and always exists.
    static func largePinterestImage(_ url: URL) -> URL {
        guard url.host?.hasSuffix("pinimg.com") == true else { return url }
        var parts = url.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count > 1, parts[1] == "originals" || parts[1].range(of: #"^\d+x(\d+)?$"#, options: .regularExpression) != nil {
            parts[1] = "736x"
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.path = parts.joined(separator: "/")
            // Originals can be PNG while the 736x copy is always JPEG.
            if let path = components?.path, path.hasSuffix(".png") || path.hasSuffix(".webp") || path.hasSuffix(".gif") {
                components?.path = (path as NSString).deletingPathExtension + ".jpg"
            }
            return components?.url ?? url
        }
        return url
    }

    /// Image links in a Pinterest board feed, in board order, without repeats.
    static func boardImages(rss: String, limit: Int = 60) -> [URL] {
        let unescaped = rss.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        let pattern = #"https://i\.pinimg\.com/[^"'<>\s]+?\.(?:jpe?g|png|webp|gif)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        var seen = Set<String>(), out: [URL] = []
        for m in regex.matches(in: unescaped, range: NSRange(unescaped.startIndex..., in: unescaped)) {
            guard let r = Range(m.range, in: unescaped), let url = URL(string: String(unescaped[r])) else { continue }
            let large = largePinterestImage(url)
            if seen.insert(large.absoluteString).inserted { out.append(large) }
            if out.count >= limit { break }
        }
        return out
    }

    /// The page's preview image: og:image, then twitter:image. Attribute order and quote style vary, so tags are read one by one.
    static func previewImage(html: String, base: URL? = nil) -> URL? {
        guard let tagRegex = try? NSRegularExpression(pattern: #"<meta\b[^>]*>"#, options: [.caseInsensitive]),
              let attrRegex = try? NSRegularExpression(pattern: #"([a-zA-Z:_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#) else { return nil }
        var found: [String: String] = [:]
        for tag in tagRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let tr = Range(tag.range, in: html) else { continue }
            let text = String(html[tr])
            var attrs: [String: String] = [:]
            for a in attrRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let k = Range(a.range(at: 1), in: text) else { continue }
                let v = Range(a.range(at: 2), in: text) ?? Range(a.range(at: 3), in: text)
                attrs[text[k].lowercased()] = v.map { String(text[$0]) } ?? ""
            }
            let key = (attrs["property"] ?? attrs["name"] ?? "").lowercased()
            if ["og:image", "og:image:url", "og:image:secure_url", "twitter:image"].contains(key), let content = attrs["content"],
               found[key] == nil { found[key] = content }
        }
        for key in ["og:image:secure_url", "og:image", "og:image:url", "twitter:image"] {
            if let raw = found[key]?.replacingOccurrences(of: "&amp;", with: "&"), let url = URL(string: raw, relativeTo: base)?.absoluteURL {
                return largePinterestImage(url)
            }
        }
        return nil
    }

    /// Image links from Pinterest's oEmbed answer (a fallback when a pin page hides its preview).
    static func oEmbedImage(json: Data) -> URL? {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let raw = object["thumbnail_url"] as? String, let url = URL(string: raw) else { return nil }
        return largePinterestImage(url)
    }

    /// Image blocks of an Are.na channel (API v2 "contents").
    static func arenaImages(json: Data, limit: Int = 60) -> [URL] {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let contents = object["contents"] as? [[String: Any]] else { return [] }
        return contents.compactMap { block -> URL? in
            guard let image = block["image"] as? [String: Any] else { return nil }
            for size in ["display", "large", "original"] {
                if let entry = image[size] as? [String: Any], let raw = entry["url"] as? String, let url = URL(string: raw) { return url }
            }
            return nil
        }.prefix(limit).map { $0 }
    }
}

enum ImportError: LocalizedError {
    case unsupportedLink, noImages, badImage, network(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedLink: "That doesn't look like a link Moodroll can read."
        case .noImages: "No pictures were found at that link. If it's a secret board, make it public or save the pins as screenshots."
        case .badImage: "That picture couldn't be opened."
        case .network(let message): message
        }
    }
}

/// Fetches pictures from links. Everything is read from public pages; no sign-in, nothing is sent anywhere else.
struct InspirationFetcher: Sendable {
    var session: URLSession = .shared
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// APIs (Are.na) get an honest app name; Are.na refuses browser-looking clients. Web pages get a phone browser's,
    /// so they serve the same preview tags a browser sees.
    static let apiUserAgent = "Moodroll/1.0 (iOS)"

    func get(_ url: URL, api: Bool = false) async throws -> (Data, URL) {
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue(api ? Self.apiUserAgent : Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw http.statusCode == 404 ? ImportError.noImages : ImportError.network("The site answered \(http.statusCode).")
        }
        return (data, response.url ?? url)
    }

    /// Image addresses behind a link, in order.
    func imageURLs(for link: InspirationLink) async throws -> [URL] {
        switch link {
        case .image(let url):
            return [InspirationParser.largePinterestImage(url)]
        case .pinterestBoard(let user, let board):
            let feed = URL(string: "https://www.pinterest.com/\(user)/\(board).rss")!
            let (data, _) = try await get(feed)
            let urls = InspirationParser.boardImages(rss: String(decoding: data, as: UTF8.self))
            if urls.isEmpty { throw ImportError.noImages }
            return urls
        case .pinterestPin(let url):
            let (data, finalURL) = try await get(url)
            // pin.it links land on the pin itself; if they land on a board, read the board.
            if url.host == "pin.it", case .pinterestBoard = InspirationLink.classify(finalURL) ?? .page(finalURL) {
                return try await imageURLs(for: InspirationLink.classify(finalURL)!)
            }
            if let image = InspirationParser.previewImage(html: String(decoding: data, as: UTF8.self), base: finalURL) { return [image] }
            var oembed = URLComponents(string: "https://www.pinterest.com/oembed.json")!
            oembed.queryItems = [URLQueryItem(name: "url", value: finalURL.absoluteString)]
            if let (json, _) = try? await get(oembed.url!), let image = InspirationParser.oEmbedImage(json: json) { return [image] }
            throw ImportError.noImages
        case .arenaChannel(let slug):
            let api = URL(string: "https://api.are.na/v2/channels/\(slug)/contents?per=60")!
            let (data, _) = try await get(api, api: true)
            let urls = InspirationParser.arenaImages(json: data)
            if urls.isEmpty { throw ImportError.noImages }
            return urls
        case .page(let url):
            let (data, finalURL) = try await get(url)
            // The "page" may itself be an image served without an image extension.
            if ImageFile.downsample(data, maxSide: 64) != nil { return [finalURL] }
            if let image = InspirationParser.previewImage(html: String(decoding: data, as: UTF8.self), base: finalURL) { return [image] }
            throw ImportError.noImages
        }
    }

    /// Downloads and shrinks one image.
    func image(at url: URL) async throws -> CGImage {
        let (data, _) = try await get(url)
        guard let image = ImageFile.downsample(data) else { throw ImportError.badImage }
        return image
    }
}

/// Image decoding and encoding with ImageIO, so it works the same in the app and the self-test.
enum ImageFile {
    /// Decodes `data` with its orientation applied, longest side at most `maxSide`.
    static func downsample(_ data: Data, maxSide: Int = 1280) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// A smaller copy, longest side at most `maxSide` (returns `image` if it is already small enough).
    static func resized(_ image: CGImage, maxSide: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxSide else { return image }
        let scale = Double(maxSide) / Double(longest)
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage() ?? image
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.88) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
