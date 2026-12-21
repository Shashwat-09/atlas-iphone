import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// Loads cover pictures: from memory, then the copy SaveKeeper keeps on the phone, then the laptop with the session
/// cookie and Origin (LaptopAccount.request adds both).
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
        let file = SaveKeeper.coverURL(id)
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            if let url = file, let data = try? Data(contentsOf: url), let kept = UIImage(data: data) { return kept }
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

    /// A newer cover was kept: the next look takes that one.
    func forget(_ id: Int) {
        cache.removeObject(forKey: NSNumber(value: id))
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
    /// Optional: the peek (touch and hold) may be drawn without the app's model.
    @Environment(AtlasModel.self) private var model: AtlasModel?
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
            // Runs again when the laptop comes back, for a cover that was not on the phone.
            .task(id: "\(brief.id)|\(brief.cover)|\(model?.online ?? false)") {
                guard brief.cover, let account = account else { return }
                if let c = CoverLoader.shared.cached(brief.id) {
                    image = c
                    return
                }
                if let found = await CoverLoader.shared.image(id: brief.id, path: brief.coverPath, account: account) {
                    image = found
                }
            }
    }
}
