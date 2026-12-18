import SwiftUI
import os
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var visits: [Visit] = []
    @Published private(set) var isOnline = true
    @Published private(set) var isSyncing = false
    @Published var startupWarning: String?

    let photos: PhotoStore
    let fakeAPI: FakeVisitAPI

    private let store: VisitStoring
    private let engine: SyncEngine
    private let monitor = ConnectivityMonitor()
    private let log = Logger(subsystem: "com.example.FieldVisits", category: "sync")
    private var retryTask: Task<Void, Never>?
    private var activeSyncs = 0
    private var started = false

    init(store: VisitStoring, api: FakeVisitAPI, photos: PhotoStore, startupWarning: String? = nil) {
        self.store = store
        self.fakeAPI = api
        self.photos = photos
        self.engine = SyncEngine(store: store, api: api)
        self.startupWarning = startupWarning
    }

    static func live() -> AppModel {
        let api = FakeVisitAPI(behavior: .succeed, latency: 0.6)
        let photos = PhotoStore(directory: PhotoStore.defaultDirectory())
        do {
            let store = JSONVisitStore(fileURL: try JSONVisitStore.defaultURL())
            return AppModel(store: store, api: api, photos: photos)
        } catch {
            // Extremely unlikely, but don't crash a field agent's app: fall back and say so loudly.
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("visits.json")
            return AppModel(
                store: JSONVisitStore(fileURL: tmp), api: api, photos: photos,
                startupWarning: "Visits can't be saved permanently on this device right now.")
        }
    }

    // MARK: - Derived

    var visitsToday: [Visit] {
        visits.filter { Calendar.current.isDateInToday($0.createdAt) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Across all days: an unsynced visit from yesterday still matters.
    var unsyncedCount: Int { visits.filter { $0.syncStatus != .synced }.count }
    var needsAttentionCount: Int { visits.filter { $0.syncStatus == .failed }.count }

    // MARK: - Lifecycle

    func start() async {
        guard !started else { return }
        started = true
        await engine.setOnChange { [weak self] in await self?.reload() }
        await reload()
        monitor.start { [weak self] online in self?.connectivityChanged(online) }
        await sync(force: true)
    }

    private func connectivityChanged(_ online: Bool) {
        let regained = online && !isOnline
        isOnline = online
        if regained { Task { await sync(force: true) } }   // signal is back: skip the backoff wait
    }

    // MARK: - Actions

    func addVisit(shopName: String, outcome: VisitOutcome, note: String, photo: UIImage?) async throws {
        var fileName: String?
        if let photo { fileName = try await photos.save(photo) }
        let visit = Visit(
            shopName: shopName.trimmingCharacters(in: .whitespacesAndNewlines),
            outcome: outcome,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            photoFileName: fileName)
        do {
            try await store.insert(visit)      // durable BEFORE anything else happens
        } catch {
            if let fileName { photos.delete(fileName) }
            throw error
        }
        await reload()
        Task { await sync(force: true) }
    }

    func retry(_ visit: Visit) {
        Task {
            await engine.retry(visitID: visit.id)
            await reload()
        }
    }

    func sync(force: Bool = false) async {
        if !force && !isOnline { return }     // timer fired while offline; connectivity change will resume
        activeSyncs += 1
        isSyncing = true
        let summary = await engine.syncNow(force: force)
        activeSyncs -= 1
        isSyncing = activeSyncs > 0
        if summary.attempted > 0 {
            log.info("sync: attempted \(summary.attempted) ok \(summary.succeeded) retry \(summary.retryScheduled) rejected \(summary.rejected)")
        }
        if summary.storageErrors > 0 { log.error("sync: \(summary.storageErrors) storage errors") }
        await reload()
    }

    // MARK: - Internals

    private func reload() async {
        do { visits = try await store.loadAll() } catch {
            startupWarning = "Couldn't read saved visits: \(error.localizedDescription)"
            log.error("reload failed: \(error.localizedDescription)")
        }
        await scheduleRetry()
    }

    /// One timer, aimed at the earliest backoff expiry among pending visits.
    private func scheduleRetry() async {
        retryTask?.cancel()
        retryTask = nil
        guard let date = await engine.nextRetryDate() else { return }
        let delay = max(0.5, date.timeIntervalSinceNow)
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            await self.sync()
        }
    }
}
