import Foundation

/// Serialises plugin requests to hosts that answer bursts with a hard rate
/// limit. Apple Music puts a whole account on a cooldown once several
/// requests reach `amp-api.music.apple.com` (or the web search pages on
/// `music.apple.com`) at the same time, so every plugin request to those
/// hosts takes one shared slot: one request in flight at a time, plus a
/// minimum gap after the previous completion. Other hosts are untouched.
@MainActor
final class PluginHostThrottle {
    static let shared = PluginHostThrottle()

    private struct Lane {
        let gap: Duration
        var busy = false
        var lastFinished: ContinuousClock.Instant?
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let clock = ContinuousClock()
    private var lanes: [String: Lane] = [:]

    private nonisolated static let appleMusicLane = "apple-music"
    private nonisolated static let appleMusicGap = Duration.milliseconds(220)

    /// The lane a URL belongs to, or nil when the host is not throttled.
    nonisolated static func laneID(for url: URL?) -> String? {
        guard let host = url?.host?.lowercased() else { return nil }
        if host == "music.apple.com" || host.hasSuffix(".music.apple.com") { return appleMusicLane }
        return nil
    }

    /// Takes the lane's single slot; always paired with `release(_:)`.
    func acquire(_ laneID: String) async {
        let gap = laneID == Self.appleMusicLane ? Self.appleMusicGap : .zero
        if lanes[laneID]?.busy == true {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lanes[laneID, default: Lane(gap: gap)].waiters.append(continuation)
            }
        } else {
            lanes[laneID, default: Lane(gap: gap)].busy = true
        }
        // Space requests from the previous completion so a burst never
        // reaches the host back to back; a handed-over waiter waits the
        // same gap before it goes out.
        if let last = lanes[laneID]?.lastFinished {
            let next = last.advanced(by: gap)
            if clock.now < next { try? await Task.sleep(until: next, clock: clock) }
        }
    }

    func release(_ laneID: String) {
        guard var lane = lanes[laneID] else { return }
        lane.lastFinished = clock.now
        if lane.waiters.isEmpty {
            lane.busy = false
            lanes[laneID] = lane
        } else {
            let next = lane.waiters.removeFirst()
            lanes[laneID] = lane
            next.resume()
        }
    }
}
