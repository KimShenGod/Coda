import Foundation

/// One song's identity across platforms. Platform song IDs differ (and the
/// same title can refer to different recordings), so a lock is keyed by the
/// normalized title, artists and rounded duration instead of `track.id`.
/// Album is deliberately left out: platforms often disagree on album suffixes.
struct SongSourceKey: Codable, Hashable, Sendable {
    let title: String
    let artist: String
    let duration: Int

    init(track: Track) {
        title = Self.normalize(track.name)
        artist = track.artists.map { Self.normalize($0.name) }
            .filter { !$0.isEmpty }.sorted().joined(separator: "|")
        duration = Int((Double(track.durationMS) / 1000.0).rounded())
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// The exact source a single song is pinned to. Only stream sources can be
/// locked; downloaded and cached copies are local files, not sources.
enum LockedSongSource: Codable, Equatable, Sendable {
    /// The song's own platform, at a chosen tier.
    case official(AudioQuality)
    /// Another platform (or source-only plugin), by `AudioSourceID.rawValue`.
    case platform(String, AudioQuality)
    /// One imported script on one platform at one tier.
    case custom(CustomSourcePin)

    init?(choice: PlaybackSourceChoice) {
        switch choice {
        case .official(let quality): self = .official(quality)
        case .platform(let id, let quality): self = .platform(id.rawValue, quality)
        case .custom(let pin): self = .custom(pin)
        case .downloaded, .cached: return nil
        }
    }

    var choice: PlaybackSourceChoice {
        switch self {
        case .official(let quality): return .official(quality)
        case .platform(let raw, let quality): return .platform(AudioSourceID(rawValue: raw), quality)
        case .custom(let pin): return .custom(pin)
        }
    }

    func sourceID(for track: Track) -> AudioSourceID {
        switch self {
        case .official: return AudioSourceID(platform: track.provider) ?? .netease
        case .platform(let raw, _): return AudioSourceID(rawValue: raw)
        case .custom: return .custom
        }
    }

    func displayName(for track: Track) -> String {
        switch self {
        case .official(let quality):
            return "\(track.provider.name) · \(AudioQualityOption.unifiedTitle(quality: quality))"
        case .platform(let raw, let quality):
            return "\(AudioSourceID(rawValue: raw).displayName) · \(AudioQualityOption.unifiedTitle(quality: quality))"
        case .custom(let pin):
            return "\(pin.sourceName) · \(CustomSourcePin.platformName(pin.platform)) · \(CustomSourcePin.tokenTitle(pin.token))"
        }
    }
}

struct SongSourceLockEntry: Codable, Identifiable, Equatable, Sendable {
    var id: String { "\(key.title)|\(key.artist)|\(key.duration)" }
    let key: SongSourceKey
    let title: String
    let artist: String
    let source: LockedSongSource
    /// Human-readable label captured when locked, for the management list.
    let sourceLabel: String
    let createdAt: Date
}

/// Persists per-song source locks so a song always plays from the same
/// source instead of racing other platforms or custom scripts again and
/// landing on a different recording or version.
@MainActor
final class SongSourceLockStore: ObservableObject {
    static let shared = SongSourceLockStore()

    @Published private(set) var entries: [SongSourceLockEntry] = []
    private let fileURL: URL

    init(fileURL: URL = CodaPaths.applicationSupport.appendingPathComponent("songSourceLocks.json", isDirectory: false)) {
        self.fileURL = fileURL
        load()
    }

    /// The stored lock for `track` (allowing a 2-second duration difference
    /// between platforms' metadata for the same recording), with the label
    /// captured when it was locked.
    func entry(for track: Track) -> SongSourceLockEntry? {
        let key = SongSourceKey(track: track)
        if let exact = entries.first(where: { $0.key == key }) { return exact }
        return entries.first {
            $0.key.title == key.title && $0.key.artist == key.artist
                && abs($0.key.duration - key.duration) <= 2
        }
    }

    /// The lock for `track`, allowing a 2-second duration difference between
    /// platforms' metadata for the same recording.
    func locked(for track: Track) -> LockedSongSource? {
        entry(for: track)?.source
    }

    func isLocked(_ track: Track) -> Bool { locked(for: track) != nil }

    @discardableResult
    func lock(_ track: Track, to source: LockedSongSource) -> SongSourceLockEntry {
        let entry = makeEntry(track: track, source: source)
        entries.removeAll { $0.key == entry.key }
        entries.insert(entry, at: 0)
        save()
        return entry
    }

    /// Locks a whole batch of songs, writing the file once at the end.
    @discardableResult
    func lockAll(_ items: [(Track, LockedSongSource)]) -> [SongSourceLockEntry] {
        guard !items.isEmpty else { return [] }
        var created: [SongSourceLockEntry] = []
        for (track, source) in items {
            let entry = makeEntry(track: track, source: source)
            entries.removeAll { $0.key == entry.key }
            entries.insert(entry, at: 0)
            created.append(entry)
        }
        save()
        return created
    }

    private func makeEntry(track: Track, source: LockedSongSource) -> SongSourceLockEntry {
        SongSourceLockEntry(
            key: SongSourceKey(track: track),
            title: track.name,
            artist: track.artists.map(\.name).filter { !$0.isEmpty }.joined(separator: "、"),
            source: source,
            sourceLabel: source.displayName(for: track),
            createdAt: Date()
        )
    }

    func unlock(_ track: Track) {
        let key = SongSourceKey(track: track)
        let before = entries.count
        entries.removeAll {
            $0.key == key || ($0.key.title == key.title && $0.key.artist == key.artist
                && abs($0.key.duration - key.duration) <= 2)
        }
        if entries.count != before { save() }
    }

    func unlock(id: String) {
        let before = entries.count
        entries.removeAll { $0.id == id }
        if entries.count != before { save() }
    }

    func unlockAll() {
        guard !entries.isEmpty else { return }
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SongSourceLockEntry].self, from: data) else { return }
        entries = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
