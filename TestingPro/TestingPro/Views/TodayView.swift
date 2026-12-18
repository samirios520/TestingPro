import SwiftUI
import Combine

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingLog = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Today")
                .toolbar {
                    #if DEBUG
                    ToolbarItem(placement: .navigationBarLeading) { DebugNetworkMenu() }
                    #endif
                }
                .safeAreaInset(edge: .top, spacing: 0) { StatusBanner() }
                .safeAreaInset(edge: .bottom) { logButton }
                .sheet(isPresented: $showingLog) { LogVisitView() }
                // Re-evaluate "today" when the calendar day rolls over.
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                    model.objectWillChange.send()
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        let visits = model.visitsToday
        if visits.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "storefront").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("No visits yet today").font(.headline)
                Text("Log your first visit. It's saved on this phone even without signal.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            List {
                Section {
                    ForEach(visits) { visit in
                        VisitRow(visit: visit)
                            .swipeActions {
                                if visit.syncStatus != .synced {
                                    Button("Retry") { model.retry(visit) }.tint(.blue)
                                }
                            }
                    }
                } header: {
                    let waiting = visits.filter { $0.syncStatus != .synced }.count
                    Text("\(visits.count) visit\(visits.count == 1 ? "" : "s")"
                         + (waiting > 0 ? " · \(waiting) not synced" : " · all synced"))
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var logButton: some View {
        Button { showingLog = true } label: {
            Label("Log a visit", systemImage: "plus.circle.fill")
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.horizontal).padding(.bottom, 8).padding(.top, 8)
        .background(.bar)
    }
}

private struct StatusBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let warning = model.startupWarning {
                banner(warning, icon: "exclamationmark.octagon.fill", color: .red)
            }
            if !model.isOnline {
                banner(model.unsyncedCount > 0
                       ? "Offline · \(model.unsyncedCount) waiting to sync"
                       : "Offline · visits are saved on this phone",
                       icon: "wifi.slash", color: .orange)
            } else if model.needsAttentionCount > 0 {
                banner("\(model.needsAttentionCount) visit(s) need attention. Swipe to retry.",
                       icon: "exclamationmark.triangle.fill", color: .red)
            } else if model.isSyncing && model.unsyncedCount > 0 {
                banner("Syncing…", icon: "arrow.triangle.2.circlepath", color: .blue)
            }
        }
    }

    private func banner(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.medium))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal).padding(.vertical, 8)
            .background(color.opacity(0.12))
            .accessibilityElement(children: .combine)
    }
}

#if DEBUG
/// Lets a reviewer flip the fake endpoint between working / down / flaky to watch retries happen.
private struct DebugNetworkMenu: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection = "ok"

    var body: some View {
        Menu {
            Picker("Fake server", selection: $selection) {
                Text("Working").tag("ok")
                Text("Down (offline)").tag("offline")
                Text("503 errors").tag("503")
                Text("Flaky (50%)").tag("flaky")
                Text("Rejects (422)").tag("reject")
            }
        } label: {
            Image(systemName: "antenna.radiowaves.left.and.right")
        }
        .onChange(of: selection) { value in
            let behavior: FakeVisitAPI.Behavior = switch value {
            case "offline": .offline
            case "503": .serverError
            case "flaky": .flaky(failureRate: 0.5)
            case "reject": .reject
            default: .succeed
            }
            Task { await model.fakeAPI.setBehavior(behavior) }
        }
    }
}
#endif
