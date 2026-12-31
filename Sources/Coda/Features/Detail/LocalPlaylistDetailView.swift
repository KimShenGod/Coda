import SwiftUI

/// Detail page for a local cross-platform playlist (negative ID).
/// Reads directly from LocalPlaylistStore and never calls a platform playlist API.
struct LocalPlaylistDetailView: View {
    let playlistID: Int
    var onDeleted: (() -> Void)?

    @ObservedObject private var store = LocalPlaylistStore.shared
    private let player = PlayerService.shared
    @State private var filter = ""
    @State private var searchFocused = false
    @State private var sortOrder: PlaylistTrackSort = .addedNewestFirst
    @State private var showRename = false
    @State private var renameText = ""
    @State private var confirmDelete = false
    @State private var showMerge = false
    @Environment(\.dismiss) private var dismiss

    private var playlist: LocalPlaylist? { store.playlist(id: playlistID) }
    private var orderedTracks: [Track] { sortOrder.sorted(playlist?.tracks ?? []) }
    private var filteredTracks: [Track] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return orderedTracks }
        return orderedTracks.filter {
            $0.name.localizedStandardContains(query)
                || $0.artistNames.localizedStandardContains(query)
                || $0.album.name.localizedStandardContains(query)
        }
    }

    var body: some View {
        Group {
            if let playlist {
                SongCollectionSplitPage {
                    PlaylistHeader(
                        artworkURL: playlist.tracks.first?.album.picUrl
                            ?? playlist.tracks.first?.platformSong?.coverURL?.absoluteString,
                        title: playlist.name,
                        subtitle: String(localized: "自建歌单 · 跨平台"),
                        avatarURL: nil,
                        metadataText: String(localized: "\(playlist.tracks.count) 首歌曲"),
                        filter: $filter,
                        searchFocused: $searchFocused
                    ) {
                        PlaylistPrimaryActions(
                            isSaved: true,
                            canSave: false,
                            canPlay: !orderedTracks.isEmpty,
                            isSaving: false,
                            onToggleSaved: {},
                            onPlayAll: {
                                player.play(tracks: orderedTracks, source: .playlist(playlistID),
                                            context: .playlist(id: playlistID, name: playlist.name))
                            },
                            showsSaveButton: false
                        ) {
                            moreMenu(playlist)
                        }
                    }
                } content: {
                    if !filteredTracks.isEmpty {
                        MusicTrackPanel(
                            tracks: filteredTracks,
                            source: .playlist(playlistID),
                            context: .playlist(id: playlistID, name: playlist.name),
                            playbackQueue: orderedTracks,
                            showsLikeButton: false,
                            removableFromPlaylistID: playlistID,
                            onRemoveTrack: { track in
                                store.remove(track, from: playlistID)
                            }
                        )
                    } else if !filter.isEmpty {
                        EmptyStateView(icon: "magnifyingglass", title: "没有匹配的歌曲",
                                       subtitle: "试试其他歌名、歌手或专辑")
                            .frame(minHeight: 180)
                    } else {
                        EmptyStateView(icon: "music.note.list", title: "歌单暂无歌曲",
                                       subtitle: "在其他平台找到歌曲后，点「···」→「添加到歌单…」即可收录")
                            .frame(minHeight: 240)
                    }
                    PlayerClearanceSpacer()
                }
            } else {
                ScenePreservingScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                        EmptyStateView(icon: "music.note.list", title: "歌单不存在或已删除")
                        PlayerClearanceSpacer()
                    }
                }
            }
        }
        .musicLibraryNavigationTitle(playlist?.name ?? String(localized: "自建歌单"), enabled: true)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .confirmationDialog("删除歌单？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除歌单", role: .destructive) { delete() }
            Button("取消", role: .cancel) {}
        } message: { Text("仅删除本机上的自建歌单，不会影响平台账号中的歌单。") }
        .alert("重命名歌单", isPresented: $showRename) {
            TextField("歌单名称", text: $renameText)
            Button("保存") {
                store.rename(id: playlistID, to: renameText)
                ToastCenter.shared.show("歌单已重命名")
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func moreMenu(_ playlist: LocalPlaylist) -> some View {
        Menu {
            Button {
                showMerge = true
            } label: {
                Label("合并歌单…", systemImage: "arrow.triangle.merge")
            }
            Button("重命名歌单") {
                renameText = playlist.name
                showRename = true
            }
            Button("删除歌单", role: .destructive) { confirmDelete = true }
            Menu {
                Picker("排序方式", selection: $sortOrder) {
                    ForEach(PlaylistTrackSort.allCases, id: \.self) { order in
                        Text(LocalizedStringKey(order.rawValue)).tag(order)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: { Label("排序方式", systemImage: "arrow.up.arrow.down") }
        } label: {
            PlaylistMoreLabel()
        }
        .sheet(isPresented: $showMerge) {
            PlaylistMergeSheet(preselected: [MergePlaylistCandidate(local: playlist)])
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("playlistMoreActions")
    }

    private func delete() {
        store.delete(id: playlistID)
        ToastCenter.shared.show("歌单已删除")
        if let onDeleted {
            onDeleted()
        } else {
            dismiss()
        }
    }
}
