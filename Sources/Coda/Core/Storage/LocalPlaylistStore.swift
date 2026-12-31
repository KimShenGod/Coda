import Foundation
import SwiftUI

/// A user-created playlist that mixes songs from any enabled platform.
/// IDs live in a reserved negative range far below the platform catalog's
/// SHA256-derived IDs, so they can reuse the existing
/// `SidebarItem.playlist(Int)` / `PlaySource.playlist(Int)` routes safely.
struct LocalPlaylist: Codable, Identifiable, Hashable {
    var id: Int
    var name: String
    var tracks: [Track]

    var summary: PlaylistSummary {
        PlaylistSummary(id: id, name: name, coverURL: nil, trackCount: tracks.count)
    }
}

/// Song IDs are unique per platform, not globally, so identity includes the provider.
private struct LocalTrackKey: Hashable {
    let provider: String
    let id: Int
    let name: String

    init(_ track: Track) {
        provider = track.provider.rawValue
        id = track.id
        name = track.name
    }
}

@MainActor
final class LocalPlaylistStore: ObservableObject {
    static let shared = LocalPlaylistStore()

    /// Platform catalog IDs are 7-byte SHA256 hashes negated (magnitude < 2^56).
    /// Anything at or below this floor is reserved for local playlists and can
    /// never collide with a plugin/platform playlist ID.
    nonisolated static let reservedIDFloor = -9_000_000_000_000_000_000

    nonisolated static func isLocalID(_ id: Int) -> Bool { id <= reservedIDFloor }

    @Published private(set) var playlists: [LocalPlaylist] = []
    private let fileURL: URL
    /// Encoding and writing happen off the main thread. A merged playlist can
    /// hold thousands of songs, and encoding the whole store synchronously on
    /// the main actor froze the app when the playlist was created.
    private let writeQueue = DispatchQueue(label: "wow.caicai.coda.local-playlists.write", qos: .utility)

    init(fileURL: URL = CodaPaths.applicationSupport.appendingPathComponent("localPlaylists.json", isDirectory: false)) {
        self.fileURL = fileURL
        load()
    }

    func playlist(id: Int) -> LocalPlaylist? {
        guard Self.isLocalID(id) else { return nil }
        return playlists.first { $0.id == id }
    }

    func tracks(in playlistID: Int) -> [Track] {
        playlist(id: playlistID)?.tracks ?? []
    }

    @discardableResult
    func create(name: String, tracks: [Track] = []) -> LocalPlaylist {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextID = min(Self.reservedIDFloor, (playlists.map(\.id).min() ?? Self.reservedIDFloor + 1) - 1)
        let item = LocalPlaylist(id: nextID,
                                 name: clean.isEmpty ? String(localized: "自建歌单") : clean,
                                 tracks: tracks)
        playlists.insert(item, at: 0)
        save()
        return item
    }

    func rename(id: Int, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = clean
        save()
    }

    /// Applies the drag order from the library's reorder sheet. The array order
    /// is persisted with the playlist file itself; any id omitted from `ids`
    /// keeps its relative order after the named ones.
    func reorder(_ ids: [Int]) {
        guard ids.count > 1 else { return }
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = playlists.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.id] ?? Int.max
            let right = rank[rhs.element.id] ?? Int.max
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
        guard sorted.map(\.id) != playlists.map(\.id) else { return }
        playlists = sorted
        save()
    }

    func delete(id: Int) {
        playlists.removeAll { $0.id == id }
        save()
    }

    func contains(_ track: Track, in playlistID: Int) -> Bool {
        guard let playlist = playlist(id: playlistID) else { return false }
        let key = LocalTrackKey(track)
        return playlist.tracks.contains { LocalTrackKey($0) == key }
    }

    /// Adds or removes a track without touching any platform API.
    /// Returns true when the track was added.
    @discardableResult
    func toggle(_ track: Track, in playlistID: Int) -> Bool {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return false }
        let key = LocalTrackKey(track)
        if let existing = playlists[index].tracks.firstIndex(where: { LocalTrackKey($0) == key }) {
            playlists[index].tracks.remove(at: existing)
            save()
            return false
        }
        playlists[index].tracks.insert(track, at: 0)
        save()
        return true
    }

    /// Adds several tracks in one pass, skipping duplicates already in the playlist.
    /// Returns the number of tracks actually added.
    @discardableResult
    func add(_ tracks: [Track], to playlistID: Int) -> Int {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return 0 }
        var existing = Set(playlists[index].tracks.map { LocalTrackKey($0) })
        var added = 0
        for track in tracks {
            let key = LocalTrackKey(track)
            if existing.insert(key).inserted {
                playlists[index].tracks.insert(track, at: 0)
                added += 1
            }
        }
        if added > 0 { save() }
        return added
    }

    /// Replaces a playlist's songs in place; used when a merge folds into an
    /// existing local playlist. Returns false when the playlist is gone.
    @discardableResult
    func replaceTracks(id: Int, with tracks: [Track]) -> Bool {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return false }
        playlists[index].tracks = tracks
        save()
        return true
    }

    func remove(_ track: Track, from playlistID: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let key = LocalTrackKey(track)
        playlists[index].tracks.removeAll { LocalTrackKey($0) == key }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        if let decoded = try? decoder.decode([LocalPlaylist].self, from: data) {
            adopt(decoded, needsSave: false)
            return
        }
        // One unreadable entry must not hide every playlist: decode one by
        // one, keep what can be read, and archive the original bytes before
        // any later save replaces the file.
        archiveUnreadable(data)
        let salvaged = Self.salvage(data, decoder: decoder)
        guard !salvaged.isEmpty else { return }
        adopt(salvaged, needsSave: true)
    }

    private nonisolated static func salvage(_ data: Data, decoder: JSONDecoder) -> [LocalPlaylist] {
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        return raw.compactMap { element in
            guard let itemData = try? JSONSerialization.data(withJSONObject: element) else { return nil }
            return try? decoder.decode(LocalPlaylist.self, from: itemData)
        }
    }

    private func archiveUnreadable(_ data: Data) {
        let stamp = Int(Date().timeIntervalSince1970)
        let archive = fileURL.deletingLastPathComponent()
            .appendingPathComponent("localPlaylists.unreadable-\(stamp).json")
        try? data.write(to: archive, options: .atomic)
        RunLog.warning(.storage, "自建歌单文件存在无法读取的内容，原文件已另存为 \(archive.lastPathComponent)（\(data.count) 字节）")
    }

    private func adopt(_ decoded: [LocalPlaylist], needsSave: Bool) {
        // Move 0.1.8's -1/-2 IDs into the reserved range on first launch so
        // they cannot collide with plugin playlists that also use negative IDs.
        var nextID = min(Self.reservedIDFloor,
                         (decoded.filter { Self.isLocalID($0.id) }.map(\.id).min() ?? Self.reservedIDFloor + 1) - 1)
        var migrated = needsSave
        var items: [LocalPlaylist] = []
        for item in decoded where item.id < 0 {
            var migratedItem = item
            if !Self.isLocalID(item.id) {
                migratedItem.id = nextID
                nextID -= 1
                migrated = true
            }
            items.append(migratedItem)
        }
        playlists = items
        if migrated { save() }
    }

    private func save() {
        let snapshot = playlists
        let url = fileURL
        let started = Date()
        writeQueue.async {
            let encoded: Data
            do {
                encoded = try JSONEncoder().encode(snapshot)
            } catch {
                RunLog.error(.storage, "自建歌单保存失败：无法编码（\(snapshot.count) 个歌单）：\(error.localizedDescription)")
                return
            }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try encoded.write(to: url, options: .atomic)
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                RunLog.info(.storage, "已保存 \(snapshot.count) 个自建歌单（\(encoded.count / 1024) KB，\(ms) ms）")
            } catch {
                RunLog.error(.storage, "自建歌单保存失败：\(error.localizedDescription)")
            }
        }
    }
}

/// Artwork for cross-platform local playlists: a 2x2 mosaic of up to four
/// distinct song covers, falling back to the accent placeholder when empty.
/// Never looks up a platform playlist cover for a negative local ID.
struct LocalPlaylistArtwork: View {
    var tracks: [Track] = []
    var size: CGFloat? = 48
    var iconSize: CGFloat? = nil
    var cornerRadius: CGFloat = 9

    /// Collects up to four distinct cover URLs with a plain eager loop.
    ///
    /// Do NOT rewrite this as `tracks.lazy.compactMap { … }.filter { … }.prefix(4)`:
    /// the lazy chain closes over `seen` (a side effect in the predicate), and
    /// `prefix(_:)` evaluates `startIndex` twice (once for the offset, once when
    /// forming the resulting slice). The second evaluation re-runs the predicate
    /// against the already-mutated `seen`, so the slice's lower bound lands past
    /// its upper bound and the app traps in `Collection.prefix(_:)` as soon as a
    /// playlist has five or more distinct covers. That crashed the library grid
    /// on launch (crash loop) after 0.1.11 introduced the lazy version.
    private var coverURLs: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for track in tracks {
            if urls.count >= 4 { break }
            let url: URL?
            if let pic = track.album.picUrl, !pic.isEmpty,
               let resized = pic.resizedImageURL(256) {
                url = resized
            } else {
                // Some plugin/platform tracks only carry the cover on ProviderSong.
                url = track.platformSong?.coverURL
            }
            guard let url, seen.insert(url.absoluteString).inserted else { continue }
            urls.append(url)
        }
        return urls
    }

    var body: some View {
        let urls = coverURLs
        Group {
            if urls.isEmpty {
                placeholder
            } else if urls.count == 1 {
                tile(urls[0])
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        tile(urls[0])
                        tile(urls[1])
                    }
                    HStack(spacing: 0) {
                        tile(urls.count > 2 ? urls[2] : urls[0])
                        tile(urls.count > 3 ? urls[3] : urls[1])
                    }
                }
            }
        }
        .modifier(LocalArtworkSizing(size: size))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func tile(_ url: URL?) -> some View {
        CachedAsyncImage(url: url, animated: false) {
            Color.primary.opacity(0.08)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0.9), Theme.accent.opacity(0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note.list")
                .font(.system(size: iconSize ?? (size ?? 48) * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

private struct LocalArtworkSizing: ViewModifier {
    let size: CGFloat?
    @ViewBuilder
    func body(content: Content) -> some View {
        if let size {
            content.frame(width: size, height: size)
        } else {
            // `LocalPlaylistCard` supplies the square `Color.clear.aspectRatio(1)`
            // boundary; fill that overlay completely instead of nesting a second
            // aspect-ratio container (which would size from the mosaic's ideal size).
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
