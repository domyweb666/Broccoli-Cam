import AVFoundation
import SwiftUI
import UIKit

/// 一支影片讀出來的規格和長度。
struct MaterialsMeta: Equatable {
    /// 「1080p 30P · 9:16」
    var spec: String?
    var duration: Double?
}

/// 素材頁背後的資料：字幕專案＋另存的成品、收藏、縮圖快取。只在主執行緒用。
@MainActor
final class MaterialsLibrary: ObservableObject {
    /// nil 是還在讀。
    @Published private(set) var tiles: [MaterialsTile]?
    @Published private(set) var place: MaterialsFolder.Place?
    @Published private(set) var files: [MaterialsFolder.Item] = []
    @Published private(set) var meta: [String: MaterialsMeta] = [:]
    @Published private(set) var favorites: Set<String> = MaterialsFavorites.load()
    /// 手機可用空間；讀不到是 nil。
    @Published private(set) var available: Int64?
    @Published var problem: String?

    private(set) var entries: [UUID: CaptionEntry] = [:]
    private var projectTiles: [MaterialsTile] = []
    private let thumbs = NSCache<NSString, UIImage>()
    private var probed: Set<String> = []

    /// 全部重讀：字幕專案、成品、可用空間。
    func reload() async {
        var found: [CaptionEntry] = []
        do {
            found = try await CaptionStore.shared.list()
        } catch {
            found = Array(entries.values)
            problem = error.localizedDescription
        }
        var byID: [UUID: CaptionEntry] = [:]
        var made: [MaterialsTile] = []
        for entry in found {
            byID[entry.id] = entry
            let date: Date = entry.project?.createdAt ?? Self.folderDate(entry.id)
            let length: Double? = entry.project.flatMap { $0.duration > 0 ? $0.duration : nil }
            made.append(MaterialsTile(kind: .project(entry.id), date: date, bytes: entry.bytes, duration: length))
        }
        entries = byID
        projectTiles = made
        await reloadFiles()
    }

    /// 只重讀成品（等上傳時用）。
    func reloadFiles() async {
        let (items, spot): ([MaterialsFolder.Item], MaterialsFolder.Place) = await MaterialsFolder.list()
        files = items
        place = spot
        available = MaterialsFolder.availableSpace()
        let fileTiles: [MaterialsTile] = items.map { item in
            MaterialsTile(kind: .file(item), date: item.date, bytes: item.size, duration: nil)
        }
        tiles = projectTiles + fileTiles
        probeAll()
    }

    /// 長度：專案用存著的，成品用讀出來的。
    func resolved(_ list: [MaterialsTile]) -> [MaterialsTile] {
        list.map { tile in
            var copy = tile
            if copy.duration == nil { copy.duration = meta[tile.id]?.duration }
            return copy
        }
    }

    var totalBytes: Int64 {
        (tiles ?? []).reduce(0) { $0 + $1.bytes }
    }

    // MARK: - 收藏

    func isFavorite(_ tile: MaterialsTile) -> Bool {
        favorites.contains(tile.favoriteKey)
    }

    func toggleFavorite(_ tile: MaterialsTile) {
        if favorites.contains(tile.favoriteKey) {
            favorites.remove(tile.favoriteKey)
        } else {
            favorites.insert(tile.favoriteKey)
        }
        MaterialsFavorites.save(favorites)
    }

    // MARK: - 刪除、分享

    func delete(_ tile: MaterialsTile) async {
        switch tile.kind {
        case .project(let id):
            do {
                try await CaptionStore.shared.delete(id)
            } catch {
                problem = error.localizedDescription
            }
        case .file(let item):
            let removed: Bool = await MaterialsFolder.delete(item)
            if !removed {
                problem = L("這支成品沒有刪掉，等一下再試。")
            }
        }
        if favorites.remove(tile.favoriteKey) != nil {
            MaterialsFavorites.save(favorites)
        }
        thumbs.removeObject(forKey: tile.id as NSString)
        await reload()
    }

    /// 長按選單「分享」要給的檔：成品就是那支；專案給燒好的影片，還沒燒的給原片（original 是 true）。
    /// 另存的成品是匯出成功才有的，額度那時就記過了；專案裡燒好的影片可能還沒帶出去過，分享前要問（burnedProject）。
    func shareTarget(_ tile: MaterialsTile) -> (url: URL, original: Bool)? {
        switch tile.kind {
        case .file(let item):
            return item.isRemote ? nil : (item.url, false)
        case .project(let id):
            guard let project = entries[id]?.project else { return nil }
            if let burned = project.burnedFile {
                let url: URL = CaptionStore.shared.url(burned, in: id)
                if FileManager.default.fileExists(atPath: url.path) { return (url, false) }
            }
            guard let clip = project.clips.first else { return nil }
            return (CaptionStore.shared.url(clip.file, in: id), true)
        }
    }

    /// 分享的會是專案裡燒好的影片時，回那個專案，要問額度。分享原片、另存的成品是 nil。
    func burnedProject(_ tile: MaterialsTile) -> CaptionProject? {
        guard case .project(let id) = tile.kind, let target = shareTarget(tile), !target.original else { return nil }
        return entries[id]?.project
    }

    // MARK: - 縮圖、規格

    func thumbnail(for tile: MaterialsTile) async -> UIImage? {
        let key = tile.id as NSString
        if let cached = thumbs.object(forKey: key) { return cached }
        guard let source = videoSource(tile) else { return nil }
        let image: UIImage? = await Self.makeThumbnail(source.url, at: source.time)
        if let image { thumbs.setObject(image, forKey: key) }
        return image
    }

    /// 縮圖從哪支影片、哪一秒取。
    private func videoSource(_ tile: MaterialsTile) -> (url: URL, time: Double)? {
        switch tile.kind {
        case .file(let item):
            return item.isRemote ? nil : (item.url, 0.5)
        case .project(let id):
            guard let clip = entries[id]?.project?.clips.first else { return nil }
            return (CaptionStore.shared.url(clip.file, in: id), (clip.start ?? 0) + 0.5)
        }
    }

    /// 一支一支讀規格和長度（成品要靠這個才排得出時長）。
    private func probeAll() {
        let pending: [(String, URL)] = (tiles ?? []).compactMap { tile in
            guard !probed.contains(tile.id), let source = videoSource(tile) else { return nil }
            return (tile.id, source.url)
        }
        guard !pending.isEmpty else { return }
        for (id, _) in pending { probed.insert(id) }
        Task { @MainActor [weak self] in
            for (id, url) in pending {
                let found: MaterialsMeta = await Self.probe(url)
                self?.meta[id] = found
            }
        }
    }

    nonisolated static func probe(_ url: URL) async -> MaterialsMeta {
        let asset = AVURLAsset(url: url)
        var found = MaterialsMeta()
        if let length = try? await asset.load(.duration), length.seconds.isFinite, length.seconds > 0 {
            found.duration = length.seconds
        }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let loaded = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate) {
            let shown: CGSize = loaded.0.applying(loaded.1)
            let width = Int(abs(shown.width).rounded())
            let height = Int(abs(shown.height).rounded())
            if width > 0, height > 0 {
                let fps: Double? = loaded.2 > 0 ? Double(loaded.2) : nil
                found.spec = MaterialsShelf.specText(width: width, height: height, fps: fps)
            }
        }
        return found
    }

    nonisolated static func makeThumbnail(_ url: URL, at seconds: Double) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 360)
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let result = try? await generator.image(at: time) else { return nil }
        return UIImage(cgImage: result.image)
    }

    /// 讀不到 project.json 的專案，用資料夾的修改時間排。
    private static func folderDate(_ id: UUID) -> Date {
        let path: String = CaptionStore.shared.folder(id).path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return (attributes?[.modificationDate] as? Date) ?? .distantPast
    }
}
