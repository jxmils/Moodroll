// Live import test against real public links (needs the network). Run with Tools/live-import.sh.
import Foundation
let f = InspirationFetcher()
let links = ["https://www.pinterest.com/pinterest/official-news/",
             "https://uk.pinterest.com/pin/424605071146459340/",
             "https://www.are.na/someone/b-w-film-photography",
             "https://www.apple.com/iphone/"]
let sem = DispatchSemaphore(value: 0)
Task {
    for s in links {
        let link = InspirationLink.classify(URL(string: s)!)!
        do {
            let urls = try await f.imageURLs(for: link)
            let img = try await f.image(at: urls[0])
            print("OK \(link): \(urls.count) images, first \(img.width)x\(img.height) \(urls[0].absoluteString.prefix(70))")
        } catch { print("ERR \(link): \(error)") }
    }
    sem.signal()
}
sem.wait()
