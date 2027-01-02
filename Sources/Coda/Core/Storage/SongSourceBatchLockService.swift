import Foundation

/// Pins the best available source for every song in the library's playlists in
/// one pass, so the listener does not have to open 音源优选 and pin each song
/// by hand. The decision reuses the same tier preference as the source picker
/// and the same multi-script race as playback: a custom source is a
/// (script, platform, tier) pin, never a blind preference for one script.
@MainActor
final class SongSourceBatchLockService: ObservableObject {
    static let shared = SongSourceBatchLockService()

    /// Which playlists contribute songs.
    enum Scope: String, CaseIterable, Identifiable {
        case all, localPlaylists, platformPlaylists
        var id: String { rawValue }
    }

    /// How much weight stability gets against a higher tier.
    enum Strategy: String, CaseIterable, Identifiable {
        /// Prefer the official / song's own platform unless a custom source
        /// clearly beats it on actual tier.
        case stabilityFirst
        /// Pick the highest measured tier regardless of script or platform.
        case qualityFirst
        var id: String { rawValue }
    }

    enum Overwrite: String, CaseIterable, Identifiable {
        case unlockedOnly, all
        var id: String { rawValue }
    }

    struct Options: Sendable {
        var scope: Scope = .all
        var strategy: Strategy = .stabilityFirst
        var overwrite: Overwrite = .unlockedOnly
        var includeOtherPlatforms: Bool = true
        var includeCustomSources: Bool = true
    }

    struct BatchProgress: Equatable {
        var completed = 0
        var total = 0
        var currentTitle = ""
        var locked = 0
        var alreadyLocked = 0
        var noSource = 0
    }

    @Published private(set) var isRunning = false
    @Published private(set) var progress = BatchProgress()
    @Published private(set) var lastResult: BatchProgress?

    private var task: Task<Void, Never>?

    func start(options: Options) {
        guard !isRunning else { return }
        lastResult = nil
        progress = BatchProgress()
        task = Task { [weak self] in
            guard let self else { return }
            await self.run(options: options)
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// A network source that passed the playability check, ranked by the tier
    /// its file actually holds. Local downloads and cached files are not
    /// candidates here: `LockedSongSource` only holds stream sources.
    private struct Candidate {
        let lock: LockedSongSource
        let quality: AudioQuality
        let label: String
        let rank: Int
        let stability: Int
        let immediate: Bool
        let successRate: Double
        let isOwnPlatform: Bool
    }

    private func run(options: Options) async {
        isRunning = true
        var pending: [(Track, LockedSongSource)] = []
        // Flush in chunks so stopping midway keeps everything already resolved.
        defer {
            if !pending.isEmpty { SongSourceLockStore.shared.lockAll(pending) }
            isRunning = false
            task = nil
        }
        let tracks = await Self.collectTracks(scope: options.scope)
        progress.total = tracks.count
        RunLog.info(.source, "开始批量固定：\(tracks.count) 首，策略 \(options.strategy.rawValue)，范围 \(options.scope.rawValue)")
        for track in tracks {
            guard !Task.isCancelled else { break }
            progress.currentTitle = track.name
            if options.overwrite == .unlockedOnly && SongSourceLockStore.shared.isLocked(track) {
                progress.alreadyLocked += 1
            } else if let best = await bestSource(for: track, options: options) {
                pending.append((track, best.lock))
                RunLog.info(.source, "批量固定「\(track.name)」→ \(best.label)")
                progress.locked += 1
            } else {
                progress.noSource += 1
            }
            progress.completed += 1
            if pending.count >= 20 {
                SongSourceLockStore.shared.lockAll(pending)
                pending.removeAll()
            }
            // Scripts rate-limit bursts (Xinglan 3 req/s); songs are processed
            // one by one, with a short pause between their multi-platform races.
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        if !Task.isCancelled {
            lastResult = progress
            RunLog.info(.source, "批量固定完成：已固定 \(progress.locked) 首，跳过 \(progress.alreadyLocked) 首，无可用音源 \(progress.noSource) 首")
        } else {
            RunLog.info(.source, "批量固定已停止：已处理 \(progress.completed) / \(progress.total) 首")
        }
        progress.currentTitle = ""
    }

    /// Every unique song in the chosen playlists, in playlist order.
    private static func collectTracks(scope: Scope) async -> [Track] {
        var result: [Track] = []
        var seen = Set<SongSourceKey>()
        func add(_ tracks: [Track]) {
            for track in tracks where seen.insert(SongSourceKey(track: track)).inserted {
                result.append(track)
            }
        }
        if scope == .all || scope == .localPlaylists {
            for playlist in LocalPlaylistStore.shared.playlists { add(playlist.tracks) }
        }
        if scope == .all || scope == .platformPlaylists {
            for provider in MusicProvider.allCases {
                for playlist in AggregateMode.shared.playlists(of: provider) {
                    guard !Task.isCancelled else { return result }
                    if let tracks = try? await PlaylistMergeLoader.allTracks(playlistID: playlist.id) {
                        add(tracks)
                    }
                }
            }
        }
        return result
    }

    private func bestSource(for track: Track, options: Options) async -> Candidate? {
        let settings = SettingsManager.shared
        let preferSpatial = settings.preferSpatialAudio
        var candidates: [Candidate] = []

        func add(_ quality: AudioQuality, lock: LockedSongSource, label: String,
                 stability: Int, immediate: Bool = true,
                 successRate: Double = 1, isOwnPlatform: Bool = false) {
            let rank = SongSourceQualityRanking.preference(quality, preferSpatialAudio: preferSpatial)
            candidates.append(Candidate(lock: lock, quality: quality, label: label,
                                        rank: rank, stability: stability, immediate: immediate,
                                        successRate: successRate, isOwnPlatform: isOwnPlatform))
        }

        // The song's own platform, at the tier its file actually holds.
        if let official = try? await MusicLibrary.songAudioQualityOptions(id: track.id) {
            for option in official where option.isPlayable {
                let tier = option.effectiveQuality
                add(tier, lock: .official(tier),
                    label: "\(track.provider.name) · \(AudioQualityOption.unifiedTitle(quality: tier))",
                    stability: 6, isOwnPlatform: true)
            }
        }

        // Other enabled platforms: no custom-script quota, asked for tiers only.
        if options.includeOtherPlatforms {
            let ids = AggregateMode.shared.browsingProviders
                .filter { $0 != track.provider }
                .compactMap(AudioSourceID.init(platform:))
            for id in ids {
                guard let list = try? await AudioSourceResolver.qualityOptions(for: track, source: id) else { continue }
                for option in list where option.isPlayable {
                    let tier = option.effectiveQuality
                    add(tier, lock: .platform(id.rawValue, tier),
                        label: "\(id.displayName) · \(AudioQualityOption.unifiedTitle(quality: tier))",
                        stability: 3, isOwnPlatform: false)
                }
            }
        }

        // Every enabled custom script × every platform in one race. The winner
        // already carries the exact pin (script, platform, token) and the
        // measured tier of the file it found.
        if options.includeCustomSources && CustomSourceStore.shared.hasEnabledSources {
            let goal = QualityRace.Goal(wanted: .jymaster, strict: false, spatial: preferSpatial)
            let query = AudioSourceQuery(track: track)
            if let stream = try? await CustomAudioSource().resolve(
                query, goal: goal, store: .shared, window: 2.5),
               let pin = stream.pin, let tier = stream.quality {
                let rate = CustomSourceStats.shared.successRate(pin.sourceID, platform: pin.platform)
                let slow = ContentDecryption.requiresWholeFileDecryption(stream.url)
                add(tier, lock: .custom(pin),
                    label: "\(pin.sourceName) · \(CustomSourcePin.platformName(pin.platform)) · \(CustomSourcePin.tokenTitle(pin.token))",
                    stability: Int((rate * 5).rounded()),
                    immediate: !slow, successRate: rate,
                    isOwnPlatform: CustomSourcePin.platformName(pin.platform) == track.provider.name)
            }
        }

        return candidates.max { lhs, rhs in
            let ls = score(lhs, strategy: options.strategy)
            let rs = score(rhs, strategy: options.strategy)
            if ls != rs { return ls < rs }
            if lhs.isOwnPlatform != rhs.isOwnPlatform { return !lhs.isOwnPlatform }
            if lhs.immediate != rhs.immediate { return !lhs.immediate }
            if lhs.successRate != rhs.successRate { return lhs.successRate < rhs.successRate }
            return lhs.rank < rhs.rank
        }
    }

    /// A rank step is 10 points. Under qualityFirst, stability only breaks ties
    /// within one tier; under stabilityFirst, it can outweigh a single step so
    /// the song's own platform wins unless a custom source is clearly better.
    private func score(_ candidate: Candidate, strategy: Strategy) -> Int {
        let base = candidate.rank * 10
        let tieBreak = (candidate.immediate ? 2 : 0)
            + Int((candidate.successRate * (strategy == .stabilityFirst ? 4 : 2)).rounded())
        return strategy == .stabilityFirst
            ? base + candidate.stability + tieBreak
            : base + tieBreak + (candidate.isOwnPlatform ? 1 : 0)
    }
}
