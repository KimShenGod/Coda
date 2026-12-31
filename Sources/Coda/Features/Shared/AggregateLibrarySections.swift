import SwiftUI

extension AggregateMode {
    /// 「我喜欢」 leads, then the lists the user made, then the saved ones.
    func orderedPlaylists(of provider: MusicProvider, likedID: Int?) -> [PlaylistSummary] {
        let all = playlists(of: provider)
        let isLiked = { (playlist: PlaylistSummary) in playlist.isLikedSongsList || playlist.id == likedID }
        let rest = all.filter { !isLiked($0) }
        return all.filter(isLiked) + rest.filter { isCreated($0, on: provider) } + rest.filter { !isCreated($0, on: provider) }
    }
}

/// The order the user dragged the library's playlists into, kept on this device.
enum LibraryPlaylistOrder {
    static let storageKey = "libraryPlaylistOrder"

    static func decode(_ stored: String) -> [String] {
        stored.split(separator: "\n").map(String.init)
    }

    static func encode(_ ids: [String]) -> String { ids.joined(separator: "\n") }

    /// Lists the user has not placed yet (new ones, or a platform signed in later)
    /// lead in the default order; the rest follow the saved order.
    static func apply(_ stored: [String], to entries: [LibraryPlaylistEntry]) -> [LibraryPlaylistEntry] {
        guard !stored.isEmpty else { return entries }
        let rank = Dictionary(stored.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let unplaced = entries.filter { rank[$0.id] == nil }
        let placed = entries.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return unplaced + placed
    }
}

/// How the library lays out its playlists; the user picks it on the page.
enum LibraryPlaylistLayout: String, CaseIterable, Identifiable {
    /// Every platform's lists in one grid.
    case merged
    /// One horizontally scrolling row per platform.
    case byPlatform

    static let storageKey = "libraryPlaylistLayout"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .merged: "合并显示"
        case .byPlatform: "按平台分组"
        }
    }

    var systemImage: String {
        switch self {
        case .merged: "square.grid.2x2"
        case .byPlatform: "rectangle.grid.1x2"
        }
    }
}

/// How tightly the library packs playlist cards; independent of the grouping above.
enum LibraryPlaylistDensity: String, CaseIterable, Identifiable {
    case regular
    case compact
    case list

    static let storageKey = "libraryPlaylistDensity"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .regular: "大卡片（2 列）"
        case .compact: "小卡片（3 列）"
        case .list: "列表"
        }
    }

    var systemImage: String {
        switch self {
        case .regular: "square.grid.2x2"
        case .compact: "square.grid.3x3"
        case .list: "list.bullet"
        }
    }

    var compactColumns: Int { self == .compact ? 3 : 2 }
    var gridMinWidth: CGFloat { self == .compact ? 112 : Theme.Layout.cardSize }
}

/// Wraps playlist cells in a grid at the chosen density, or a single-column list.
struct LibraryDensityContainer<Content: View>: View {
    let density: LibraryPlaylistDensity
    @ViewBuilder var content: () -> Content

    var body: some View {
        switch density {
        case .list:
            VStack(alignment: .leading, spacing: 1) { content() }
        case .compact, .regular:
            CardGrid(minWidth: density.gridMinWidth,
                     compactColumnCount: density.compactColumns) { content() }
        }
    }
}

/// One dense row used when the library is in list mode.
struct PlaylistListRow: View {
    let playlist: PlaylistSummary
    var provider: MusicProvider? = nil

    var body: some View {
        HStack(spacing: Theme.Spacing.component) {
            PlaylistArtwork(playlist: playlist, pixelSize: 120, animated: false)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.name)
                    .font(Theme.Typography.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let provider { CoverPlatformMarks(providers: [provider]) }
                    Text("\(playlist.trackCount) 首")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.small)
        .contentShape(Rectangle())
    }
}

private struct LocalPlaylistListRow: View {
    let playlist: LocalPlaylist

    var body: some View {
        HStack(spacing: Theme.Spacing.component) {
            LocalPlaylistArtwork(tracks: playlist.tracks, size: 48, iconSize: 20, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.name)
                    .font(Theme.Typography.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("自建歌单 · \(playlist.tracks.count) 首")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.small)
        .contentShape(Rectangle())
    }
}

/// Every playlist of one platform, as a grid.
struct PlatformPlaylistsView: View {
    let provider: MusicProvider
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var mode = AggregateMode.shared
    @AppStorage(LibraryPlaylistOrder.storageKey) private var storedOrder = ""
    @AppStorage(LibraryPlaylistDensity.storageKey) private var density = LibraryPlaylistDensity.regular

    var body: some View {
        let likedID = provider == account.provider ? account.likedSongsPlaylist?.id : nil
        let entries = mode.orderedPlaylists(of: provider, likedID: likedID)
            .map { LibraryPlaylistEntry(playlist: $0, provider: provider) }
        // The order the user set on the library page, within this platform.
        let playlists = LibraryPlaylistOrder.apply(LibraryPlaylistOrder.decode(storedOrder), to: entries).map(\.playlist)
        ScenePreservingScrollView {
            VStack(spacing: Theme.Spacing.section) {
                if playlists.isEmpty && mode.loadingProviders.contains(provider) {
                    MusicLibraryCardLoadingView()
                } else if let error = mode.libraries[provider]?.error, playlists.isEmpty {
                    ErrorStateView(message: error) { Task { await mode.refresh(force: true) } }
                } else if playlists.isEmpty {
                    EmptyStateView(icon: "music.note.list", title: "暂无歌单")
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LibraryDensityContainer(density: density) {
                        ForEach(playlists) { playlist in
                            NavigationLink(value: Destination.playlist(playlist.id)) {
                                if density == .list {
                                    PlaylistListRow(playlist: playlist, provider: provider)
                                } else {
                                    PlaylistCoverCard(playlist: playlist, badge: provider,
                                                      badgeLabel: String(localized: "\(playlist.trackCount) 首"))
                                }
                            }
                            .buttonStyle(.interactiveCard)
                        }
                    }
                    .padding(.horizontal, Theme.Layout.contentInset)
                }
                PlayerClearanceSpacer()
            }
            .padding(.top, Theme.Spacing.component)
        }
        .loadingCrossfade(playlists.isEmpty && mode.loadingProviders.contains(provider))
        .navigationTitle(provider.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// One playlist of the merged library, with the platform it comes from.
struct LibraryPlaylistEntry: Identifiable {
    let playlist: PlaylistSummary
    let provider: MusicProvider
    var id: String { "\(provider.rawValue):\(playlist.id)" }
}

/// Every signed-in platform's playlists, in one grid or one shelf per platform as the
/// user chooses, under a row that reorders them and creates a new one on a chosen platform.
struct AggregateLibrarySections: View {
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var mode = AggregateMode.shared
    @ObservedObject private var collections = AggregateCollections.shared
    @ObservedObject private var localStore = LocalPlaylistStore.shared
    private let player = PlayerService.shared
    @Environment(\.openDestination) private var openDestination
    var sectionSpacing: CGFloat = Theme.Spacing.control
    /// The enclosing List already insets its section contents.
    var insetsHeaders = true
    @AppStorage(LibraryPlaylistOrder.storageKey) private var storedOrder = ""
    @AppStorage(LibraryPlaylistLayout.storageKey) private var layout = LibraryPlaylistLayout.merged
    @AppStorage(LibraryPlaylistDensity.storageKey) private var density = LibraryPlaylistDensity.regular
    @State private var isReordering = false
    @State private var isReorderingLocal = false
    @State private var renaming: LibraryPlaylistEntry?
    @State private var renameText = ""
    @State private var removing: LibraryPlaylistEntry?
    @State private var creatingFor: MusicProvider?
    @State private var newPlaylistName = ""
    @State private var creatingLocal = false
    @State private var localName = ""
    @State private var renamingLocal: LocalPlaylist?
    @State private var renameLocalText = ""
    @State private var showMerge = false

    private var inset: CGFloat { insetsHeaders ? Theme.Layout.contentInset : 0 }

    var body: some View {
        localSection
        playlistSection
        if !collections.albums.isEmpty { albumSection }
    }

    private var localSection: some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            HStack {
                SectionHeader(title: "自建歌单", subtitle: "可混合所有平台的歌曲")
                Spacer(minLength: 4)
                Button {
                    showMerge = true
                } label: {
                    Image(systemName: "arrow.triangle.merge")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("合并歌单")
                .help("合并歌单并去重")
                Button {
                    localName = ""
                    creatingLocal = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("新建自建歌单")
            }
            .padding(.horizontal, inset)
            if localStore.playlists.isEmpty {
                Text("点「+」创建跨平台歌单，再在任意歌曲的「收藏…」中加入")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, inset)
            } else {
                LibraryDensityContainer(density: density) {
                    ForEach(localStore.playlists) { playlist in
                        Button { openDestination(.playlist(playlist.id)) } label: {
                            if density == .list {
                                LocalPlaylistListRow(playlist: playlist)
                            } else {
                                LocalPlaylistCard(playlist: playlist, compact: density == .compact)
                            }
                        }
                        .buttonStyle(.interactiveCard)
                        .contextMenu {
                            Button("播放") {
                                player.play(tracks: playlist.tracks, source: .playlist(playlist.id),
                                            context: .playlist(id: playlist.id, name: playlist.name))
                            }
                            Divider()
                            Button("重命名歌单") {
                                renameLocalText = playlist.name
                                renamingLocal = playlist
                            }
                            Button("删除歌单", role: .destructive) {
                                localStore.delete(id: playlist.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, inset)
            }
        }
        .alert("新建自建歌单", isPresented: $creatingLocal) {
            TextField("歌单名称", text: $localName)
            Button("创建") {
                let name = localName.trimmingCharacters(in: .whitespacesAndNewlines)
                localName = ""
                guard !name.isEmpty else { return }
                _ = localStore.create(name: name)
                ToastCenter.shared.show("歌单已创建")
            }
            Button("取消", role: .cancel) { localName = "" }
        } message: {
            Text("可收录任意平台的歌曲，仅保存在本机")
        }
        .alert("重命名歌单", isPresented: Binding(get: { renamingLocal != nil },
                                              set: { if !$0 { renamingLocal = nil } }),
               presenting: renamingLocal) { item in
            TextField("歌单名称", text: $renameLocalText)
            Button("保存") {
                localStore.rename(id: item.id, to: renameLocalText)
                ToastCenter.shared.show("歌单已重命名")
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showMerge) {
            PlaylistMergeSheet()
        }
    }


    // MARK: - Playlists

    private var playlistSection: some View {
        let entries = LibraryPlaylistOrder.apply(LibraryPlaylistOrder.decode(storedOrder), to: defaultEntries)
        return VStack(alignment: .leading, spacing: sectionSpacing) {
            controls(platformCount: entries.count, localCount: localStore.playlists.count)
                .padding(.horizontal, inset)
            Group {
                if layout == .byPlatform {
                    platformShelves(entries)
                } else if entries.isEmpty {
                    emptyState
                } else {
                    LibraryDensityContainer(density: density) {
                        ForEach(entries) { entry in
                            Button { openDestination(.playlist(entry.playlist.id)) } label: {
                                if density == .list {
                                    PlaylistListRow(playlist: entry.playlist, provider: entry.provider)
                                } else {
                                    // The platform icon and song count share the cover's corner mark.
                                    PlaylistCoverCard(playlist: entry.playlist, badge: entry.provider,
                                                      badgeLabel: String(localized: "\(entry.playlist.trackCount) 首"))
                                }
                            }
                            .buttonStyle(.interactiveCard)
                            .contextMenu { playlistMenu(entry) }
                        }
                    }
                    .padding(.horizontal, inset)
                }
            }
            .alert("重命名歌单", isPresented: Binding(get: { renaming != nil },
                                                 set: { if !$0 { renaming = nil } })) {
                TextField("歌单名称", text: $renameText)
                Button("保存") { if let entry = renaming { rename(entry) } }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog(removing.map { removalTitle($0) } ?? "",
                                isPresented: Binding(get: { removing != nil },
                                                     set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible,
                                presenting: removing) { entry in
                Button(isSystemPlaylist(entry) ? "移除" : (isOwn(entry) ? "删除歌单" : "取消收藏"), role: .destructive) { remove(entry) }
                Button("取消", role: .cancel) {}
            } message: { entry in
                if isSystemPlaylist(entry) {
                    Text("「\(entry.playlist.name)」是\(entry.provider.name)的内置歌单，平台不允许删除；确定后将从 Coda 中隐藏，可在设置里恢复。")
                } else {
                    Text(isOwn(entry) ? "「\(entry.playlist.name)」将从\(entry.provider.name)账号中删除。"
                                      : "「\(entry.playlist.name)」将从\(entry.provider.name)的收藏中移除。")
                }
            }
            // Each platform's shelf says its own failure.
            if layout == .merged { failures }
        }
        .accessibilityElement(children: .contain)
        .alert("新建歌单", isPresented: Binding(get: { creatingFor != nil },
                                             set: { if !$0 { creatingFor = nil } })) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("创建") { if let provider = creatingFor { createPlaylist(on: provider) } }
            Button("取消", role: .cancel) { newPlaylistName = "" }
        } message: {
            Text(creatingFor?.name ?? "")
        }
        .sheet(isPresented: $isReordering) {
            LibraryPlaylistOrderSheet(entries: entries, showsPlatform: showsPlatformBadges) { ordered in
                storedOrder = ordered.map { LibraryPlaylistOrder.encode($0.map(\.id)) } ?? ""
            }
        }
        .sheet(isPresented: $isReorderingLocal) {
            LocalPlaylistOrderSheet(playlists: localStore.playlists)
        }
    }

    // MARK: - By platform

    /// One shelf per signed-in platform, keeping the user's order within each.
    /// A platform whose playlists are hidden (globally, per platform, or one by
    /// one) gets no shelf at all — not an empty header with 「暂无歌单」.
    private func platformShelves(_ entries: [LibraryPlaylistEntry]) -> some View {
        let hidden = HiddenPlaylistStore.shared
        let providers = mode.providers.filter { provider in
            if hidden.hidesPlaylists(of: provider) { return false }
            if entries.contains(where: { $0.provider == provider }) { return true }
            if mode.loadingProviders.contains(provider) || mode.libraries[provider]?.error != nil { return true }
            // Still loading or failed? Handled above. Otherwise only keep the
            // shelf when the platform genuinely has no playlists to show yet.
            return mode.allPlaylists(of: provider).isEmpty
        }
        return VStack(alignment: .leading, spacing: Theme.Spacing.section) {
            ForEach(providers) { provider in
                platformShelf(provider, entries: entries.filter { $0.provider == provider })
            }
        }
    }

    private func platformShelf(_ provider: MusicProvider, entries: [LibraryPlaylistEntry]) -> some View {
        let error = mode.libraries[provider]?.error
        return VStack(alignment: .leading, spacing: sectionSpacing) {
            PlatformSectionHeader(provider: provider, count: entries.count) {
                openDestination(.platformPlaylists(provider))
            }
            .padding(.horizontal, inset)
            if entries.isEmpty {
                Group {
                    if mode.loadingProviders.contains(provider) {
                        ProgressView()
                    } else if let error {
                        HStack(spacing: Theme.Spacing.small) {
                            Text(error).lineLimit(2)
                            Button("重试") { Task { await mode.refresh(force: true) } }
                        }
                    } else {
                        Text("暂无歌单")
                    }
                }
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                let cardWidth = density == .compact ? 112 : Theme.Layout.cardSize
                HomeCoverShelf(items: entries, cardWidth: cardWidth, rows: 1) { entry in
                    Button { openDestination(.playlist(entry.playlist.id)) } label: {
                        PlaylistCoverCard(playlist: entry.playlist, size: cardWidth, badge: entry.provider,
                                          badgeLabel: String(localized: "\(entry.playlist.trackCount) 首"))
                    }
                    .buttonStyle(.interactiveCard)
                    .contextMenu { playlistMenu(entry) }
                }
                if let error {
                    HStack(spacing: Theme.Spacing.small) {
                        Text(error).lineLimit(2).foregroundStyle(.secondary)
                        Button("重试") { Task { await mode.refresh(force: true) } }
                    }
                    .font(Theme.Typography.secondary)
                    .padding(.horizontal, inset)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Marks tell the platforms apart only once there is more than one.
    private var showsPlatformBadges: Bool { mode.providers.count > 1 }

    /// Every platform's 「我喜欢」, then the lists the user made, then the saved ones.
    private var defaultEntries: [LibraryPlaylistEntry] {
        let all = mode.providers.flatMap { provider in
            mode.orderedPlaylists(of: provider, likedID: likedID(of: provider))
                .map { LibraryPlaylistEntry(playlist: $0, provider: provider) }
        }
        func rank(_ entry: LibraryPlaylistEntry) -> Int {
            if entry.playlist.isLikedSongsList || entry.playlist.id == likedID(of: entry.provider) { return 0 }
            return mode.isCreated(entry.playlist, on: entry.provider) ? 1 : 2
        }
        let ranked = all.map { (entry: $0, rank: rank($0)) }
        return (0...2).flatMap { value in ranked.filter { $0.rank == value }.map(\.entry) }
    }

    private func likedID(of provider: MusicProvider) -> Int? {
        provider == account.provider ? account.likedSongsPlaylist?.id : nil
    }

    // MARK: - Long press

    private func isLiked(_ entry: LibraryPlaylistEntry) -> Bool {
        entry.playlist.isLikedSongsList || entry.playlist.id == likedID(of: entry.provider)
    }

    private func isOwn(_ entry: LibraryPlaylistEntry) -> Bool {
        mode.isCreated(entry.playlist, on: entry.provider)
    }

    private func canRename(_ entry: LibraryPlaylistEntry) -> Bool {
        isOwn(entry) && !isLiked(entry) && entry.provider.supportsPlaylistRename
    }

    private func canDelete(_ entry: LibraryPlaylistEntry) -> Bool {
        isOwn(entry) && !isLiked(entry) && entry.provider.supports(.playlistDeletion)
    }

    private func isSystemPlaylist(_ entry: LibraryPlaylistEntry) -> Bool {
        PlatformCatalogStore.isSystemPlaylist(entry.playlist.id)
    }

    private func canUnsubscribe(_ entry: LibraryPlaylistEntry) -> Bool {
        !isOwn(entry) && entry.provider.supports(.playlistSubscriptions)
    }

    private func removalTitle(_ entry: LibraryPlaylistEntry) -> String {
        if isSystemPlaylist(entry) { return String(localized: "从 Coda 移除歌单？") }
        return isOwn(entry) ? String(localized: "删除歌单？") : String(localized: "取消收藏歌单？")
    }

    @ViewBuilder
    private func playlistMenu(_ entry: LibraryPlaylistEntry) -> some View {
        Button {
            CoverFlowPlayback.shared.play(.playlist(entry.playlist.id, name: entry.playlist.name))
        } label: { Label("播放", systemImage: "play") }
        Button { openDestination(.playlist(entry.playlist.id)) } label: {
            Label("打开歌单", systemImage: "music.note.list")
        }
        if canRename(entry) || canDelete(entry) || canUnsubscribe(entry) { Divider() }
        if canRename(entry) {
            Button {
                renameText = entry.playlist.name
                renaming = entry
            } label: { Label("重命名", systemImage: "pencil") }
        }
        if canDelete(entry) {
            Button(role: .destructive) { removing = entry } label: {
                Label(isSystemPlaylist(entry) ? "从 Coda 移除" : "删除歌单", systemImage: "trash")
            }
        } else if canUnsubscribe(entry) {
            Button(role: .destructive) { removing = entry } label: {
                Label("取消收藏", systemImage: "star.slash")
            }
        }
    }

    private func rename(_ entry: LibraryPlaylistEntry) {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != entry.playlist.name else { return }
        Task {
            do {
                // The platform API updates the library list itself.
                _ = try await MusicProviderContext.scope(entry.provider) {
                    try await PlatformCatalogStore.shared.renamePlaylist(id: entry.playlist.id, name: name)
                }
                ToastCenter.shared.show(String(localized: "歌单已重命名"))
            } catch is CancellationError {
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    private func remove(_ entry: LibraryPlaylistEntry) {
        let deleting = isOwn(entry)
        let system = isSystemPlaylist(entry)
        Task {
            do {
                try await MusicProviderContext.scope(entry.provider) {
                    if deleting {
                        try await MusicLibrary.deletePlaylist(id: entry.playlist.id)
                    } else {
                        try await MusicLibrary.subscribePlaylist(id: entry.playlist.id, subscribe: false)
                    }
                }
                ToastCenter.shared.show(system ? String(localized: "已从 Coda 移除")
                                              : (deleting ? String(localized: "歌单已删除") : String(localized: "已取消收藏")))
                await reloadLibrary(of: entry.provider)
            } catch is CancellationError {
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    /// The current platform's lists live on the account; the others on the aggregate.
    private func reloadLibrary(of provider: MusicProvider) async {
        if provider == account.provider {
            await account.refreshLibrary(force: true)
        } else {
            await mode.refresh(force: true)
        }
    }

    // MARK: - Controls

    /// Signed-in platforms a playlist can be created on, in the user's order.
    private var creatableProviders: [MusicProvider] {
        mode.providers.filter { $0.supports(.playlistCreation) }
    }

    private func controls(platformCount: Int, localCount: Int) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            sortMenu(platformCount: platformCount, localCount: localCount)

            Text("\(platformCount + localCount) 个歌单")
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityHidden(true)

            Spacer(minLength: 0)

            if !creatableProviders.isEmpty {
                Menu {
                    Section("新建歌单") {
                        ForEach(creatableProviders) { provider in
                            Button(provider.name) {
                                newPlaylistName = ""
                                creatingFor = provider
                            }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .libraryGlass(in: Circle(), interactive: true)
                }
                .modifier(BorderlessMenu())
                .help("新建歌单")
                .accessibilityLabel("新建歌单")
            }
        }
        .aboveHorizontalScroller()
    }

    /// The order of the playlists, and whether they show as one grid or one shelf per platform.
    private func sortMenu(platformCount: Int, localCount: Int) -> some View {
        Menu {
            Picker("显示方式", selection: $layout) {
                ForEach(LibraryPlaylistLayout.allCases) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("歌单密度", selection: $density) {
                ForEach(LibraryPlaylistDensity.allCases) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button { isReordering = true } label: {
                Label("调整平台歌单顺序…", systemImage: "arrow.up.arrow.down")
            }
            .disabled(platformCount < 2)
            if localCount > 0 {
                Button { isReorderingLocal = true } label: {
                    Label("调整自建歌单顺序…", systemImage: "arrow.up.arrow.down.circle")
                }
                .disabled(localCount < 2)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                Text("排序")
                    .font(Theme.Typography.secondary.weight(.semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .libraryGlass(in: Capsule())
        }
        .modifier(BorderlessMenu())
        .help("排序与显示方式")
        .accessibilityLabel("排序与显示方式")
        .accessibilityValue(Text(layout.title))
    }

    // MARK: - States

    @ViewBuilder
    private var emptyState: some View {
        Group {
            if !mode.loadingProviders.isEmpty {
                ProgressView()
            } else if mode.providers.contains(where: { mode.libraries[$0]?.error != nil }) {
                EmptyView()
            } else {
                Text("暂无歌单")
            }
        }
        .font(Theme.Typography.secondary)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    /// A platform that failed to load says so under the grid, keeping the others' lists.
    @ViewBuilder
    private var failures: some View {
        let failed = mode.providers.filter { mode.libraries[$0]?.error != nil }
        if !failed.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                ForEach(failed) { provider in
                    HStack(spacing: Theme.Spacing.small) {
                        PlatformMark(provider: provider, size: 16)
                        Text(mode.libraries[provider]?.error ?? "").lineLimit(2).foregroundStyle(.secondary)
                        Button("重试") { Task { await mode.refresh(force: true) } }
                    }
                }
            }
            .font(Theme.Typography.secondary)
            .padding(.horizontal, inset)
        }
    }

    // MARK: - Albums

    /// The latest saves; the header opens the whole wall.
    private var albumSection: some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            SectionHeader(title: "收藏的专辑", subtitle: "\(collections.albums.count)") { openDestination(.collections) }
                .padding(.horizontal, inset)
            HomeCoverShelf(items: Array(collections.albums.prefix(24)), cardWidth: Theme.Layout.cardSize, rows: 1) { album in
                Button { openDestination(.album(album.shown.id)) } label: {
                    AlbumWallCard(album: album.shown, providers: album.providers)
                }
                .buttonStyle(.interactiveCard)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Actions

    private func createPlaylist(on provider: MusicProvider) {
        let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        newPlaylistName = ""
        guard !name.isEmpty else { return }
        Task {
            do {
                _ = try await MusicProviderContext.scope(provider) {
                    try await MusicLibrary.createPlaylist(name: name, isPrivate: false)
                }
                ToastCenter.shared.show(String(localized: "歌单已创建"))
                await reloadLibrary(of: provider)
            } catch is CancellationError {
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

/// Local playlist cell mirroring `CoverCardBody`: it reads `flexibleCardWidth`
/// from inside the `CardGrid` environment (reading it on the parent view would
/// always see the default `false` and keep a fixed 178pt card in 3-column mode).
private struct LocalPlaylistCard: View {
    let playlist: LocalPlaylist
    let compact: Bool
    @Environment(\.flexibleCardWidth) private var flexibleWidth

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            artwork
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Text("\(playlist.tracks.count) 首")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(Theme.Spacing.small)
                }
            Text(playlist.name)
                .font(Theme.Typography.body.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .modifier(LocalCardWidth(flexible: flexibleWidth))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var artwork: some View {
        if flexibleWidth {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    LocalPlaylistArtwork(tracks: playlist.tracks,
                                         size: nil,
                                         iconSize: compact ? 30 : 56,
                                         cornerRadius: Theme.Radius.cover)
                }
        } else {
            LocalPlaylistArtwork(tracks: playlist.tracks,
                                 size: Theme.Layout.cardSize,
                                 iconSize: compact ? 30 : 56,
                                 cornerRadius: Theme.Radius.cover)
        }
    }
}

private struct LocalCardWidth: ViewModifier {
    let flexible: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if flexible {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content.frame(width: Theme.Layout.cardSize, alignment: .leading)
        }
    }
}

/// A platform's name opening its playlists, nudging its chevron on hover like `SectionHeader`.
private struct PlatformSectionHeader: View {
    let provider: MusicProvider
    let count: Int
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.small) {
            Button(action: action) {
                HStack(alignment: .center, spacing: Theme.Spacing.small) {
                    PlatformMark(provider: provider, size: 20)
                    HStack(spacing: Theme.Spacing.tight) {
                        Text(provider.name)
                            .font(Theme.Typography.sectionTitle.weight(.semibold))
                            .foregroundStyle(.primary)
                        DisclosureChevron()
                            .offset(x: isHovering ? 2 : 0)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.headerPress)
            .scrollAwareHover { hovering in
                withAnimation(AppAnimation.quick) { isHovering = hovering }
            }
            .accessibilityLabel(provider.name)
            .accessibilityValue(String(localized: "\(count) 个歌单"))
            Text("\(count)")
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Spacer()
        }
        // iOS 16: the shelf below widens its hit area over this row.
        .aboveHorizontalScroller()
    }
}

/// A menu drawn as its own label, without the platform's button chrome.
private struct BorderlessMenu: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(.plain)
            #if os(macOS)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            #endif
    }
}

/// Drag the library's playlists into the order the page shows them in.
private struct LibraryPlaylistOrderSheet: View {
    let showsPlatform: Bool
    /// The new order, or nil to go back to the default one.
    let onSave: ([LibraryPlaylistEntry]?) -> Void
    @State private var entries: [LibraryPlaylistEntry]
    @Environment(\.dismiss) private var dismiss

    init(entries: [LibraryPlaylistEntry], showsPlatform: Bool, onSave: @escaping ([LibraryPlaylistEntry]?) -> Void) {
        _entries = State(initialValue: entries)
        self.showsPlatform = showsPlatform
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries) { row($0) }
                        .onMove { entries.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("拖动歌单调整在音乐库中的顺序，新歌单会排在最前。")
                }
                Section {
                    Button("恢复默认顺序") {
                        onSave(nil)
                        dismiss()
                    }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("调整歌单顺序")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        onSave(entries)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private func row(_ entry: LibraryPlaylistEntry) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: entry.playlist.coverURL?.resizedImageURL(128))
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.playlist.name)
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(1)
                Text(showsPlatform ? "\(entry.provider.name) · \(String(localized: "\(entry.playlist.trackCount) 首歌曲"))"
                                   : String(localized: "\(entry.playlist.trackCount) 首歌曲"))
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            #if os(macOS)
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            #endif
        }
        .accessibilityElement(children: .combine)
    }
}


/// Drag the user's own playlists into the order the library shows them in.
private struct LocalPlaylistOrderSheet: View {
    @State private var playlists: [LocalPlaylist]
    @Environment(\.dismiss) private var dismiss

    init(playlists: [LocalPlaylist]) {
        _playlists = State(initialValue: playlists)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(playlists) { row($0) }
                        .onMove { playlists.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("拖动歌单调整在「自建歌单」中的顺序，新建的歌单会排在最前。")
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("调整自建歌单顺序")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        LocalPlaylistStore.shared.reorder(playlists.map(\.id))
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private func row(_ playlist: LocalPlaylist) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            LocalPlaylistArtwork(tracks: playlist.tracks, size: 44, iconSize: 18,
                                 cornerRadius: Theme.Radius.standard)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(1)
                Text(String(localized: "\(playlist.tracks.count) 首歌曲"))
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            #if os(macOS)
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            #endif
        }
        .accessibilityElement(children: .combine)
    }
}
