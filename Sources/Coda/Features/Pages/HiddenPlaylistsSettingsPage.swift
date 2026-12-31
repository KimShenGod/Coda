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
                HideAllPlatformsToggleSection()
                PlatformHideTogglesSection()
                ForEach(mode.providers) { provider in
                    ProviderPlaylistHideSection(provider: provider, showsHint: provider == mode.providers.first)
                }
                HiddenPlaylistEntriesSection()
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
}

private struct HideAllPlatformsToggleSection: View {
    @ObservedObject private var store = HiddenPlaylistStore.shared

    var body: some View {
        Section {
            Toggle(isOn: toggleBinding) {
                Text("隐藏全部平台歌单")
            }
        } header: {
            Text("全部")
        } footer: {
            Text("开启后音乐库与侧边栏不再显示任何平台的歌单，自建歌单不受影响；关闭后恢复显示。")
        }
    }

    private var toggleBinding: Binding<Bool> {
        Binding(get: { store.hidesAllPlatformPlaylists },
                set: { store.setHidesAllPlatformPlaylists($0) })
    }
}

private struct PlatformHideTogglesSection: View {
    @ObservedObject private var store = HiddenPlaylistStore.shared
    @ObservedObject private var mode = AggregateMode.shared

    var body: some View {
        if !mode.providers.isEmpty {
            Section {
                ForEach(mode.providers) { provider in
                    Toggle(isOn: binding(for: provider)) {
                        Text(provider.name)
                    }
                }
            } header: {
                Text("按平台隐藏")
            } footer: {
                Text("打开某个平台的开关后，该平台的全部歌单都会隐藏（包括「我喜欢的音乐」）。开启「隐藏全部平台歌单」时这里不生效。")
            }
            .disabled(store.hidesAllPlatformPlaylists)
        }
    }

    private func binding(for provider: MusicProvider) -> Binding<Bool> {
        Binding(get: { store.isProviderHidden(provider) },
                set: { store.setProvider(provider, hidden: $0) })
    }
}

private struct ProviderPlaylistHideSection: View {
    let provider: MusicProvider
    let showsHint: Bool
    @ObservedObject private var mode = AggregateMode.shared

    var body: some View {
        let playlists = mode.allPlaylists(of: provider)
        if !playlists.isEmpty {
            Section {
                ForEach(playlists) { playlist in
                    PlaylistHideRow(playlist: playlist, provider: provider)
                }
            } header: {
                Text("指定\(provider.name)歌单")
            } footer: {
                if showsHint {
                    Text("点右侧按钮可单独隐藏或显示某个歌单；平台不允许删除的「默认收藏」等歌单也在这里控制。")
                }
            }
        }
    }
}

private struct PlaylistHideRow: View {
    let playlist: PlaylistSummary
    let provider: MusicProvider
    @ObservedObject private var store = HiddenPlaylistStore.shared

    var body: some View {
        HStack(spacing: Theme.Spacing.component) {
            eyeIcon
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).font(.body).lineLimit(1)
                Text("\(playlist.trackCount) 首").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            toggleButton
        }
    }

    private var isHidden: Bool { store.isHidden(playlist.id) }

    private var eyeIcon: some View {
        Image(systemName: isHidden ? "eye.slash" : "eye")
            .font(.caption)
            .foregroundStyle(isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accent))
            .frame(width: 18)
            .accessibilityHidden(true)
    }

    private var toggleButton: some View {
        Button {
            if isHidden {
                store.restore(id: playlist.id)
            } else {
                store.hide(id: playlist.id, name: playlist.name, provider: provider)
            }
        } label: {
            Text(isHidden ? "已隐藏" : "显示中")
                .font(.caption.weight(.medium))
                .foregroundStyle(isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accent))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isHidden ? "显示这个歌单" : "隐藏这个歌单")
    }
}

private struct HiddenPlaylistEntriesSection: View {
    @ObservedObject private var store = HiddenPlaylistStore.shared

    var body: some View {
        if !store.entries.isEmpty {
            Section {
                ForEach(store.entries) { entry in
                    HiddenPlaylistEntryRow(entry: entry)
                }
            } header: {
                Text("已单独隐藏 \(store.entries.count) 个")
            } footer: {
                Text("隐藏只影响本设备上的 Coda，不会改动平台账号。恢复后若歌单在平台上仍存在，会重新出现在音乐库与侧边栏。")
            }
        }
    }
}

private struct HiddenPlaylistEntryRow: View {
    let entry: HiddenPlaylistStore.Entry
    @ObservedObject private var store = HiddenPlaylistStore.shared

    var body: some View {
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
                restore()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("恢复显示")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                store.restore(id: entry.id)
            } label: {
                Label("恢复", systemImage: "arrow.uturn.backward")
            }
            .tint(Theme.accent)
        }
    }

    private func restore() {
        store.restore(id: entry.id)
        ToastCenter.shared.show("已恢复显示")
    }
}
