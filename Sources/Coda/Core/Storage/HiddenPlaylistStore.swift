import Combine
import Foundation

/// Platform playlists the listener removed from Coda, kept on this device.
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
    private var hiddenIDs: Set<Int> = []
    private let fileURL: URL

    init(fileURL: URL = CodaPaths.applicationSupport.appendingPathComponent("hiddenPlaylists.json", isDirectory: false)) {
        self.fileURL = fileURL
        load()
    }

    func isHidden(_ id: Int) -> Bool { hiddenIDs.contains(id) }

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
