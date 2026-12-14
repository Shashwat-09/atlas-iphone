import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// Loads cover pictures with the session cookie and Origin (LaptopAccount.request adds both) and keeps them in memory.
@MainActor
final class CoverLoader {
    static let shared = CoverLoader()

    private let cache = NSCache<NSNumber, UIImage>()
    private var inflight: [Int: Task<UIImage?, Never>] = [:]

    private init() {
        cache.countLimit = 150
    }

    func cached(_ id: Int) -> UIImage? {
        return cache.object(forKey: NSNumber(value: id))
    }

    func image(id: Int, path: String, account: LaptopAccount) async -> UIImage? {
        if let c = cached(id) { return c }
        if let running = inflight[id] { return await running.value }
        let request = account.request(path)
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            guard let result = try? await URLSession.shared.data(for: request) else { return nil }
            guard let http = result.1 as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return UIImage(data: result.0)
        }
        inflight[id] = task
        let img = await task.value
        inflight[id] = nil
        if let img = img { cache.setObject(img, forKey: NSNumber(value: id)) }
        return img
    }

    func clear() {
        cache.removeAllObjects()
    }
}

/// A cover at the right shape for its kind (9:16 reels, 16:9 links, square notes). Without a picture: a calm block
/// with a small symbol.
struct CoverView: View {
    let brief: SaveBrief
    let account: LaptopAccount?
    @Environment(\.look) private var look
    @State private var image: UIImage?

    var body: some View {
        look.palette.surface2
            .aspectRatio(SaveTabs.aspect(brief.kind), contentMode: .fit)
            .overlay {
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: SaveTabs.icon(brief.kind))
                        .font(.title2)
                        .foregroundStyle(look.palette.ink2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: min(look.radius, 14), style: .continuous))
            .accessibilityHidden(true)
            .task(id: "\(brief.id)|\(brief.cover)") {
                guard brief.cover, let account = account else { return }
                if let c = CoverLoader.shared.cached(brief.id) {
                    image = c
                    return
                }
                image = await CoverLoader.shared.image(id: brief.id, path: brief.coverPath, account: account)
            }
    }
}
