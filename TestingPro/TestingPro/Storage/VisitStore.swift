import Foundation

protocol VisitStoring: Sendable {
    func loadAll() async throws -> [Visit]
    func insert(_ visit: Visit) async throws
    /// Applies `mutate` to the visit and persists. Returns nil if the visit doesn't exist.
    @discardableResult
    func update(id: UUID, _ mutate: @Sendable (inout Visit) -> Void) async throws -> Visit?
}

enum VisitStoreError: Error, Equatable {
    case duplicateID
}

/// Durable on-device storage: one JSON file, written atomically after every change.
///
/// Why a file and not Core Data/SwiftData: the data set is tiny (a day of visits), the
/// access pattern is "load all / append / update one", and an atomic whole-file write
/// cannot leave a half-written store behind if the app is killed mid-save.
actor JSONVisitStore: VisitStoring {
    private struct Envelope: Codable {
        var version: Int
        var visits: [Visit]
    }
    private static let currentVersion = 1

    private let fileURL: URL
    private var visits: [Visit] = []
    private var loaded = false

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    static func defaultURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("FieldVisits", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("visits.json")
    }

    func loadAll() async throws -> [Visit] {
        try ensureLoaded()
        return visits
    }

    func insert(_ visit: Visit) async throws {
        try ensureLoaded()
        guard !visits.contains(where: { $0.id == visit.id }) else { throw VisitStoreError.duplicateID }
        visits.append(visit)
        do { try persist() } catch {
            visits.removeAll { $0.id == visit.id }   // keep memory and disk consistent
            throw error
        }
    }

    @discardableResult
    func update(id: UUID, _ mutate: @Sendable (inout Visit) -> Void) async throws -> Visit? {
        try ensureLoaded()
        guard let index = visits.firstIndex(where: { $0.id == id }) else { return nil }
        let original = visits[index]
        var changed = original
        mutate(&changed)
        visits[index] = changed
        do { try persist() } catch {
            visits[index] = original
            throw error
        }
        return changed
    }

    // MARK: - Private

    private func ensureLoaded() throws {
        guard !loaded else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)   // I/O errors propagate; we never guess
            do {
                visits = try JSONDecoder().decode(Envelope.self, from: data).visits
            } catch is DecodingError {
                // Unreadable file: keep it for forensics instead of overwriting it, start clean.
                quarantineCorruptFile()
                visits = []
            }
        }
        loaded = true
    }

    private func persist() throws {
        let data = try JSONEncoder().encode(Envelope(version: Self.currentVersion, visits: visits))
        #if os(iOS)
        // Readable in the background after first unlock, so syncing works with a locked phone.
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
    }

    private func quarantineCorruptFile() {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = fileURL.deletingLastPathComponent()
            .appendingPathComponent("visits.corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: fileURL, to: backup)
    }
}
