import SwiftUI

struct VisitRow: View {
    let visit: Visit

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let photo = visit.photoFileName { ShopThumbnail(fileName: photo) }
            VStack(alignment: .leading, spacing: 4) {
                Text(visit.shopName).font(.headline)
                Text("\(visit.outcome.title) · \(visit.createdAt.formatted(date: .omitted, time: .shortened))")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !visit.note.isEmpty {
                    Text(visit.note).font(.subheadline).lineLimit(2)
                }
                SyncBadge(visit: visit).padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct SyncBadge: View {
    let visit: Visit

    var body: some View {
        switch visit.syncStatus {
        case .synced:
            Label("Synced", systemImage: "checkmark.icloud.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(.green)
        case .pending where visit.attemptCount == 0:
            Label("Waiting to sync", systemImage: "icloud.and.arrow.up")
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
        case .pending:
            VStack(alignment: .leading, spacing: 2) {
                Label("Not synced · retrying (attempt \(visit.attemptCount))",
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                if let error = visit.lastError {
                    Text(error).font(.caption2).foregroundStyle(.secondary)
                }
            }
        case .failed:
            VStack(alignment: .leading, spacing: 2) {
                Label("Needs attention", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.red)
                if let error = visit.lastError {
                    Text(error).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ShopThumbnail: View {
    @EnvironmentObject private var model: AppModel
    let fileName: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: fileName) { image = await model.photos.thumbnail(named: fileName, maxPixel: 168) }
        .accessibilityLabel("Shop front photo")
    }
}
