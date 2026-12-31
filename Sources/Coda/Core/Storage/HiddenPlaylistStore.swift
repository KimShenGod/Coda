import Combine
import Foundation

/// Platform playlists the listener chose not to see in Coda, kept on this device.
///
/// Three ways to hide, all applied by `AggregateMode.playlists(of:)`:
/// - one list at a time (`hide(id:…)`), used when removing a playlist and by
///   the per-list switches in Settings;
/// - a whole platform (`setProvider(_:hidden:)`);
/// - every platform playlist at once (`setHidesAllPlatformPlaylists(_:)`).
///
/// Some lists belong to the platform itself — Kugou's 「默认收藏」 (handle `1`)
/// for one. The platform refuses to delete them yet reports its delete call as
/// successful, so the list returns on every library refresh. Coda remembers the
/// removal here and leaves those lists out of the library, sidebar and pickers
/// until the listener restores them in Settings.
@MainActor
final class HiddenPlaylistStore: ObservableObject {
    static let shared = HiddenPlaylistStore()

    struct Entry: Codable, Identifiable, Equatable {
        let id: Int
        var name: String
        let provider: MusicProvider
        let hiddenAt: Date
    }

    @Published private(set) var entries: [Entry] = []
    /// Hides every signed-in platform's playlists (local playlists stay).
    @Published private(set) var hidesAllPlatformPlaylists: Bool
    /// Platforms whose playlists are all hidden.
    @Published private(set) var hiddenProviders: Set<MusicProvider>
    private var hiddenIDs: Set<Int> = []
    private let fileURL: URL
    private let defaults: UserDefaults
    private static let hideAllKey = "hiddenPlaylists.hideAllPlatforms"
    private static let providersKey = "hiddenPlaylists.providers"

    init(fileURL: URL = CodaPaths.applicationSupport.appendingPathComponent("hiddenPlaylists.json", isDirectory: false),
         defaults: UserDefaults = .standard) {
        self.fileURL = fileURL
        self.defaults = defaults
        hidesAllPlatformPlaylists = defaults.bool(forKey: Self.hideAllKey)
        hiddenProviders = Set((defaults.stringArray(forKey: Self.providersKey) ?? []).compactMap(MusicProvider.init(rawValue:)))
        load()
    }

    func isHidden(_ id: Int) -> Bool { hiddenIDs.contains(id) }

    func isProviderHidden(_ provider: MusicProvider) -> Bool { hiddenProviders.contains(provider) }

    /// Whether a platform's playlists are hidden by the global or its own switch.
    func hidesPlaylists(of provider: MusicProvider) -> Bool {
        hidesAllPlatformPlaylists || hiddenProviders.contains(provider)
    }

    func hide(id: Int, name: String, provider: MusicProvider) {
        guard hiddenIDs.insert(id).inserted else { return }
        entries.append(Entry(id: id, name: name, provider: provider, hiddenAt: .now))
        persist()
        RunLog.info(.library, "隐藏平台歌单 \(id)（\(provider.name) · \(name)）")
        notifyChange()
    }

    func restore(id: Int) {
        guard hiddenIDs.remove(id) != nil else { return }
        entries.removeAll { $0.id == id }
        persist()
        RunLog.info(.library, "恢复显示平台歌单 \(id)")
        notifyChange()
    }

    func restoreAll() {
        guard !entries.isEmpty else { return }
        entries.removeAll()
        hiddenIDs.removeAll()
        persist()
        RunLog.info(.library, "恢复全部隐藏的平台歌单")
        notifyChange()
    }

    func setHidesAllPlatformPlaylists(_ hidden: Bool) {
        guard hidden != hidesAllPlatformPlaylists else { return }
        hidesAllPlatformPlaylists = hidden
        defaults.set(hidden, forKey: Self.hideAllKey)
        RunLog.info(.library, hidden ? "隐藏全部平台歌单" : "恢复显示全部平台歌单")
        notifyChange()
    }

    func setProvider(_ provider: MusicProvider, hidden: Bool) {
        guard hidden != hiddenProviders.contains(provider) else { return }
        if hidden { hiddenProviders.insert(provider) } else { hiddenProviders.remove(provider) }
        defaults.set(hiddenProviders.map(\.rawValue).sorted(), forKey: Self.providersKey)
        RunLog.info(.library, "\(hidden ? "隐藏" : "恢复显示")\(provider.name)歌单")
        notifyChange()
    }

    private func notifyChange() {
        AccountStore.shared.objectWillChange.send()
        SidebarResources.libraryChanged()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = saved
        hiddenIDs = Set(saved.map(\.id))
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            RunLog.warning(.library, "保存隐藏歌单失败：\(error.localizedDescription)")
        }
    }
}
