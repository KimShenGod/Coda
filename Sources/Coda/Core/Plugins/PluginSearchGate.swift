import Foundation

/// Serialises catalog searches sent to one script platform and remembers
/// recent answers.
///
/// A merged search asks the platform for songs, artists, albums and playlists
/// at the same time, and keyword suggestions follow every pause in typing.
/// Apple's search API answers such a burst with a rate-limit cooldown that
/// lasts for minutes. Sending one request at a time, leaving a short gap
/// between them, and serving repeated searches from a small cache keeps an
/// ordinary typing session well under that limit.
@MainActor
final class PluginSearchGate {
    struct Key: Hashable {
        let keyword: String
        let kind: SearchKind
        let limit: Int
        let offset: Int
    }

    private struct Entry {
        let page: SearchPage
        let storedAt: ContinuousClock.Instant
    }

    private let clock = ContinuousClock()
    private let minimumGap: Duration
    private let cacheLifetime: Duration
    private let cacheLimit: Int
    private var lastFinished: ContinuousClock.Instant?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var cache: [Key: Entry] = [:]
    private var cacheOrder: [Key] = []

    init(minimumGap: Duration = .milliseconds(220),
         cacheLifetime: Duration = .seconds(180),
         cacheLimit: Int = 120) {
        self.minimumGap = minimumGap
        self.cacheLifetime = cacheLifetime
        self.cacheLimit = cacheLimit
    }

    /// Takes the single search slot; always paired with `release()`.
    func acquire() async {
        if busy {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiters.append(continuation)
            }
        } else {
            busy = true
        }
        // Space requests out from the previous one's completion so a burst
        // never reaches the platform back to back.
        if let lastFinished {
            let next = lastFinished.advanced(by: minimumGap)
            if clock.now < next { try? await Task.sleep(until: next, clock: clock) }
        }
    }

    func release() {
        lastFinished = clock.now
        if waiters.isEmpty {
            busy = false
        } else {
            // Ownership passes straight to the next waiter; `busy` stays true.
            waiters.removeFirst().resume()
        }
    }

    func cached(_ key: Key) -> SearchPage? {
        guard let entry = cache[key] else { return nil }
        if clock.now - entry.storedAt >= cacheLifetime {
            cache[key] = nil
            cacheOrder.removeAll { $0 == key }
            return nil
        }
        return entry.page
    }

    func remember(_ page: SearchPage, for key: Key) {
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = Entry(page: page, storedAt: clock.now)
        while cacheOrder.count > cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }
}
