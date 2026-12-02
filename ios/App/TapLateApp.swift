import SwiftUI
import PhotosUI
import TapLateCore

@main struct TapLateApp: App {
    @State private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            HomeView(model: model)
                .preferredColorScheme(model.isPreview && ProcessInfo.processInfo.arguments.contains("--dark") ? .dark : nil)
        }
    }
}

struct HomeView: View {
    @Bindable var model: AppModel
    @State private var photo: PhotosPickerItem?
    @State private var stitchSelection: [PhotosPickerItem] = []
    @State private var stitchRequest: StitchRequest?
    @State private var importing = false
    @State private var settingsPresented = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        LiveTranslationView(model: model)
                    } label: {
                        Label("Live Translation", systemImage: "pip")
                    }
                    .accessibilityIdentifier("live-translation")
                }
                Section {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Choose a screenshot", systemImage: "photo")
                    }
                    .disabled(importing || model.coordinator == nil)
                    #if DEBUG
                    if model.isPreview && ProcessInfo.processInfo.arguments.contains("--stitch-review") {
                        Button {
                            stitchRequest = StitchRequest(selection: [], useFixture: true)
                        } label: { Label("Stitch screenshots", systemImage: "rectangle.portrait.on.rectangle.portrait") }
                        .accessibilityIdentifier("choose-stitch")
                    } else { stitchPicker }
                    #else
                    stitchPicker
                    #endif
                    if let coordinator = model.coordinator, coordinator.storageError == nil, let latest = coordinator.sessions.last {
                        Button { model.openSessionID = latest.id } label: {
                            Label("Open last screenshot", systemImage: "rectangle.on.rectangle")
                        }
                        .accessibilityIdentifier("open-last-screenshot")
                    }
                } header: {
                    Text("Chinese → English")
                } footer: {
                    Text(importing ? "Opening screenshot…" : "Use Back Tap for a new capture, or choose one saved in Photos.")
                }
                if let coordinator = model.coordinator {
                    if let error = coordinator.storageError {
                        Section { Text(error).foregroundStyle(.red) }
                    } else {
                        SessionHistory(model: model, coordinator: coordinator)
                    }
                }
                Section("Back Tap") {
                    Text("In Shortcuts, add Take Screenshot, then tap-late’s Translate Screenshot action. Pass the screenshot into the action.")
                    NavigationLink("Back Tap in LiveContainer") { LiveContainerSetupView() }
                    Text("Assign that Shortcut in Settings → Accessibility → Touch → Back Tap.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("tap-late")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { settingsPresented = true }
                }
            }
            .sheet(isPresented: $settingsPresented) { SettingsView(model: model) }
            .sheet(item: $stitchRequest) { StitchReview(request: $0, model: model) }
            .navigationDestination(isPresented: Binding(
                get: { model.openSessionID != nil },
                set: { if !$0 { model.openSessionID = nil } }
            )) {
                if let id = model.openSessionID, model.coordinator?.storageError == nil {
                    ScreenshotViewer(model: model, sessionID: id).id(id)
                }
            }
        }
        .task { model.seedPreviewIfNeeded() }
        .task(id: scenePhase) {
            model.coordinator?.setActive(scenePhase == .active)
            guard scenePhase == .active else { return }
            // LiveContainer can consume a launch-only URL while the guest is
            // already active, so a scene callback alone would miss captures.
            while !Task.isCancelled {
                await model.scanInbox()
                do { try await Task.sleep(for: .milliseconds(650)) }
                catch { break }
            }
        }
        .onOpenURL { model.acceptFileURL($0) }
        .onChange(of: model.openSessionID) { _, id in
            if id != nil {
                settingsPresented = false
                stitchRequest = nil
            }
        }
        .onChange(of: stitchSelection) { _, selection in
            guard !selection.isEmpty else { return }
            stitchRequest = StitchRequest(selection: selection)
            stitchSelection = []
        }
        .onChange(of: model.coordinator?.sessions.map(\.id)) { _, ids in
            if let id = model.openSessionID, ids?.contains(id) != true { model.openSessionID = nil }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            importing = true
            Task {
                defer { importing = false; photo = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw ImageImportError.invalid }
                    try await model.importImage(data)
                } catch { model.error = error.localizedDescription }
            }
        }
        .alert("Screenshot needs attention", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
            if model.error?.contains("The inbox copy") == true {
                Button("Retry") {
                    model.error = nil
                    model.inbox?.retry()
                    Task { await model.scanInbox() }
                }
            }
        } message: { Text(model.error ?? "Try again.") }
    }

    private var stitchPicker: some View {
        PhotosPicker(selection: $stitchSelection, maxSelectionCount: StitchRaster.maxSelection,
                     selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current) {
            Label("Stitch screenshots", systemImage: "rectangle.portrait.on.rectangle.portrait")
        }
        .disabled(importing || model.coordinator == nil)
        .accessibilityIdentifier("choose-stitch")
    }
}
