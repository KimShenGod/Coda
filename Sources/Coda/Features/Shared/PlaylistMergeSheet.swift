import SwiftUI

/// Merges songs from several playlists (local or platform, in any mix) into
/// one deduplicated local playlist. The same recording found on different
/// platforms counts once and keeps the highest-quality source by default; the
/// result goes into a newly created local playlist unless the user picks an
/// existing one.
struct PlaylistMergeSheet: View {
    var preselected: [MergePlaylistCandidate] = []

    @Environment(\.dismiss) private var dismiss
    /// Observed so the active account's playlists refresh while the sheet is open.
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var localStore = LocalPlaylistStore.shared
    @ObservedObject private var mode = AggregateMode.shared

    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var crossPlatform = true
    @State private var preferHigherQuality = true
    /// 0 builds a new local playlist; any other value is an existing local playlist's ID.
    @State private var targetID = 0
    @State private var newName = ""
    @State private var nameEdited = false
    @State private var phase: Phase = .picking
    @State private var loadTask: Task<Void, Never>?

    private enum Phase {
        case picking
        case loading(String)
        case preview(Preview)
    }

    private struct Preview {
        let name: String
        let targetID: Int
        let targetTitle: String
        let sourceTrackCount: Int
        let existingCount: Int
        let mergedTracks: [Track]
        let duplicateGroups: [PlaylistMergeDuplicateGroup]
        let removedCount: Int
        let failures: [String]
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("合并歌单")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(cancelTitle) { cancel() }
                    }
                }
        }
        .onAppear(perform: prepare)
        .onDisappear { loadTask?.cancel() }
        #if os(iOS)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
    }

    // MARK: - Phases

    private var cancelTitle: String {
        switch phase {
        case .picking: return String(localized: "关闭")
        case .loading: return String(localized: "取消")
        case .preview: return String(localized: "重新选择")
        }
    }

    private func cancel() {
        switch phase {
        case .picking:
            dismiss()
        case .loading:
            loadTask?.cancel()
            loadTask = nil
            phase = .picking
        case .preview:
            phase = .picking
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .picking:
            picker
        case .loading(let message):
            loadingView(message)
        case .preview(let preview):
            previewView(preview)
        }
    }

    private func prepare() {
        guard selection.isEmpty, !preselected.isEmpty else { return }
        selection = Set(preselected.map(\.id))
        if !nameEdited { newName = suggestedName }
    }

    // MARK: - Playlist candidates

    private var allCandidates: [MergePlaylistCandidate] {
        var result: [MergePlaylistCandidate] = []
        var seen = Set<String>()
        func add(_ candidate: MergePlaylistCandidate) {
            if seen.insert(candidate.id).inserted { result.append(candidate) }
        }
        preselected.forEach(add)
        localStore.playlists.forEach { add(MergePlaylistCandidate(local: $0)) }
        for provider in mode.providers {
            for playlist in mode.playlists(of: provider) {
                add(MergePlaylistCandidate(playlistID: playlist.id, name: playlist.name,
                                           kind: .platform(provider), trackCount: playlist.trackCount,
                                           coverURL: playlist.coverURL))
            }
        }
        return result
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matchesQuery(_ candidate: MergePlaylistCandidate) -> Bool {
        let q = trimmedQuery
        guard !q.isEmpty else { return true }
        if candidate.name.localizedStandardContains(q) { return true }
        if let provider = candidate.provider, provider.name.localizedStandardContains(q) { return true }
        return false
    }

    private var localCandidates: [MergePlaylistCandidate] {
        allCandidates.filter { $0.isLocal && matchesQuery($0) }
    }

    private struct PlatformSection: Identifiable {
        let provider: MusicProvider
        let items: [MergePlaylistCandidate]
        var id: String { provider.rawValue }
    }

    private var platformSections: [PlatformSection] {
        var order: [MusicProvider] = []
        var groups: [MusicProvider: [MergePlaylistCandidate]] = [:]
        for candidate in allCandidates where !candidate.isLocal {
            guard let provider = candidate.provider else { continue }
            if groups[provider] == nil { order.append(provider) }
            groups[provider, default: []].append(candidate)
        }
        return order.compactMap { provider in
            let items = (groups[provider] ?? []).filter(matchesQuery)
            return items.isEmpty ? nil : PlatformSection(provider: provider, items: items)
        }
    }

    private var selectedCandidates: [MergePlaylistCandidate] {
        allCandidates.filter { selection.contains($0.id) }
    }

    private var selectedTrackCount: Int {
        selectedCandidates.reduce(0) { $0 + $1.trackCount }
    }

    private var suggestedName: String {
        let names = selectedCandidates.map(\.name)
        switch names.count {
        case 0: return ""
        case 1: return String(localized: "\(names[0])（去重）")
        case 2: return "\(names[0]) + \(names[1])"
        default: return String(localized: "\(names[0]) 等 \(names.count) 个歌单合并")
        }
    }

    private func toggle(_ candidate: MergePlaylistCandidate) {
        if selection.contains(candidate.id) {
            selection.remove(candidate.id)
        } else {
            selection.insert(candidate.id)
        }
        if !nameEdited { newName = suggestedName }
    }

    // MARK: - Step 1: pick playlists and rules

    private var picker: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索歌单", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
            }

            if !localCandidates.isEmpty {
                Section("自建歌单") {
                    ForEach(localCandidates) { candidate in candidateRow(candidate) }
                }
            }

            ForEach(platformSections) { section in
                Section(section.provider.name) {
                    ForEach(section.items) { candidate in candidateRow(candidate) }
                }
            }

            if localCandidates.isEmpty && platformSections.isEmpty {
                Section {
                    Text(trimmedQuery.isEmpty ? String(localized: "没有可合并的歌单") : String(localized: "没有匹配的歌单"))
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("合并到", selection: $targetID) {
                    Text("新建自建歌单").tag(0)
                    ForEach(localStore.playlists) { playlist in
                        Text("已有自建歌单：\(playlist.name)").tag(playlist.id)
                    }
                }
                if targetID == 0 {
                    TextField("新歌单名称", text: Binding(get: { newName }, set: { newName = $0; nameEdited = true }))
                }
            } header: {
                Text("合并结果")
            } footer: {
                Text("默认新建一个跨平台自建歌单；歌曲保留各自的原平台来源，不会改动任何平台账号里的歌单。")
            }

            Section {
                Toggle("跨平台同一首歌视为重复", isOn: $crossPlatform)
                Toggle("优先保留高音质源", isOn: $preferHigherQuality)
            } header: {
                Text("去重规则")
            } footer: {
                Text("同一首歌按歌名、歌手与时长（±2 秒）识别。优先保留音源固定过的平台，其次按平台最高音质：网易云 / QQ / 酷狗（母带）> 汽水（Hi-Res）> 其他平台（无损）。")
            }
        }
        .safeAreaInset(edge: .bottom) { pickerBottomBar }
    }

    private func candidateRow(_ candidate: MergePlaylistCandidate) -> some View {
        let selected = selection.contains(candidate.id)
        return Button {
            toggle(candidate)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? Theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.name)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(candidateSubtitle(candidate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func candidateSubtitle(_ candidate: MergePlaylistCandidate) -> String {
        if let provider = candidate.provider {
            return "\(provider.name) · \(candidate.trackCount) 首"
        }
        return String(localized: "自建歌单 · \(candidate.trackCount) 首")
    }

    private var pickerBottomBar: some View {
        HStack(spacing: Theme.Spacing.control) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selection.isEmpty ? String(localized: "选择要合并的歌单")
                                       : String(localized: "已选 \(selection.count) 个歌单"))
                    .font(.body.weight(.semibold))
                if !selection.isEmpty {
                    Text(String(localized: "共 \(selectedTrackCount) 首歌曲"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button {
                startLoading()
            } label: {
                Text("预览合并结果")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(selection.isEmpty ? Color.secondary.opacity(0.35) : Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(selection.isEmpty)
            .accessibilityIdentifier("mergePreviewButton")
        }
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Loading

    private func loadingView(_ message: String) -> some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startLoading() {
        let chosen = selectedCandidates
        guard !chosen.isEmpty else { return }
        loadTask?.cancel()
        let options = PlaylistMergeOptions(crossPlatform: crossPlatform, preferHigherQuality: preferHigherQuality)
        let target = targetID
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = suggestedName
        loadTask = Task { @MainActor in
            phase = .loading(String(localized: "正在读取 \(chosen.count) 个歌单…"))
            var collected: [Track] = []
            var failures: [String] = []
            for (index, candidate) in chosen.enumerated() {
                if Task.isCancelled { return }
                phase = .loading(String(localized: "正在读取「\(candidate.name)」（\(index + 1) / \(chosen.count)）"))
                do {
                    let tracks: [Track]
                    switch candidate.kind {
                    case .local:
                        tracks = LocalPlaylistStore.shared.tracks(in: candidate.playlistID)
                    case .platform:
                        tracks = try await PlaylistMergeLoader.allTracks(playlistID: candidate.playlistID)
                    }
                    collected.append(contentsOf: tracks)
                } catch is CancellationError {
                    return
                } catch {
                    failures.append("\(candidate.name)：\(error.localizedDescription)")
                }
            }
            if Task.isCancelled { return }
            let existingTracks = target == 0 ? [] : LocalPlaylistStore.shared.tracks(in: target)
            let targetTitle: String
            if target == 0 {
                targetTitle = String(localized: "新建自建歌单")
            } else {
                let existingName = LocalPlaylistStore.shared.playlist(id: target)?.name ?? String(localized: "自建歌单")
                targetTitle = "「\(existingName)」"
            }
            let resolvedName = trimmedName.isEmpty ? fallbackName : trimmedName
            let result = PlaylistMergeEngine.merge(existingTracks + collected, options: options)
            phase = .preview(Preview(name: resolvedName,
                                     targetID: target,
                                     targetTitle: targetTitle,
                                     sourceTrackCount: collected.count,
                                     existingCount: existingTracks.count,
                                     mergedTracks: result.tracks,
                                     duplicateGroups: result.duplicateGroups,
                                     removedCount: result.removedCount,
                                     failures: failures))
        }
    }

    // MARK: - Step 2: preview and confirm

    private func previewView(_ preview: Preview) -> some View {
        Form {
            Section {
                LabeledContent("合并结果", value: preview.targetID == 0 ? String(localized: "新建自建歌单") : preview.targetTitle)
                if preview.targetID == 0 {
                    LabeledContent("歌单名称", value: preview.name)
                }
                LabeledContent("读取歌曲", value: String(localized: "\(preview.sourceTrackCount) 首"))
                LabeledContent("合并重复", value: String(localized: "\(preview.removedCount) 首"))
                LabeledContent("保留歌曲", value: String(localized: "\(preview.mergedTracks.count) 首"))
            } header: {
                Text("合并概览")
            } footer: {
                if preview.targetID != 0 {
                    Text("已包含目标歌单原有的 \(preview.existingCount) 首，重复歌曲会一并去重。")
                }
            }

            if !preview.failures.isEmpty {
                Section("未能读取") {
                    ForEach(preview.failures, id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if preview.duplicateGroups.isEmpty {
                Section {
                    Text("没有发现重复歌曲。")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(preview.duplicateGroups.prefix(60)) { group in
                        duplicateRow(group)
                    }
                    if preview.duplicateGroups.count > 60 {
                        Text(String(localized: "另有 \(preview.duplicateGroups.count - 60) 组重复未列出"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("重复歌曲（\(preview.duplicateGroups.count) 组）")
                } footer: {
                    Text("保留顺序：单曲音源固定的平台优先，其次按平台最高音质：网易云 / QQ / 酷狗（母带）> 汽水（Hi-Res）> 其他平台（无损）；同档位保留先出现的版本。")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { previewBottomBar(preview) }
    }

    private func duplicateRow(_ group: PlaylistMergeDuplicateGroup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(group.kept.name)
                .font(.body.weight(.medium))
                .lineLimit(1)
            Text(group.kept.artistNames)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                Text("保留：\(PlaylistMergeEngine.sourceLabel(for: group.kept))")
                    .font(.caption)
                    .lineLimit(1)
            }
            ForEach(group.removed.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "minus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("去重：\(PlaylistMergeEngine.sourceLabel(for: group.removed[index]))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func previewBottomBar(_ preview: Preview) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            Button {
                phase = .picking
            } label: {
                Text("返回修改")
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button {
                commit(preview)
            } label: {
                Text(preview.targetID == 0
                     ? String(localized: "创建自建歌单")
                     : String(localized: "合并到\(preview.targetTitle)"))
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(preview.mergedTracks.isEmpty)
            .accessibilityIdentifier("mergeConfirmButton")
        }
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func commit(_ preview: Preview) {
        let merged = preview.mergedTracks
        let targetID = preview.targetID
        let name = preview.name
        let targetTitle = preview.targetTitle
        RunLog.info(.library, "合并歌单确认：目标\(targetID == 0 ? "新建自建歌单" : "已有歌单 \(targetID)")，\(merged.count) 首")
        // Close the sheet first: creating a playlist publishes a change that
        // rebuilds the library list, and doing that while this sheet is still
        // being dismissed put both large SwiftUI updates in one render pass.
        dismiss()
        Task { @MainActor in
            if targetID == 0 {
                let item = LocalPlaylistStore.shared.create(name: name, tracks: merged)
                RunLog.info(.library, "合并创建自建歌单「\(item.name)」：\(merged.count) 首")
                ToastCenter.shared.show(String(localized: "已创建「\(item.name)」，共 \(merged.count) 首"))
            } else if LocalPlaylistStore.shared.replaceTracks(id: targetID, with: merged) {
                RunLog.info(.library, "合并写入自建歌单 \(targetID)：\(merged.count) 首")
                ToastCenter.shared.show(String(localized: "已合并到\(targetTitle)，共 \(merged.count) 首"))
            } else {
                ToastCenter.shared.show(String(localized: "目标自建歌单已不存在"))
            }
        }
    }
}
