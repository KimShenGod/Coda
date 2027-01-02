import SwiftUI

/// One signed-in platform's account as the library header shows it.
struct LibraryAccountEntry: Identifiable, Equatable {
    let provider: MusicProvider
    let nickname: String
    let avatarURL: String?
    var id: MusicProvider { provider }
}

extension LibraryAccountEntry {
    /// Every signed-in, enabled account, in the user's platform order.
    @MainActor static var enabled: [LibraryAccountEntry] {
        let mode = AggregateMode.shared, account = AccountStore.shared
        return mode.providers.compactMap { provider in
            if provider == account.provider, let profile = account.profile {
                return LibraryAccountEntry(provider: provider, nickname: profile.nickname, avatarURL: profile.avatarUrl)
            }
            guard let item = mode.account(of: provider) else { return nil }
            return LibraryAccountEntry(provider: provider, nickname: item.nickname, avatarURL: item.avatarURL)
        }
    }
}

/// A shortcut beyond cloud, recents and downloads: a labeled capsule where the
/// header has room, else an item of its "more" menu.
struct LibraryShortcut: Identifiable {
    let title: String
    let icon: String
    let action: () -> Void
    var id: String { icon }
}

/// Every signed-in platform at the top of the library at once: the avatars on
/// the left, the platforms' marks and the first account's name on the right,
/// then the shortcuts. The accounts are shown, not tapped.
struct LibraryAccountHeader: View {
    typealias Entry = LibraryAccountEntry

    let entries: [Entry]
    let hasCloud: Bool
    let onLogin: () -> Void
    let onCloud: () -> Void
    let onRecents: () -> Void
    let onDownloads: () -> Void
    /// Shortcuts that sit behind "more" where the row is narrow.
    let extras: [LibraryShortcut]

    @State private var width: CGFloat = 0
    @State private var shortcutsWidth: CGFloat = 0
    /// The labeled rows' natural widths, read off `shortcutRulers`.
    @State private var fullRowWidth: CGFloat = .infinity
    @State private var mainRowWidth: CGFloat = .infinity

    /// The avatar's side, which is also the right column's height: the platform
    /// line sits on the avatar's top edge and the shortcuts on its bottom edge.
    static var height: CGFloat { 100 }
    /// From this width on, accounts' avatars are laid out side by side.
    private static let wideWidth: CGFloat = 600
    /// The stack never takes more than this, however many accounts are signed in.
    private static let maxAvatarStackWidth: CGFloat = 260
    /// Room always kept for the platform marks, nickname and shortcuts on the right.
    private static let minInfoWidth: CGFloat = 240
    /// Above this many platforms the marks collapse into a "+N" suffix.
    private static let maxPlatformMarks = 8

    private var isWide: Bool { width >= Self.wideWidth }
    private var avatarStackWidth: CGFloat {
        guard isWide else { return Self.height }
        let room = width - Self.minInfoWidth - Theme.Spacing.component
        return min(Self.maxAvatarStackWidth, max(Self.height, room))
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.component) {
            LibraryAvatarStack(entries: entries, side: Self.height, fansOut: isWide,
                               maxWidth: avatarStackWidth)
            VStack(alignment: .leading, spacing: 0) {
                platformLine
                Spacer(minLength: 2)
                nameLine
                Spacer(minLength: 2)
                shortcuts
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: Self.height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder
    private var platformLine: some View {
        Group {
            if entries.count > 1 {
                HStack(spacing: 6) {
                    ForEach(entries.prefix(Self.maxPlatformMarks)) { PlatformMark(provider: $0.provider, size: 16) }
                    if entries.count > Self.maxPlatformMarks {
                        Text("+\(entries.count - Self.maxPlatformMarks)")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entries.map(\.provider.name).joined(separator: "、"))
            } else if let provider = entries.first?.provider {
                HStack(spacing: 6) {
                    PlatformMark(provider: provider, size: 16)
                    Text(provider.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 6) {
                    AppIconImage(cornerRadius: 4)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                    Text(verbatim: "Coda")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 16)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var nameLine: some View {
        if let first = entries.first {
            Text(first.nickname)
                .font(.system(size: 22, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
        } else {
            Button(action: onLogin) {
                Text("登录 Coda")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(.plain)
        }
    }

    /// The widest row that fits: every shortcut labeled, then the three main ones
    /// labeled with the rest behind "more", then four equally spaced circles.
    ///
    /// Not a `ViewThatFits`: it rebuilds its candidates on every measurement, and
    /// on iOS 18 a `Menu` among them invalidates the layout each time it is
    /// rebuilt. The library tab stays mounted, so that loop held the main thread
    /// at 100% CPU on every page from launch on. Static labels are measured
    /// instead, and only the row on screen is ever built.
    private var shortcuts: some View {
        Group {
            if fullRowWidth <= shortcutsWidth {
                labeledRow(includingExtras: true)
            } else if mainRowWidth <= shortcutsWidth {
                labeledRow(includingExtras: false)
            } else {
                circleRow
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        // `minWidth: 0` keeps a wide row from stretching the width it is chosen by.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { shortcutsWidth = $0 }
        .background { shortcutRulers }
    }

    private var shortcutRulers: some View {
        ZStack {
            labeledRowRuler(includingExtras: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullRowWidth = $0 }
            labeledRowRuler(includingExtras: false)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { mainRowWidth = $0 }
        }
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `labeledRow`'s size without its buttons, menu and glass.
    private func labeledRowRuler(includingExtras: Bool) -> some View {
        HStack(spacing: Self.labeledRowSpacing) {
            LibraryShortcutCapsuleLabel(title: String(localized: "云盘"), icon: "icloud")
            LibraryShortcutCapsuleLabel(title: String(localized: "最近"), icon: "clock")
            LibraryShortcutCapsuleLabel(title: String(localized: "下载"), icon: "arrow.down")
            if includingExtras {
                ForEach(extras) { LibraryShortcutCapsuleLabel(title: $0.title, icon: $0.icon) }
            } else if !extras.isEmpty {
                Color.clear.frame(width: LibraryShortcutCapsule.height, height: LibraryShortcutCapsule.height)
            }
        }
        .fixedSize()
    }

    private static let labeledRowSpacing: CGFloat = 8

    // These push a page: static glass with a press scale, since interactive glass
    // keeps animating its touch response under the push on iOS 26.
    private func labeledRow(includingExtras: Bool) -> some View {
        HStack(spacing: Self.labeledRowSpacing) {
            cloudButton { LibraryShortcutCapsule(title: String(localized: "云盘"), icon: "icloud") }
            Button(action: onRecents) { LibraryShortcutCapsule(title: String(localized: "最近"), icon: "clock") }
                .buttonStyle(.pressable)
            Button(action: onDownloads) { LibraryShortcutCapsule(title: String(localized: "下载"), icon: "arrow.down") }
                .buttonStyle(.pressable)
            if includingExtras {
                ForEach(extras) { extra in
                    Button(action: extra.action) { LibraryShortcutCapsule(title: extra.title, icon: extra.icon) }
                        .buttonStyle(.pressable)
                }
            } else if !extras.isEmpty {
                moreMenu(side: LibraryShortcutCapsule.height)
            }
        }
        .fixedSize()
    }

    private var circleRow: some View {
        // Equal gaps between the circles, so the row fills the column's width.
        HStack(spacing: 0) {
            cloudButton { LibraryShortcutCircle(icon: "icloud") }
            Spacer(minLength: 8)
            Button(action: onRecents) { LibraryShortcutCircle(icon: "clock") }
                .buttonStyle(.pressable)
                .accessibilityLabel("最近")
            Spacer(minLength: 8)
            Button(action: onDownloads) { LibraryShortcutCircle(icon: "arrow.down") }
                .buttonStyle(.pressable)
                .accessibilityLabel("下载")
            if !extras.isEmpty {
                Spacer(minLength: 8)
                moreMenu(side: 48)
            }
        }
    }

    private func cloudButton(@ViewBuilder label: () -> some View) -> some View {
        Button(action: onCloud, label: label)
            .buttonStyle(.pressable)
            .disabled(!hasCloud)
            .opacity(hasCloud ? 1 : 0.4)
            .accessibilityLabel("云盘")
            .accessibilityIdentifier("profileCloud")
    }

    private func moreMenu(side: CGFloat) -> some View {
        Menu {
            ForEach(extras) { extra in
                Button(action: extra.action) { Label(extra.title, systemImage: extra.icon) }
            }
        } label: {
            LibraryShortcutCircle(icon: "ellipsis", interactive: true, side: side)
        }
        #if os(macOS)
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        #endif
        .accessibilityLabel("更多操作")
    }
}

/// One round icon-only shortcut.
private struct LibraryShortcutCircle: View {
    let icon: String
    /// Only the menu keeps the glass's own touch response; it opens in place.
    var interactive = false
    var side: CGFloat = 48

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: side * 20 / 48, weight: .semibold))
            .frame(width: side, height: side)
            .libraryGlass(in: Circle(), interactive: interactive)
    }
}

/// One shortcut as an icon and its name in a capsule, for wide headers.
private struct LibraryShortcutCapsule: View {
    static let height: CGFloat = 44
    let title: String
    let icon: String

    var body: some View {
        LibraryShortcutCapsuleLabel(title: title, icon: icon)
            .libraryGlass(in: Capsule())
    }
}

/// The capsule's content at its full size, without the glass.
private struct LibraryShortcutCapsuleLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: LibraryShortcutCapsule.height)
    }
}

extension View {
    /// The one surface every button of the library page sits on. On iOS before 26
    /// the glass does not take taps, so the shape does (see AGENTS.md).
    func libraryGlass(in shape: some Shape, interactive: Bool = false) -> some View {
        #if os(macOS)
        compatGlass(in: shape)
            .contentShape(Rectangle())
        #else
        compatGlass(interactive: interactive, in: shape)
            .contentShape(shape)
        #endif
    }
}

/// Every signed-in account's avatar, the first one in front. Wide, they fan out
/// within `maxWidth` and the leftover accounts collapse into a "+N" badge; narrow,
/// at most two peek out from behind the first. Shown only: the stack takes no taps.
private struct LibraryAvatarStack: View {
    typealias Entry = LibraryAccountEntry

    let entries: [Entry]
    let side: CGFloat
    let fansOut: Bool
    /// Hard cap on the stack's width, so many accounts never squeeze the info column.
    let maxWidth: CGFloat

    private var step: CGFloat { fansOut ? side * 0.36 : 14 }

    /// Slots for avatars; on wide layouts a slot is reserved for "+N" when needed.
    private var visibleAvatars: Int {
        guard !entries.isEmpty else { return 0 }
        if !fansOut { return min(entries.count, 3) }
        let capacity = max(1, Int((maxWidth - side) / step) + 1)
        return min(entries.count, max(1, capacity - (entries.count > capacity ? 1 : 0)))
    }
    private var overflow: Int { fansOut ? max(0, entries.count - visibleAvatars) : 0 }
    private var extraSlots: Int { max(0, visibleAvatars - 1) + (overflow > 0 ? 1 : 0) }

    var body: some View {
        let behind = visibleAvatars
        let extra = extraSlots
        ZStack(alignment: .leading) {
            if entries.isEmpty {
                placeholder
                    .frame(width: side, height: side)
                    .clipShape(Circle())
            }
            ForEach(Array(entries.prefix(behind).enumerated()), id: \.element.id) { depth, entry in
                avatar(entry)
                    .frame(width: side, height: side)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(.background, lineWidth: depth == 0 ? 0 : 2))
                    .scaleEffect(fansOut ? 1 : 1 - CGFloat(depth) * 0.12, anchor: .trailing)
                    .offset(x: CGFloat(depth) * step)
                    .opacity(fansOut || depth == 0 ? 1 : 0.75 - Double(depth) * 0.15)
                    .zIndex(Double(entries.count - depth))
            }
            if overflow > 0 {
                overflowBadge
                    .frame(width: side, height: side)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                    .offset(x: CGFloat(behind) * step)
                    .zIndex(Double(entries.count - behind))
            }
        }
        .frame(width: side + CGFloat(extra) * step, height: side, alignment: .leading)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: fansOut)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entries.isEmpty ? String(localized: "未登录") : entries.map(\.nickname).joined(separator: "、"))
    }

    @ViewBuilder
    private func avatar(_ entry: Entry) -> some View {
        CachedAsyncImage(url: entry.avatarURL.flatMap(URL.init(string:))) { placeholder }
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            Image(systemName: "person.fill")
                .font(.system(size: side * 0.4))
                .foregroundStyle(.secondary)
        }
    }

    private var overflowBadge: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            Text("+\(overflow)")
                .font(.system(size: side * 0.26, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}
