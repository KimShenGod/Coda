import Foundation
import Testing
@testable import CodaCore

@Suite("Batch source locking", .timeLimit(.minutes(1)))
@MainActor
struct SongSourceBatchLockTests {
    private func track(_ id: Int, name: String, artist: String = "人", durationMS: Int = 200_000) throws -> Track {
        let json = #"{"id":\#(id),"name":"\#(name)","dt":\#(durationMS),"ar":[{"id":1,"name":"\#(artist)"}]}"#
        return try JSONDecoder().decode(Track.self, from: Data(json.utf8))
    }

    @Test func ranksByActualTierAndSpatialPreference() {
        let master = SongSourceQualityRanking.preference(.jymaster, preferSpatialAudio: false)
        #expect(master > SongSourceQualityRanking.preference(.hires, preferSpatialAudio: false))
        #expect(SongSourceQualityRanking.preference(.hires, preferSpatialAudio: false)
                > SongSourceQualityRanking.preference(.lossless, preferSpatialAudio: false))
        #expect(SongSourceQualityRanking.preference(.sky, preferSpatialAudio: true) > master)
        #expect(SongSourceQualityRanking.preference(.sky, preferSpatialAudio: false) < master)
    }

    @Test func lockAllDeduplicatesBySongKeyAndPersistsOnce() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch-locks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = SongSourceLockStore(fileURL: file)
        let a = try track(1, name: "甲")
        let b = try track(2, name: "乙")
        let aDuplicate = try track(3, name: "甲")
        let pin = CustomSourcePin(sourceID: "xinglan", sourceName: "星澜", platform: "tx", token: "master")

        store.lockAll([
            (a, .official(.lossless)),
            (b, .custom(pin)),
            (aDuplicate, .official(.hires)),
        ])

        #expect(store.entries.count == 2)
        #expect(store.locked(for: a) == .official(.hires))
        #expect(store.locked(for: b) == .custom(pin))
        let reloaded = SongSourceLockStore(fileURL: file)
        #expect(reloaded.entries.count == 2)
        #expect(reloaded.locked(for: a) == .official(.hires))
        #expect(reloaded.locked(for: b) == .custom(pin))
    }
}
