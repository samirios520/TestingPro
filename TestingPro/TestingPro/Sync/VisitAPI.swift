import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol VisitAPI: Sendable {
    /// Must be idempotent on `visit.id`: submitting the same visit twice is not an error
    /// and does not create two records.
    func submit(_ visit: Visit) async throws
}

enum VisitAPIError: Error, LocalizedError, Sendable {
    /// Worth retrying (server down, 5xx, timeout).
    case transient(String)
    /// The server will never accept this payload (4xx validation). Retrying won't help.
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .transient(let m), .rejected(let m): return m
        }
    }
}

/// Stand-in for the real endpoint. Behaves like an idempotent server with controllable failures.
actor FakeVisitAPI: VisitAPI {
    enum Behavior: Equatable, Sendable {
        case succeed
        case offline                 // every request fails like a dropped connection
        case serverError             // 503
        case reject                  // 422, permanent
        case flaky(failureRate: Double)
    }

    private var behavior: Behavior
    private let latency: UInt64
    private(set) var received: [UUID: Visit] = [:]
    private(set) var submissionCount = 0

    init(behavior: Behavior = .succeed, latency: TimeInterval = 0.4) {
        self.behavior = behavior
        self.latency = UInt64(latency * 1_000_000_000)
    }

    func setBehavior(_ newValue: Behavior) { behavior = newValue }

    func submit(_ visit: Visit) async throws {
        submissionCount += 1
        if latency > 0 { try await Task.sleep(nanoseconds: latency) }
        switch behavior {
        case .succeed:
            break
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .serverError:
            throw VisitAPIError.transient("Server unavailable (503)")
        case .reject:
            throw VisitAPIError.rejected("Server rejected this visit (422)")
        case .flaky(let rate):
            if Double.random(in: 0...1) < rate { throw URLError(.timedOut) }
        }
        received[visit.id] = visit   // keyed by id => idempotent
    }
}
