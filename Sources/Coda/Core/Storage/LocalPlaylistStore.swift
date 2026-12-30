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

    func remove(_ track: Track, from playlistID: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let key = LocalTrackKey(track)
        playlists[index].tracks.removeAll { LocalTrackKey($0) == key }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([LocalPlaylist].self, from: data) else { return }
        // Move 0.1.8's -1/-2 IDs into the reserved range on first launch so
        // they cannot collide with plugin playlists that also use negative IDs.
        var nextID = min(Self.reservedIDFloor,
                         (decoded.filter { Self.isLocalID($0.id) }.map(\.id).min() ?? Self.reservedIDFloor + 1) - 1)
        var migrated = false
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
        guard let data = try? JSONEncoder().encode(playlists) else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Local playlists are best-effort; keep the in-memory state usable.
        }
    }
}

/// Distinct artwork for cross-platform local playlists; avoids any cover lookup
/// against a platform for a negative ID.
struct LocalPlaylistArtwork: View {
    var size: CGFloat? = 48
    var iconSize: CGFloat? = nil
    var cornerRadius: CGFloat = 9

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0.9), Theme.accent.opacity(0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note.list")
                .font(.system(size: iconSize ?? (size ?? 48) * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
        .aspectRatio(1, contentMode: .fit)
        .modifier(LocalArtworkSizing(size: size))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

private struct LocalArtworkSizing: ViewModifier {
    let size: CGFloat?
    @ViewBuilder
    func body(content: Content) -> some View {
        if let size {
            content.frame(width: size, height: size)
        } else {
            content.frame(maxWidth: .infinity)
        }
    }
}
