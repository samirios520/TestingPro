import Foundation

struct SyncSummary: Equatable, Sendable {
    var attempted = 0
    var succeeded = 0
    var retryScheduled = 0
    var rejected = 0
    var storageErrors = 0
    init() {}

    mutating func add(_ other: SyncSummary) {
        attempted += other.attempted
        succeeded += other.succeeded
        retryScheduled += other.retryScheduled
        rejected += other.rejected
        storageErrors += other.storageErrors
    }
}

/// Pushes pending visits to the server, one at a time, oldest first.
///
/// Guarantees:
///  * Single flight: overlapping `syncNow()` calls never submit the same visit concurrently.
///  * Nothing is lost: the visit is on disk before sync is ever attempted; sync only changes
///    its status fields, and only after the server has said yes.
///  * Crash-safe: "in flight" lives only in memory. If the app dies between the server's
///    "yes" and our write, the visit is still `.pending` on relaunch and is resent; the server
///    dedupes on `visit.id`, so the resend is harmless.
///  * Failures back off exponentially (persisted as `nextAttemptAt`, so it survives restarts).
actor SyncEngine {
    private let store: VisitStoring
    private let api: VisitAPI
    private let backoff: BackoffPolicy
    private let clock: @Sendable () -> Date
    private let random: @Sendable () -> Double
    private var onChange: (@Sendable () async -> Void)?

    private var isDraining = false
    private var rerunRequested = false
    private var rerunForce = false

    init(
        store: VisitStoring,
        api: VisitAPI,
        backoff: BackoffPolicy = BackoffPolicy(),
        clock: @escaping @Sendable () -> Date = { Date() },
        random: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.store = store
        self.api = api
        self.backoff = backoff
        self.clock = clock
        self.random = random
    }

    /// Called after every visit changes so the UI can refresh.
    func setOnChange(_ handler: (@Sendable () async -> Void)?) { onChange = handler }

    /// - Parameter force: ignore backoff timers (used when connectivity returns or the user taps Retry).
    ///   Never touches `.failed` visits; those need `retry(visitID:)`.
    @discardableResult
    func syncNow(force: Bool = false) async -> SyncSummary {
        if isDraining {
            rerunRequested = true
            rerunForce = rerunForce || force
            return SyncSummary()
        }
        isDraining = true
        defer { isDraining = false }

        var total = SyncSummary()
        var nextForce = force
        repeat {
            rerunRequested = false
            rerunForce = false
            total.add(await drainOnce(force: nextForce))
            nextForce = rerunForce
        } while rerunRequested && !Task.isCancelled
        return total
    }

    /// User-initiated retry of a visit, including one the server rejected.
    @discardableResult
    func retry(visitID: UUID) async -> SyncSummary {
        _ = try? await store.update(id: visitID) {
            $0.syncStatus = .pending
            $0.nextAttemptAt = nil
            $0.lastError = nil
        }
        await onChange?()
        return await syncNow(force: true)
    }

    /// When the next automatic attempt is due, or nil if nothing is waiting on a timer.
    func nextRetryDate() async -> Date? {
        guard let all = try? await store.loadAll() else { return nil }
        return all.filter { $0.syncStatus == .pending }
            .compactMap { $0.nextAttemptAt }
            .min()
    }

    // MARK: - Private

    private func drainOnce(force: Bool) async -> SyncSummary {
        var summary = SyncSummary()
        let all: [Visit]
        do { all = try await store.loadAll() } catch {
            summary.storageErrors += 1
            return summary
        }

        let now = clock()
        let due = all
            .filter { $0.syncStatus == .pending && (force || ($0.nextAttemptAt ?? .distantPast) <= now) }
            .sorted { $0.createdAt < $1.createdAt }

        for visit in due {
            if Task.isCancelled { break }
            summary.attempted += 1

            do {
                try await api.submit(visit)
            } catch is CancellationError {
                summary.attempted -= 1   // we didn't really get an answer; don't count it
                break
            } catch {
                await recordFailure(for: visit, error: error, into: &summary)
                await onChange?()
                continue
            }

            let syncedAt = clock()
            do {
                try await store.update(id: visit.id) {
                    $0.syncStatus = .synced
                    $0.syncedAt = syncedAt
                    $0.lastError = nil
                    $0.nextAttemptAt = nil
                }
                summary.succeeded += 1
            } catch {
                // Server has it but we couldn't record that. It stays pending and will be resent;
                // the server dedupes by id.
                summary.storageErrors += 1
            }
            await onChange?()
        }
        return summary
    }

    private func recordFailure(for visit: Visit, error: Error, into summary: inout SyncSummary) async {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        let permanent: Bool
        if case VisitAPIError.rejected = error { permanent = true } else { permanent = false }

        let failedAt = clock()
        let jitter = random()
        let policy = backoff
        do {
            try await store.update(id: visit.id) {
                $0.attemptCount += 1
                $0.lastError = message
                if permanent {
                    $0.syncStatus = .failed
                    $0.nextAttemptAt = nil
                } else {
                    $0.nextAttemptAt = failedAt.addingTimeInterval(
                        policy.delay(afterAttempts: $0.attemptCount, random: jitter))
                }
            }
            if permanent { summary.rejected += 1 } else { summary.retryScheduled += 1 }
        } catch {
            summary.storageErrors += 1
        }
    }
}
