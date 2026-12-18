import Foundation

enum VisitOutcome: String, Codable, CaseIterable, Identifiable, Sendable {
    case sale
    case followUp
    case noInterest
    case shopClosed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sale: return "Sale made"
        case .followUp: return "Follow-up needed"
        case .noInterest: return "Not interested"
        case .shopClosed: return "Shop closed"
        }
    }
}

enum SyncStatus: String, Codable, Sendable {
    /// Saved on the phone, not yet accepted by the server (includes "retrying").
    case pending
    /// The server has accepted it.
    case synced
    /// The server permanently rejected it. Needs a human (manual retry).
    case failed
}

struct Visit: Identifiable, Codable, Equatable, Sendable {
    /// Generated on the device at creation. Doubles as the idempotency key for the server,
    /// so a retry after an ambiguous failure can never create a duplicate.
    let id: UUID
    var shopName: String
    var outcome: VisitOutcome
    var note: String
    var createdAt: Date
    var photoFileName: String?

    var syncStatus: SyncStatus
    var attemptCount: Int
    var lastError: String?
    var nextAttemptAt: Date?
    var syncedAt: Date?

    init(
        id: UUID = UUID(),
        shopName: String,
        outcome: VisitOutcome,
        note: String = "",
        createdAt: Date = Date(),
        photoFileName: String? = nil
    ) {
        self.id = id
        self.shopName = shopName
        self.outcome = outcome
        self.note = note
        self.createdAt = createdAt
        self.photoFileName = photoFileName
        self.syncStatus = .pending
        self.attemptCount = 0
        self.lastError = nil
        self.nextAttemptAt = nil
        self.syncedAt = nil
    }
}
