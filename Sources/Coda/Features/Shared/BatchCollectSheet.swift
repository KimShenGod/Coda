import SwiftUI

/// Window-level state for selecting several songs from any song list and
/// collecting them in one pass. `ownerID` keeps the checkmarks scoped to the
/// list that started the selection, so switching pages never leaks selections.
@MainActor
final class BatchCollectPresenter: ObservableObject {
    static let shared = BatchCollectPresenter()

    @Published private(set) var tracks: [Track] = []
    @Published private(set) var selectedIDs: Set<Int> = []
    @Published private(set) var ownerID: UUID?
    @Published private(set) var isSelecting = false

    func begin(tracks: [Track], ownerID: UUID, initialID: Int? = nil) {
        guard !tracks.isEmpty else { return }
        self.tracks = tracks
        self.ownerID = ownerID
        if let initialID {
            selectedIDs = [initialID]
        } else {
            selectedIDs = []
        }
        isSelecting = true
    }

    func end() {
        isSelecting = false
        selectedIDs = []
        tracks = []
        ownerID = nil
    }

    func isActive(for ownerID: UUID) -> Bool {
        isSelecting && self.ownerID == ownerID
    }

    func toggle(_ id: Int) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) }
        else { selectedIDs.insert(id) }
    }

    /// Lets a list view's selection binding write back a whole set.
    func setSelection(_ ids: Set<Int>) {
        selectedIDs = ids
    }

    func toggleAll() {
        if allSelected {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(tracks.map(\.id))
        }
    }

    var selectedTracks: [Track] {
        tracks.filter { selectedIDs.contains($0.id) }
    }

    var allSelected: Bool {
        let ids = Set(tracks.map(\.id))
        return !ids.isEmpty && ids.isSubset(of: selectedIDs)
    }
}

/// Compact floating bar shown only while batch selection is active.
struct BatchCollectBar: View {
    @ObservedObject private var batch = BatchCollectPresenter.shared

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            Button { batch.toggleAll() } label: {
                Image(systemName: batch.allSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21))
                    .foregroundStyle(batch.allSelected ? Theme.accent : .secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(batch.allSelected ? "取消全选" : "全选")

            Text(batch.selectedIDs.isEmpty
                 ? String(localized: "选择歌曲")
                 : String(localized: "已选 \(batch.selectedIDs.count) 首"))
                .font(Theme.Typography.body.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                let chosen = batch.selectedTracks
                guard !chosen.isEmpty else { return }
                batch.end()
                AddToPlaylistPresenter.shared.present(chosen)
            } label: {
                Label("收藏到歌单", systemImage: "music.note.list")
                    .font(Theme.Typography.body.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(batch.selectedIDs.isEmpty)
            .accessibilityIdentifier("batch-collect")

            Button { batch.end() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出多选")
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.control)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.bottom, Theme.Spacing.component)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
