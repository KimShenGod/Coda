import Foundation

/// The shared tier preference for "best source" decisions. The 音源优选 page
/// and the batch lock service must agree on what the highest tier is, so the
/// source a batch pins is the same one the picker would mark as best.
enum SongSourceQualityRanking {
    /// Orders the tiers for "best". Master, effect and surround share the top
    /// rank; among them the master stereo file wins, or the spatial mix when
    /// spatial audio is preferred. Ranked by the tier each file holds, never
    /// by the name a source gives it.
    static func preference(_ quality: AudioQuality, preferSpatialAudio: Bool) -> Int {
        let top: Int
        switch quality {
        case .sky: top = preferSpatialAudio ? 3 : 0
        case .jymaster: top = 2
        case .jyeffect: top = 1
        default: top = 0
        }
        return DownloadSourceSearch.rank(quality) * 10 + top
    }
}
