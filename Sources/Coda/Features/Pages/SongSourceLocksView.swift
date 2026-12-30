import SwiftUI

/// Lists every song pinned to a fixed source and lets the listener release
/// locks one by one or all at once.
struct SongSourceLocksView: View {
    @ObservedObject private var store = SongSourceLockStore.shared
    @State private var confirmClear = false

    var body: some View {
        Form {
            Group {
                if store.entries.isEmpty {
                    Section {
                        VStack(spacing: 8) {
                            Image(systemName: "pin.slash")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("还没有固定音源的歌曲")
                                .font(.subheadline.weight(.medium))
                            Text("在播放页「音源优选」中可把某首歌固定到指定音源，避免每次播放匹配到不同版本。")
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
                                Image(systemName: "pin.fill")
                                    .font(.caption)
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title).font(.body.weight(.medium)).lineLimit(1)
                                    Text(entry.artist.isEmpty ? String(localized: "未知歌手") : entry.artist)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    Text(entry.sourceLabel)
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    store.unlock(id: entry.id)
                                } label: {
                                    Image(systemName: "pin.slash")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("解除固定")
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { store.unlock(id: entry.id) } label: {
                                    Label("解除", systemImage: "pin.slash")
                                }
                            }
                        }
                    } header: {
                        Text("已固定 \(store.entries.count) 首")
                    } footer: {
                        Text("固定后这些歌曲只从指定音源播放，不再因自动优选或其他平台匹配结果变成不同版本。")
                    }
                }
            }
            .pageFormRows()
        }
        .pageFormStyle()
        .nativeTabBarScrolling()
        .navigationTitle("单曲音源固定")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !store.entries.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    Button("全部清除") { confirmClear = true }
                        .foregroundStyle(.red)
                }
            }
        }
        .alert("清除全部固定音源？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { store.unlockAll() }
        } message: {
            Text("将解除 \(store.entries.count) 首歌曲的音源固定，不影响已下载的歌曲。")
        }
    }
}
