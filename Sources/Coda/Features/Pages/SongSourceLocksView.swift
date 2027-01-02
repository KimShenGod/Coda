import SwiftUI

/// Lists every song pinned to a fixed source and lets the listener release
/// locks one by one or all at once.
struct SongSourceLocksView: View {
    @ObservedObject private var store = SongSourceLockStore.shared
    @ObservedObject private var batch = SongSourceBatchLockService.shared
    @State private var confirmClear = false
    @State private var options = SongSourceBatchLockService.Options()

    var body: some View {
        Form {
            Group {
                batchSection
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

    private var batchSection: some View {
        Section {
            Text("遍历歌单中的歌曲，比对官方、其他平台与自定义源的实际音质，并固定各自的最佳流源。")
                .font(.caption).foregroundStyle(.secondary)
            Picker("歌单范围", selection: $options.scope) {
                Text("全部歌单").tag(SongSourceBatchLockService.Scope.all)
                Text("仅自建歌单").tag(SongSourceBatchLockService.Scope.localPlaylists)
                Text("仅平台歌单").tag(SongSourceBatchLockService.Scope.platformPlaylists)
            }
            Picker("抉择策略", selection: $options.strategy) {
                Text("稳定优先").tag(SongSourceBatchLockService.Strategy.stabilityFirst)
                Text("极限音质优先").tag(SongSourceBatchLockService.Strategy.qualityFirst)
            }
            Picker("已有固定", selection: $options.overwrite) {
                Text("跳过已固定").tag(SongSourceBatchLockService.Overwrite.unlockedOnly)
                Text("覆盖并升级").tag(SongSourceBatchLockService.Overwrite.all)
            }
            Toggle("包含其他官方平台", isOn: $options.includeOtherPlatforms)
            Toggle("包含自定义源", isOn: $options.includeCustomSources)
            if batch.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: batch.progress.total == 0 ? 0 : Double(batch.progress.completed) / Double(batch.progress.total))
                    Text("已处理 \(batch.progress.completed) / \(batch.progress.total) · 已固定 \(batch.progress.locked) 首")
                        .font(.caption).foregroundStyle(.secondary)
                    if !batch.progress.currentTitle.isEmpty {
                        Text(batch.progress.currentTitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Button("停止批量固定", role: .destructive) { batch.cancel() }
            } else {
                Button {
                    batch.start(options: options)
                } label: {
                    Label("批量固定最佳音源", systemImage: "pin.fill")
                }
            }
            if let result = batch.lastResult {
                Text("完成：固定 \(result.locked) 首，跳过已固定 \(result.alreadyLocked) 首，无可用音源 \(result.noSource) 首。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("批量固定")
        } footer: {
            Text("已下载的本地文件不参与固定。大歌单比对可能耗时较久，可随时停止并保留已固定的部分。固定后歌曲不再自动切换音源；若自定义源脚本失效，可在「音源优选」解除固定。")
        }
    }
}
