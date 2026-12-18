import SwiftUI
import PhotosUI

struct LogVisitView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var shopName = ""
    @State private var outcome: VisitOutcome = .followUp
    @State private var note = ""
    @State private var photo: UIImage?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var confirmDiscard = false
    @FocusState private var nameFocused: Bool

    private var canSave: Bool {
        !shopName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }
    private var isDirty: Bool { !shopName.isEmpty || !note.isEmpty || photo != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Shop") {
                    TextField("Shop name", text: $shopName)
                        .textInputAutocapitalization(.words)
                        .focused($nameFocused)
                        .submitLabel(.next)
                }
                Section("Outcome") {
                    Picker("Outcome", selection: $outcome) {
                        ForEach(VisitOutcome.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Note") {
                    TextField("What happened?", text: $note, axis: .vertical)
                        .lineLimit(3...8)
                }
                Section("Shop front photo (optional)") { photoSection }
            }
            .navigationTitle("Log visit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isDirty ? (confirmDiscard = true) : dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: {
                        if isSaving { ProgressView() } else { Text("Save").bold() }
                    }
                    .disabled(!canSave)
                }
            }
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Discard this visit?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .alert("Couldn't save visit", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker { image in
                    if let image { photo = image }
                    showingCamera = false
                }.ignoresSafeArea()
            }
            .onChange(of: pickerItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) { photo = image }
                }
            }
            .onAppear { nameFocused = true }
        }
    }

    @ViewBuilder
    private var photoSection: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFit()
                .frame(maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("Selected shop front photo")
            Button("Remove photo", role: .destructive) { self.photo = nil; pickerItem = nil }
        }
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button { showingCamera = true } label: {
                Label(photo == nil ? "Take photo" : "Retake photo", systemImage: "camera")
            }
        }
        PhotosPicker(selection: $pickerItem, matching: .images) {
            Label("Choose from library", systemImage: "photo.on.rectangle")
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await model.addVisit(shopName: shopName, outcome: outcome, note: note, photo: photo)
            dismiss()
        } catch {
            errorMessage = "Your visit was not saved: \(error.localizedDescription) Your entries are still here. Please try again."
        }
    }
}
