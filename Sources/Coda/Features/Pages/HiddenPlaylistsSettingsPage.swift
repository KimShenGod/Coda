import SwiftUI

/// Controls which platform playlists Coda shows: everything at once, one
/// platform at a time, or single lists — plus the lists removed from the
/// library, one by one restorable here.
struct HiddenPlaylistsSettingsPage: View {
    @ObservedObject private var store = HiddenPlaylistStore.shared
    @ObservedObject private var mode = AggregateMode.shared
    @State private var confirmRestoreAll = false

    var body: some View {
        Form {
            Group {
                Section {
                    Toggle("隐藏全部平台歌单", isOn: Binding(
                        get: { store.hidesAllPlatformPlaylists },
                        set: { store.setHidesAllPlatformPlaylists($0) }))
                } header: {
                    Text("全部")
                } footer: {
                    Text("开启后音乐库与侧边栏不再显示任何平台的歌单，自建歌单不受影响；关闭后恢复显示。")
                }

                if !mode.providers.isEmpty {
                    Section {
                        ForEach(mode.providers) { provider in
                            Toggle(isOn: Binding(
                                get: { store.isProviderHidden(provider) },
                                set: { store.setProvider(provider, hidden: $0) })) {
                                Text(provider.name)
                            }
                        }
                    } header: {
                        Text("按平台隐藏")
                    } footer: {
                        Text("打开某个平台的开关后，该平台的全部歌单都会隐藏（包括「我喜欢的音乐」）。开启「隐藏全部平台歌单」时这里不生效。")
                    }
                    .disabled(store.hidesAllPlatformPlaylists)

                    ForEach(mode.providers) { provider in
                        let playlists = mode.allPlaylists(of: provider)
                        if !playlists.isEmpty {
                            Section {
                                ForEach(playlists) { playlist in
                                    playlistRow(playlist, provider: provider)
                                }
                            } header: {
                                Text("指定\(provider.name)歌单")
                            } footer: {
                                if provider == mode.providers.first {
                                    Text("点右侧眼睛图标可单独隐藏或显示某个歌单；平台不允许删除的「默认收藏」等歌单也在这里控制。")
                                }
                            }
                        }
                    }
                }

                if !store.entries.isEmpty {
                    Section {
                        ForEach(store.entries) { entry in
                            HStack(spacing: Theme.Spacing.component) {
                                Image(systemName: "eye.slash.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).font(.body.weight(.medium)).lineLimit(1)
                                    Text(entry.provider.name)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    store.restore(id: entry.id)
                                    ToastCenter.shared.show("已恢复显示")
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                        .foregroundStyle(Theme.accent)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("恢复显示")
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button { store.restore(id: entry.id) } label: {
                                    Label("恢复", systemImage: "arrow.uturn.backward")
                                }
                                .tint(Theme.accent)
                            }
                        }
                    } header: {
                        Text("已单独隐藏 \(store.entries.count) 个")
                    } footer: {
                        Text("隐藏只影响本设备上的 Coda，不会改动平台账号。恢复后若歌单在平台上仍存在，会重新出现在音乐库与侧边栏。")
                    }
                }
            }
            .pageFormRows()
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .navigationTitle("隐藏平台歌单")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !store.entries.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    Button("全部恢复") { confirmRestoreAll = true }
                }
            }
        }
        .alert("恢复全部歌单？", isPresented: $confirmRestoreAll) {
            Button("取消", role: .cancel) {}
            Button("恢复") {
                store.restoreAll()
                ToastCenter.shared.show("已恢复全部歌单")
            }
        } message: {
            Text("将清除 \(store.entries.count) 个歌单的单独隐藏记录；按平台或全部隐藏的开关不受影响。")
        }
    }

    private func playlistRow(_ playlist: PlaylistSummary, _ provider: MusicProvider) -> some View {
        let hidden = store.isHidden(playlist.id)
        return HStack(spacing: Theme.Spacing.component) {
            Image(systemName: hidden ? "eye.slash" : "eye")
                .font(.caption)
                .foregroundStyle(hidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accent))
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(.body).lineLimit(1)
                Text("\(playlist.trackCount) 首").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                if hidden {
                    store.restore(id: playlist.id)
                } else {
                    store.hide(id: playlist.id, name: playlist.name, provider: provider)
                }
            } label: {
                Text(hidden ? "已隐藏" : "显示中")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(hidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accent))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(hidden ? "显示这个歌单" : "隐藏这个歌单")
        }
    }
}
