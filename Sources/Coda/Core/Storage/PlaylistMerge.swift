import Foundation

/// What to keep when merging several playlists.
struct PlaylistMergeOptions: Equatable {
    /// The same recording on different platforms counts as one song.
    var crossPlatform = true
    /// Among duplicates, keep the version whose platform offers the higher tier.
    var preferHigherQuality = true
}

/// One song that appeared more than once after a merge.
struct PlaylistMergeDuplicateGroup: Identifiable {
    let id: Int
    let kept: Track
    let removed: [Track]
}

struct PlaylistMergeResult {
    let tracks: [Track]
    let duplicateGroups: [PlaylistMergeDuplicateGroup]
    let inputCount: Int

    var removedCount: Int { duplicateGroups.reduce(0) { $0 + $1.removed.count } }
}

/// A playlist the merge sheet offers: a local cross-platform playlist or one
/// platform's playlist.
struct MergePlaylistCandidate: Identifiable, Hashable {
    enum Kind: Hashable {
        case local
        case platform(MusicProvider)
    }

    let playlistID: Int
    let name: String
    let kind: Kind
    let trackCount: Int
    let coverURL: String?

    var id: String {
        switch kind {
        case .local: return "local:\(playlistID)"
        case .platform(let provider): return "platform:\(provider.rawValue):\(playlistID)"
        }
    }

    var isLocal: Bool { kind == .local }

    var provider: MusicProvider? {
        if case .platform(let provider) = kind { return provider }
        return nil
    }

    init(playlistID: Int, name: String, kind: Kind, trackCount: Int, coverURL: String? = nil) {
        self.playlistID = playlistID
        self.name = name
        self.kind = kind
        self.trackCount = trackCount
        self.coverURL = coverURL
    }

    init(local playlist: LocalPlaylist) {
        self.init(playlistID: playlist.id, name: playlist.name, kind: .local, trackCount: playlist.tracks.count)
    }
}

/// Folds playlists' songs into one deduplicated list.
///
/// Song identity follows `SongSourceKey` (normalized title + sorted artists +
/// rounded duration, ±2 s), so the same recording arriving from different
/// platforms groups together. The kept song takes the group's first slot;
/// when scores tie the earlier song stays.
@MainActor
enum PlaylistMergeEngine {
    /// Comparable preference for one copy of a song. Higher wins:
    /// a song whose source is pinned by `SongSourceLockStore`, then the
    /// platform's tier ceiling as ranked in the quality slider.
    private struct Score: Comparable {
        let pinned: Int
        let tier: Int

        static func < (lhs: Score, rhs: Score) -> Bool {
            if lhs.pinned != rhs.pinned { return lhs.pinned < rhs.pinned }
            return lhs.tier < rhs.tier
        }
    }

    private struct Member {
        let index: Int
        let score: Score
    }

    private struct Group {
        let duration: Int
        var members: [Member]
    }

    private struct BucketKey: Hashable {
        let title: String
        let artist: String
        /// Empty when the same recording on any platform is a duplicate;
        /// the platform otherwise.
        let scope: String
    }

    static func merge(_ tracks: [Track], options: PlaylistMergeOptions) -> PlaylistMergeResult {
        guard !tracks.isEmpty else {
            return PlaylistMergeResult(tracks: [], duplicateGroups: [], inputCount: 0)
        }
        var groups: [Group] = []
        var buckets: [BucketKey: [Int]] = [:]
        for (offset, track) in tracks.enumerated() {
            let key = SongSourceKey(track: track)
            let bucket = BucketKey(title: key.title, artist: key.artist,
                                   scope: options.crossPlatform ? "" : track.provider.rawValue)
            var matched: Int?
            for index in buckets[bucket] ?? [] where abs(groups[index].duration - key.duration) <= 2 {
                matched = index
                break
            }
            let member = Member(index: offset, score: score(for: track))
            if let matched {
                groups[matched].members.append(member)
            } else {
                let newIndex = groups.count
                groups.append(Group(duration: key.duration, members: [member]))
                buckets[bucket, default: []].append(newIndex)
            }
        }
        var keptTracks: [Track] = []
        var duplicateGroups: [PlaylistMergeDuplicateGroup] = []
        for group in groups {
            var kept = group.members[0]
            if options.preferHigherQuality {
                // Strict improvement only: an equal score keeps the earlier song.
                for member in group.members.dropFirst() where kept.score < member.score {
                    kept = member
                }
            }
            keptTracks.append(tracks[kept.index])
            if group.members.count > 1 {
                let removed = group.members.map(\.index).filter { $0 != kept.index }.map { tracks[$0] }
                duplicateGroups.append(PlaylistMergeDuplicateGroup(id: duplicateGroups.count,
                                                                  kept: tracks[kept.index],
                                                                  removed: removed))
            }
        }
        return PlaylistMergeResult(tracks: keptTracks, duplicateGroups: duplicateGroups, inputCount: tracks.count)
    }

    /// Highest tier a platform is known to deliver through its own interface,
    /// regardless of account entitlement or the song's own availability.
    static func tierCapacity(for provider: MusicProvider) -> AudioQuality {
        switch provider {
        case .netease, .qq, .kugou: return .jymaster
        case .qishui: return .hires
        default:
            // Plugins without a documented ceiling (Apple Music, 波点, 酷我,
            // 咪咕…) sit at lossless: below the master-capable platforms.
            return .lossless
        }
    }

    /// The platform a lock pins its song to, when it names one.
    static func lockedProvider(of entry: SongSourceLockEntry) -> MusicProvider? {
        switch entry.source {
        case .platform(let raw, _):
            return AudioSourceID(rawValue: raw).platform ?? MusicProvider(rawValue: raw)
        case .custom(let pin):
            switch pin.platform {
            case "wy": return .netease
            case "tx": return .qq
            case "kg": return .kugou
            case "qs": return .qishui
            case "kw": return MusicProvider(rawValue: "kuwo")
            case "mg": return MusicProvider(rawValue: "migu")
            default: return nil
            }
        case .official:
            // `.official` means "the song's own platform"; the label captured
            // at lock time ("网易云音乐 · 母带") names that platform.
            let name = entry.sourceLabel.components(separatedBy: " · ").first ?? ""
            return MusicProvider.allCases.first { $0.name == name }
        }
    }

    /// Whether `track` is the copy on the platform its song is pinned to.
    static func isLockedPreferred(_ track: Track, entry: SongSourceLockEntry?) -> Bool {
        guard let entry, let provider = lockedProvider(of: entry) else { return false }
        return track.provider == provider
    }

    /// "网易云音乐 · 母带" or "QQ音乐 · 母带（已固定）" for preview rows.
    static func sourceLabel(for track: Track) -> String {
        let entry = SongSourceLockStore.shared.entry(for: track)
        let pinned = isLockedPreferred(track, entry: entry)
        let base = "\(track.provider.name) · \(tierCapacity(for: track.provider).displayName)"
        return pinned ? base + String(localized: "（已固定）") : base
    }

    private static func score(for track: Track) -> Score {
        let entry = SongSourceLockStore.shared.entry(for: track)
        let pinned = isLockedPreferred(track, entry: entry) ? 1 : 0
        let tier = DownloadSourceSearch.rank(tierCapacity(for: track.provider))
        return Score(pinned: pinned, tier: tier)
    }
}

/// Reads every song of a platform playlist in membership order: the detail
/// response inlines the first page, the remaining songs are fetched by ID.
@MainActor
enum PlaylistMergeLoader {
    static let chunkSize = 500

    static func allTracks(playlistID: Int) async throws -> [Track] {
        let page = try await MusicLibrary.playlistDetail(id: playlistID)
        let detail = page.playlist
        var byID = Dictionary(detail.tracks.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let order: [Int] = detail.trackIds.isEmpty
            ? detail.tracks.map(\.id)
            : detail.trackIds.map(\.id)
        let missing = order.filter { byID[$0] == nil }
        var start = 0
        while start < missing.count {
            if Task.isCancelled { throw CancellationError() }
            let end = min(start + chunkSize, missing.count)
            let response = try await MusicLibrary.songDetails(ids: Array(missing[start..<end]))
            for track in response.songs { byID[track.id] = track }
            start = end
        }
        return order.compactMap { byID[$0] }
    }
}
