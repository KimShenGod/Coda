import SwiftUI

/// Lists the platform playlists removed from Coda on this device, so one can
/// be brought back without signing out or clearing app data.
struct HiddenPlaylistsSettingsPage: View {
    @ObservedObject private var store = HiddenPlaylistStore.shared
    @State private var confirmRestoreAll = false

    var body: some View {
        Form {
            Group {
                if store.entries.isEmpty {
                    Section {
                        VStack(spacing: 8) {
                            Image(systemName: "eye.slash")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("没有隐藏的平台歌单")
                                .font(.subheadline.weight(.medium))
                            Text("平台不允许删除的内置歌单（如酷狗「默认收藏」）在 Coda 里移除后会列在这里。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                } else {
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
                        Text("已隐藏 \(store.entries.count) 个")
                    } footer: {
                        Text("隐藏只影响本设备上的 Coda，不会改动平台账号。恢复后若歌单在平台上仍存在，会重新出现在音乐库与侧边栏。")
                    }
                }
            }
            .pageFormRows()
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .navigationTitle("已隐藏的平台歌单")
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
            Text("将恢复显示 \(store.entries.count) 个隐藏的平台歌单。")
        }
    }
}
