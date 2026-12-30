import SwiftUI

/// Uses the same right-hand viewport as comments and the playback queue.
struct NowPlayingAddToPlaylistColumn: View {
    let track: Track
    let onClose: () -> Void

    var body: some View {
        AddToPlaylistContent(tracks: [track], isPlayerPanel: true, onClose: onClose)
            .accessibilityIdentifier("nowPlayingAddToPlaylist")
    }
}

/// Shared by detail-page sheets and the player's responsive side panel.
struct AddToPlaylistContent: View {
    /// One or more songs to collect in a single pass. Always non-empty.
    let tracks: [Track]
    var isPlayerPanel = false
    let onClose: () -> Void
    @EnvironmentObject private var account: AccountStore
    @Environment(\.nowPlayingFlushPanelEdges) private var flushPanelEdges
    @State private var query = ""
    @State private var newName = ""
    /// The platform a new playlist is being named for, chosen from the plus menu.
    @State private var createPlatform: MusicProvider?
    #if os(macOS)
    @State private var showsCreateMenu = false
    #endif
    @FocusState private var isNameFocused: Bool
    @State private var isSaving = false
    @State private var matchedCount = 0
    @State private var included: Set<Int> = []
    /// Same recording on each other platform, keyed by source track ID.
    @State private var matches: [Int: [MusicProvider: Track]] = [:]
    /// Platforms whose search found no acceptable match, keyed by source track ID.
    @State private var unmatched: [Int: Set<MusicProvider>] = [:]
    @ObservedObject private var mode = AggregateMode.shared
    @ObservedObject private var localStore = LocalPlaylistStore.shared
    @State private var isCreatingLocal = false

    private var foreground: Color { isPlayerPanel ? .white : .primary }
    private var secondaryForeground: Color { isPlayerPanel ? .white.opacity(0.6) : .secondary }
    private var separator: Color { isPlayerPanel ? .white.opacity(0.08) : .primary.opacity(0.08) }
    private var track: Track { tracks[0] }
    private var anchorID: Int { track.id }
    private var isBatch: Bool { tracks.count > 1 }

    /// The first song's platform. Other platforms receive their own copy of
    /// every song, matched by title, artist and duration.
    private var provider: MusicProvider { account.provider(for: track) }

    /// Every signed-in platform that can save songs, the song's own first.
    private var platforms: [MusicProvider] {
        let all = mode.providers.filter { $0.supportsFavoriteChanges || $0.supports(.playlistTrackAddition) }
        return all.filter { $0 == provider } + all.filter { $0 != provider }
    }

    private var showsPlatformHeaders: Bool { platforms.count > 1 || platforms.first != provider }

    private func playlists(on platform: MusicProvider) -> [PlaylistSummary] {
        guard platform.supports(.playlistTrackAddition) else { return [] }
        return account.createdPlaylists(on: platform).filter {
            query.isEmpty || $0.name.localizedStandardContains(query)
        }
    }

    private func likedPlaylist(on platform: MusicProvider) -> PlaylistSummary? {
        mode.likedPlaylist(of: platform)
    }

    private func likedName(on platform: MusicProvider) -> String {
        likedPlaylist(on: platform)?.name ?? String(localized: "我喜欢的音乐")
    }

    private func showsLikedRow(on platform: MusicProvider) -> Bool {
        platform.supportsFavoriteChanges
            && (query.isEmpty || likedName(on: platform).localizedStandardContains(query))
    }

    /// Signed-in platforms that can create a playlist and add the song to it.
    private var creationPlatforms: [MusicProvider] {
        platforms.filter { $0.supports(.playlistCreation) && $0.supports(.playlistTrackAddition) }
    }

    /// Reloads membership when an account or another platform's library arrives.
    private var membershipKey: String {
        let lists = platforms.map { "\($0.rawValue):\(account.createdPlaylists(on: $0).count)" }
        return "\(String(describing: account.authenticatedAccountID))|" + lists.joined(separator: ",")
    }

    /// The first song's ID on a platform, once known (used for membership badges).
    private func targetID(on platform: MusicProvider) -> Int? {
        platform == provider ? anchorID : matches[anchorID]?[platform]?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack {
                Text(isBatch ? String(localized: "收藏 \(tracks.count) 首到歌单") : String(localized: "收藏到歌单"))
                    .font(Theme.Typography.sectionTitle.weight(.bold))
                Spacer()
                createMenu
                Button {
                    isNameFocused = false
                    onClose()
                } label: {
                    actionIcon("PlaylistClose", size: 22)
                        .frame(width: 36, height: 36)
                        .modifier(PlaylistControlSurface(isPlayerPanel: isPlayerPanel,
                            playerFill: .white.opacity(0.08), shape: Circle(), interactive: true))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlaylistCreationButtonStyle())
                .accessibilityLabel("关闭收藏到歌单")
                .disabled(isSaving)
            }

            HStack(spacing: Theme.Spacing.control) {
                Image(systemName: "magnifyingglass")
                TextField("搜索歌单", text: $query)
                    .textFieldStyle(.plain)
                    #if os(iOS)
                    .submitLabel(.search)
                    #endif
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("清除搜索")
                }
            }
            .foregroundStyle(secondaryForeground)
            .padding(Theme.Spacing.control)
            .modifier(PlaylistControlSurface(isPlayerPanel: isPlayerPanel,
                playerFill: .black.opacity(0.18), shape: Capsule()))

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let createPlatform {
                        creationEditor(on: createPlatform)
                        Divider().overlay(separator)
                    } else if isCreatingLocal {
                        localCreationEditor
                        Divider().overlay(separator)
                    }
                    localSection
                    if platforms.isEmpty {
                        Text("登录音乐平台后可收藏到平台歌单；自建歌单无需登录")
                            .foregroundStyle(secondaryForeground)
                            .frame(maxWidth: .infinity, minHeight: 100)
                    }
                    ForEach(platforms, id: \.self) { platform in
                        platformSection(platform)
                    }
                }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
        .buttonStyle(.plain)
        .foregroundStyle(foreground)
        .padding(.horizontal, isPlayerPanel && flushPanelEdges ? 0 : Theme.Layout.contentInset)
        .padding(.top, isPlayerPanel && flushPanelEdges ? 0 : Theme.Spacing.component)
        .padding(.bottom, isPlayerPanel && flushPanelEdges ? 0 : Theme.Spacing.small)
        #if os(iOS)
        .modifier(PlayerPanelKeyboardInset(enabled: isPlayerPanel))
        #endif
        .disabled(isSaving)
        .overlay {
            if isSaving {
                VStack(spacing: Theme.Spacing.tight) {
                    ProgressView().tint(foreground)
                    if isBatch {
                        Text("正在匹配 \(matchedCount)/\(tracks.count)")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(secondaryForeground)
                    }
                }
                .padding(Theme.Spacing.component)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .task(id: membershipKey) { await loadMembership() }
        .onDisappear { isNameFocused = false }
    }

    /// Local playlists hold the exact track from any platform, with no matching.
    @ViewBuilder
    private var localSection: some View {
        let lists = localStore.playlists.filter {
            query.isEmpty || $0.name.localizedStandardContains(query)
        }
        if !lists.isEmpty || query.isEmpty {
            HStack(spacing: Theme.Spacing.tight) {
                Text("自建歌单")
                    .font(Theme.Typography.secondary.weight(.semibold))
                    .foregroundStyle(foreground)
                Text("可混合所有平台")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(secondaryForeground)
            }
            .padding(.top, Theme.Spacing.component)
            .padding(.bottom, Theme.Spacing.tight)
            .accessibilityAddTraits(.isHeader)
            if lists.isEmpty {
                Text("还没有自建歌单，点右上角「+」新建")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(secondaryForeground)
                    .padding(.vertical, Theme.Spacing.control)
            }
            ForEach(lists) { playlist in
                localRow(playlist)
                Divider().overlay(separator)
            }
        }
    }

    private func localRow(_ playlist: LocalPlaylist) -> some View {
        let includedCount = tracks.filter { localStore.contains($0, in: playlist.id) }.count
        let allContained = includedCount == tracks.count
        return Button {
            if !isBatch {
                let added = localStore.toggle(track, in: playlist.id)
                ToastCenter.shared.show(added ? "已添加到「\(playlist.name)」" : "已从「\(playlist.name)」中移除")
            } else {
                let added = localStore.add(tracks, to: playlist.id)
                ToastCenter.shared.show(added == 0
                    ? "「\(playlist.name)」已包含所选歌曲"
                    : "已添加 \(added) 首到「\(playlist.name)」")
                onClose()
            }
        } label: {
            row(name: playlist.name,
                detail: "\(playlist.tracks.count) 首 · 跨平台" + membershipSuffix(included: includedCount),
                contains: allContained,
                containsLabel: isBatch ? "" : " · 已包含这首歌") {
                LocalPlaylistArtwork(tracks: playlist.tracks, size: 48, cornerRadius: 9)
            }
        }
        .accessibilityValue(allContained ? "已包含所选歌曲" : "未收藏")
    }

    private func membershipSuffix(included: Int) -> String {
        guard isBatch, included > 0 else { return "" }
        return included == tracks.count ? " · 已包含全部 \(included) 首" : " · 已包含 \(included) 首"
    }

    @ViewBuilder
    private func platformSection(_ platform: MusicProvider) -> some View {
        let lists = playlists(on: platform)
        let showsLiked = showsLikedRow(on: platform)
        if showsPlatformHeaders && (query.isEmpty || showsLiked || !lists.isEmpty) {
            platformHeader(platform)
        }
        if showsLiked {
            likedRow(on: platform)
            Divider().overlay(separator)
        }
        ForEach(lists) { playlist in
            playlistRow(playlist, on: platform)
            Divider().overlay(separator)
        }
        if query.isEmpty && lists.isEmpty && platform.supports(.playlistTrackAddition) && !showsPlatformHeaders {
            Text("还没有创建歌单")
                .foregroundStyle(secondaryForeground)
                .frame(maxWidth: .infinity, minHeight: 100)
        }
    }

    private func platformHeader(_ platform: MusicProvider) -> some View {
        HStack(spacing: Theme.Spacing.tight) {
            Text(platform.name)
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(foreground)
            if platform != provider {
                if isBatch {
                    Text("自动匹配同名歌曲")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(secondaryForeground)
                } else {
                    Text(unmatched[anchorID]?.contains(platform) == true ? "未找到这首歌"
                         : matches[anchorID]?[platform] == nil ? "正在匹配这首歌…" : "已匹配到同一首歌")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(secondaryForeground)
                }
            }
        }
        .padding(.top, Theme.Spacing.component)
        .padding(.bottom, Theme.Spacing.tight)
        .accessibilityAddTraits(.isHeader)
    }

    /// The plus beside close: pick a signed-in platform, then name the playlist.
    /// The plus beside close: pick a signed-in platform, then name the playlist.
    @ViewBuilder
    private var createMenu: some View {
        #if os(macOS)
        // A borderless Menu drops the label's circle; a button with a popover
        // keeps the same look as close.
        Button { showsCreateMenu.toggle() } label: { createMenuLabel }
            .buttonStyle(PlaylistCreationButtonStyle())
            .popover(isPresented: $showsCreateMenu, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Button("自建歌单（跨平台）") {
                        showsCreateMenu = false
                        beginCreatingLocal()
                    }
                    ForEach(creationPlatforms, id: \.self) { platform in
                        Button(platform.name) {
                            showsCreateMenu = false
                            beginCreating(on: platform)
                        }
                    }
                }
                .padding(8)
                .frame(minWidth: 160)
                .buttonStyle(LyricsMoreMenuRowStyle())
            }
            .disabled(isSaving)
            .accessibilityLabel("新建歌单并收藏")
            .accessibilityIdentifier("createPlaylistMenu")
        #else
        Menu {
            Button("自建歌单（跨平台）") { beginCreatingLocal() }
            ForEach(creationPlatforms, id: \.self) { platform in
                Button(platform.name) { beginCreating(on: platform) }
            }
        } label: { createMenuLabel }
            .disabled(isSaving)
            .accessibilityLabel("新建歌单并收藏")
            .accessibilityIdentifier("createPlaylistMenu")
        #endif
    }

    private var createMenuLabel: some View {
        Image(systemName: "plus")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: 36, height: 36)
            .modifier(PlaylistControlSurface(isPlayerPanel: isPlayerPanel,
                playerFill: .white.opacity(0.08), shape: Circle(), interactive: true))
            .frame(width: 44, height: 44)
            // Legacy glass ignores hits; keep the whole circle tappable by finger.
            .contentShape(Rectangle())
    }

    private func beginCreating(on platform: MusicProvider) {
        newName = ""
        isCreatingLocal = false
        createPlatform = platform
        isNameFocused = true
    }

    private func beginCreatingLocal() {
        newName = ""
        createPlatform = nil
        isCreatingLocal = true
        isNameFocused = true
    }

    private var localCreationEditor: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Text("新建跨平台自建歌单")
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(secondaryForeground)
            HStack(spacing: Theme.Spacing.component) {
                TextField("歌单名称", text: $newName)
                    .foregroundStyle(foreground)
                    .tint(foreground)
                    .font(Theme.Typography.body.weight(.semibold))
                    .textFieldStyle(.plain)
                    .focused($isNameFocused)
                    #if os(iOS)
                    .submitLabel(.done)
                    #endif
                    .onSubmit { saveLocal() }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("newPlaylistName")
                    .onAppear { isNameFocused = true }
                Button {
                    isNameFocused = false
                    isCreatingLocal = false
                    newName = ""
                } label: {
                    actionIcon("PlaylistClose", size: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("取消新建歌单")
                Button { saveLocal() } label: {
                    actionIcon("PlaylistConfirm", size: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("创建并收藏")
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .buttonStyle(PlaylistCreationButtonStyle())
        }
        .padding(.vertical, Theme.Spacing.control)
    }

    private func saveLocal() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            ToastCenter.shared.show("请输入歌单名称")
            return
        }
        let created = localStore.create(name: name, tracks: tracks)
        isCreatingLocal = false
        newName = ""
        isNameFocused = false
        ToastCenter.shared.show(isBatch
            ? "已创建「\(created.name)」并收录 \(tracks.count) 首"
            : "已创建「\(created.name)」并收录这首歌")
    }

    private func creationEditor(on platform: MusicProvider) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Text("在\(platform.name)新建歌单")
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(secondaryForeground)
            HStack(spacing: Theme.Spacing.component) {
                TextField("歌单名称", text: $newName)
                    .foregroundStyle(foreground)
                    .tint(foreground)
                    .font(Theme.Typography.body.weight(.semibold))
                    .textFieldStyle(.plain)
                    .focused($isNameFocused)
                    #if os(iOS)
                    .submitLabel(.done)
                    #endif
                    .onSubmit { save() }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("newPlaylistName")
                    .onAppear { isNameFocused = true }
                Button {
                    isNameFocused = false
                    createPlatform = nil
                    newName = ""
                } label: {
                    actionIcon("PlaylistClose", size: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("取消新建歌单")
                Button { save() } label: {
                    actionIcon("PlaylistConfirm", size: 24)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("创建并收藏")
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .buttonStyle(PlaylistCreationButtonStyle())
        }
        .padding(.vertical, Theme.Spacing.control)
    }

    // PlainButtonStyle fades disabled labels on iPadOS 16. Keep all creation
    // actions on the same accent while the empty-name guard disables submission.
    private struct PlaylistCreationButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(Theme.accent)
                .opacity(configuration.isPressed ? 0.65 : 1)
        }
    }

    private func actionIcon(_ name: String, size: CGFloat) -> some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(foreground)
    }

    /// Tapping toggles 「我喜欢」, the same as the old heart button did.
    private func likedRow(on platform: MusicProvider) -> some View {
        let contains = targetID(on: platform).map { account.isLiked($0) } ?? false
        let liked = likedPlaylist(on: platform)
        return Button { toggleLiked(on: platform) } label: {
            row(name: likedName(on: platform),
                detail: liked.map { "\($0.trackCount) 首" } ?? String(localized: "红心歌曲"),
                contains: contains) {
                if let liked {
                    PlaylistArtwork(playlist: liked, pixelSize: 120, animated: false)
                } else {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.accent)
                }
            }
        }
        .accessibilityIdentifier("collectLikedPlaylist-\(platform.rawValue)")
        .accessibilityValue(contains ? "已包含这首歌" : "未收藏")
    }

    private func playlistRow(_ playlist: PlaylistSummary, on platform: MusicProvider) -> some View {
        let contains = included.contains(playlist.id)
        return Button {
            if !isBatch && contains {
                remove(from: playlist, on: platform)
            } else {
                save(to: playlist, on: platform)
            }
        } label: {
            row(name: playlist.name, detail: "\(playlist.trackCount) 首", contains: contains,
                containsLabel: isBatch ? "" : " · 已包含这首歌") {
                PlaylistArtwork(playlist: playlist, pixelSize: 120, animated: false)
            }
        }
        .accessibilityValue(contains ? "已包含这首歌" : "未收藏")
    }

    private func row<Artwork: View>(name: String, detail: String, contains: Bool,
                                    containsLabel: String = " · 已包含这首歌",
                                    @ViewBuilder artwork: () -> Artwork) -> some View {
        HStack(spacing: Theme.Spacing.component) {
            artwork()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(name).font(Theme.Typography.body.weight(.semibold))
                Text(detail + (contains ? containsLabel : ""))
                    .font(Theme.Typography.secondary).foregroundStyle(secondaryForeground)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if contains {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.vertical, Theme.Spacing.control)
        .contentShape(Rectangle())
    }

    /// A song as the platform knows it; searches that platform once per song.
    private func target(for item: Track, on platform: MusicProvider) async -> Track? {
        if platform == account.provider(for: item) { return item }
        if let match = matches[item.id]?[platform] { return match }
        let query = AudioSourceQuery(track: item)
        let songs = try? await MusicProviderContext.scope(platform) {
            try await MusicLibrary.search(query.keyword, type: .songs,
                                        limit: AudioSourceTrackMatcher.candidateLimit).songs
        }
        guard !Task.isCancelled else { return nil }
        let match = AudioSourceTrackMatcher.best(query, in: (songs ?? []).map {
            AudioSourceCandidate(title: $0.name, artist: $0.artistNames, album: $0.album.name,
                             durationMS: $0.durationMS, payload: $0)
        })
        if let match {
            matches[item.id, default: [:]][platform] = match
            unmatched[item.id]?.remove(platform)
        } else if songs != nil {
            unmatched[item.id, default: []].insert(platform)
        }
        return match
    }

    /// Resolves every selected song to its ID on `platform`, reusing cached matches.
    /// Sequential to avoid platform rate limits; the whole batch is then added
    /// through a single `playlistTracks(op: "add")` call.
    private func resolvedIDs(on platform: MusicProvider) async -> [Int] {
        var ids: [Int] = []
        for (offset, item) in tracks.enumerated() {
            guard !Task.isCancelled else { break }
            matchedCount = offset + 1
            guard let match = await target(for: item, on: platform) else { continue }
            if !ids.contains(match.id) { ids.append(match.id) }
        }
        return ids
    }

    /// Shared guard and async wrapper for platform writes.
    private func beginPlatformAction(on platform: MusicProvider,
                                     _ action: @escaping @MainActor ([Int]) async -> Void) {
        guard !isSaving else { return }
        guard account.isLoggedIn(on: platform) else {
            ToastCenter.shared.show("登录后即可收藏歌曲")
            return
        }
        isNameFocused = false
        matchedCount = 0
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            let ids = await resolvedIDs(on: platform)
            guard !ids.isEmpty else {
                ToastCenter.shared.show(isBatch ? "未在\(platform.name)找到这些歌" : "未在\(platform.name)找到这首歌")
                return
            }
            await action(ids)
        }
    }

    private func toggleLiked(on platform: MusicProvider) {
        let name = likedName(on: platform)
        beginPlatformAction(on: platform) { ids in
            if !self.isBatch, let id = ids.first {
                let wasLiked = self.account.isLiked(id)
                await self.account.toggleLike(trackID: id)
                // toggleLike reports its own failures; only confirm a real change.
                guard self.account.isLiked(id) != wasLiked else { return }
                ToastCenter.shared.show(wasLiked ? "已从「\(name)」中移除" : "已收藏到「\(name)」")
                self.onClose()
                return
            }
            var added = 0
            for id in ids where !self.account.isLiked(id) {
                await self.account.toggleLike(trackID: id)
                added += 1
            }
            ToastCenter.shared.show(added == 0
                ? "所选歌曲已在「\(name)」中"
                : "已收藏 \(added) 首到「\(name)」")
            self.onClose()
        }
    }

    private func remove(from playlist: PlaylistSummary, on platform: MusicProvider) {
        guard platform.supports(.playlistChanges) else {
            ToastCenter.shared.show("歌单已包含这首歌")
            onClose()
            return
        }
        guard !isSaving else { return }
        guard account.isLoggedIn(on: platform) else {
            ToastCenter.shared.show("登录后即可收藏歌曲")
            return
        }
        isNameFocused = false
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            guard let target = await target(for: track, on: platform) else {
                ToastCenter.shared.show("未在\(platform.name)找到这首歌")
                return
            }
            do {
                try await MusicLibrary.playlistTracks(op: "del", playlistID: playlist.id, trackIDs: [target.id])
                included.remove(playlist.id)
                ToastCenter.shared.show("已从「\(playlist.name)」中移除")
                onClose()
                await account.refreshLibrary()
            } catch {
                ToastCenter.shared.show("移除失败：\(error.localizedDescription)")
            }
        }
    }

    /// Checks each platform's playlists for the first song, its own platform first.
    private func loadMembership() async {
        included = []
        let scope = account.offlineScope
        for platform in platforms {
            guard !Task.isCancelled, account.offlineScope == scope else { return }
            let lists = account.createdPlaylists(on: platform)
            guard platform == provider || platform.supportsFavoriteChanges || !lists.isEmpty,
                  let target = await target(for: track, on: platform) else { continue }
            guard platform.supports(.playlistTrackAddition) else { continue }
            for playlist in lists {
                guard !Task.isCancelled, account.offlineScope == scope else { return }
                if let scope, let snapshot = await PlaylistSnapshotStore.shared.load(id: playlist.id, scope: scope),
                   snapshot.detail.trackIds.contains(where: { $0.id == target.id }) {
                    included.insert(playlist.id)
                }
                if let detail = try? await MusicLibrary.playlistDetail(id: playlist.id).playlist {
                    guard !Task.isCancelled, account.offlineScope == scope else { return }
                    if detail.trackIds.contains(where: { $0.id == target.id }) { included.insert(playlist.id) }
                    else { included.remove(playlist.id) }
                }
            }
        }
    }

    private func save(to playlist: PlaylistSummary? = nil, on platform: MusicProvider? = nil) {
        guard let platform = platform ?? createPlatform else { return }
        let name = playlist?.name ?? newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            ToastCenter.shared.show("请输入歌单名称")
            return
        }
        beginPlatformAction(on: platform) { ids in
            do {
                let id: Int
                if let playlist { id = playlist.id }
                else {
                    guard let created = try await MusicProviderContext.scope(platform, {
                        try await MusicLibrary.createPlaylist(name: name, isPrivate: false)
                    }) else {
                        ToastCenter.shared.show("收藏失败：未能创建歌单")
                        return
                    }
                    id = created
                }
                try await MusicLibrary.playlistTracks(op: "add", playlistID: id, trackIDs: ids)
                if self.isBatch {
                    let skipped = self.tracks.count - ids.count
                    ToastCenter.shared.show(skipped > 0
                        ? "已收藏 \(ids.count) 首到「\(name)」，\(skipped) 首未匹配"
                        : "已收藏 \(ids.count) 首到「\(name)」")
                } else {
                    ToastCenter.shared.show("已收藏到「\(name)」")
                }
                self.onClose()
                await self.account.refreshLibrary()
            } catch {
                ToastCenter.shared.show("收藏失败：\(error.localizedDescription)")
                await self.account.refreshLibrary()
            }
        }
    }
}


/// Player controls retain their original fills over the artwork backdrop.
/// Standalone sheets use the app's shared glass surfaces.
private struct PlaylistControlSurface<S: Shape>: ViewModifier {
    let isPlayerPanel: Bool
    let playerFill: Color
    let shape: S
    var interactive = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPlayerPanel {
            content.background(playerFill, in: shape)
        } else {
            content.compatGlass(interactive: interactive, in: shape)
        }
    }
}
