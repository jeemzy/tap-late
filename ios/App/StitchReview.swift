import PhotosUI
import SwiftUI
import TapLateCore

struct StitchRequest: Identifiable {
    let id = UUID()
    let selection: [PhotosPickerItem]
    #if DEBUG
    var useFixture = false
    #endif
}

struct StitchJoin: Equatable {
    let previousEnd: Double
    let nextStart: Double
    let confirmed: Bool

    static let review = Self(previousEnd: 1, nextStart: 0, confirmed: false)
    static let edgeToEdge = Self(previousEnd: 1, nextStart: 0, confirmed: true)
}

struct StitchReview: View {
    private struct Pair: Hashable {
        let previous: UUID
        let next: UUID
    }

    let request: StitchRequest
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var directory = URL.temporaryDirectory.appendingPathComponent("stitch-review-" + UUID().uuidString)
    @State private var photos: [StitchPhoto] = []
    @State private var selectionOrder: [UUID] = []
    @State private var analysis: StitchAnalysis?
    @State private var suggested: [Pair: StitchJoin] = [:]
    @State private var corrections: [Pair: StitchJoin] = [:]
    @State private var loading = true
    @State private var working = false
    @State private var error: String?
    @State private var editMode: EditMode = .inactive

    private var pairs: [Pair] {
        zip(photos, photos.dropFirst()).map { Pair(previous: $0.0.id, next: $0.1.id) }
    }

    private func join(_ pair: Pair) -> StitchJoin { corrections[pair] ?? suggested[pair] ?? .review }

    private var crops: [StitchCrop]? {
        guard photos.count >= 2 else { return nil }
        let joins = pairs.map { join($0) }
        guard joins.allSatisfy(\.confirmed) else { return nil }
        let crops = zip([0] + joins.map(\.nextStart), joins.map(\.previousEnd) + [1]).map { StitchCrop(top: $0.0, bottom: $0.1) }
        guard crops.allSatisfy({ $0.top < $0.bottom }) else { return nil }
        return crops
    }

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    ProgressView("Preparing screenshots…")
                } else if photos.count < 2 {
                    ContentUnavailableView("Choose two or more screenshots", systemImage: "photo.on.rectangle.angled")
                }
                if !photos.isEmpty {
                    Section {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                            HStack(spacing: 12) {
                                thumbnail(photo)
                                Text("Screenshot \(index + 1)")
                            }
                            .accessibilityIdentifier("stitch-photo-\(index + 1)")
                        }
                        .onMove { photos.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { photos.remove(atOffsets: $0) }
                    } header: {
                        Text("Page order")
                    } footer: {
                        if photos.count >= 2 { Text("Use Edit to drag or remove screenshots. Auto-sort proposes an order using their visual overlaps.") }
                    }
                }
                if photos.count >= 2 {
                    Section {
                        ForEach(Array(pairs.enumerated()), id: \.element) { index, pair in
                            let previous = photos[index]
                            let next = photos[index + 1]
                            let value = join(pair)
                            NavigationLink {
                                StitchJoinEditor(index: index, previous: previous, next: next,
                                                 join: Binding(get: { join(pair) }, set: { corrections[pair] = $0 }),
                                                 suggested: suggested[pair])
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("Join \(index + 1) → \(index + 2)")
                                    Text(value.confirmed ? (corrections[pair] == nil ? "Overlap matched" : "Manually adjusted") : "Review overlap")
                                        .font(.subheadline)
                                        .foregroundStyle(value.confirmed ? Color.secondary : Color.orange)
                                    StitchJoinPreview(previous: previous, next: next, join: value)
                                        .frame(maxWidth: 134)
                                }
                            }
                            .accessibilityIdentifier("stitch-join-\(index + 1)")
                        }
                    } header: {
                        Text("Joins")
                    } footer: {
                        if crops == nil {
                            Text(pairs.allSatisfy { join($0).confirmed }
                                 ? StitchFailure.invalidCrop.localizedDescription
                                 : "Open each marked join and adjust where the screenshots meet, or choose Edge to edge.")
                        }
                    }
                }
            }
            .navigationTitle("Review stitch")
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working) }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !photos.isEmpty {
                        Button(editMode.isEditing ? "Done" : "Edit") {
                            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        }
                        .disabled(working)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if photos.count >= 2 {
                    HStack {
                        Button("Auto-sort", systemImage: "arrow.up.arrow.down") {
                            let available = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
                            let availableIndices = selectionOrder.indices.filter { available[selectionOrder[$0]] != nil }
                            let order = analysis?.proposedOrder(in: availableIndices) ?? availableIndices
                            photos = order.compactMap { available[selectionOrder[$0]] }
                            editMode = .inactive
                        }
                        .buttonStyle(.bordered)
                        Button("Stitch & translate", systemImage: "translate") { working = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(crops == nil)
                            .accessibilityIdentifier("submit-stitch")
                    }
                    .disabled(working)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(.bar)
                }
            }
            .overlay {
                if working { ProgressView("Stitching screenshots…").padding().glassEffect(in: .rect(cornerRadius: 16)) }
            }
            .alert("Stitch screenshots", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(working)
        .task { await load() }
        .task(id: working) {
            guard working, let crops else { return }
            defer { working = false }
            do {
                let page = try await StitchRaster.assemble(photos, crops: crops, in: directory)
                defer { try? FileManager.default.removeItem(at: page.directory) }
                try Task.checkCancellation()
                try model.importStitch(page)
                dismiss()
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear { try? FileManager.default.removeItem(at: directory) }
    }

    private func load() async {
        defer { loading = false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var prepared: [StitchPhoto] = []
            #if DEBUG
            if request.useFixture {
                prepared = try await PreviewEngine.stitchPhotos(in: directory)
            }
            #endif
            for selection in request.selection {
                try Task.checkCancellation()
                guard let file = try await selection.loadTransferable(type: StitchSelectionImage.self) else {
                    throw ImageImportError.invalid
                }
                defer { try? FileManager.default.removeItem(at: file.url) }
                prepared.append(try await StitchRaster.prepare(file.url, in: directory))
            }
            let analysis = try await StitchRaster.analyze(prepared)
            try Task.checkCancellation()
            selectionOrder = prepared.map(\.id)
            self.analysis = analysis
            for (index, first) in prepared.enumerated() {
                for (offset, second) in prepared.enumerated() where first.id != second.id {
                    guard let match = analysis.match(from: index, to: offset) else { continue }
                    let end = Double(match.previousEnd) / Double(first.signature.rows)
                    let start = Double(match.nextStart) / Double(second.signature.rows)
                    let refined = first.alignment.refinedNextEdge(near: end, in: second.alignment, near: start, radius: 16)
                    suggested[Pair(previous: first.id, next: second.id)] = StitchJoin(previousEnd: end, nextStart: refined,
                                                                                     confirmed: match.isReliable)
                }
            }
            photos = prepared
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    private func thumbnail(_ photo: StitchPhoto) -> some View {
        Group {
            if let image = UIImage(contentsOfFile: photo.preview.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo")
            }
        }
        .frame(width: 40, height: 56)
        .clipShape(.rect(cornerRadius: 5))
        .accessibilityHidden(true)
    }
}

private struct StitchJoinEditor: View {
    let index: Int
    let previous: StitchPhoto
    let next: StitchPhoto
    @Binding var join: StitchJoin
    let suggested: StitchJoin?

    var body: some View {
        List {
            Section("Join preview") {
                StitchJoinPreview(previous: previous, next: next, join: join).frame(maxWidth: .infinity)
            }
            Section {
                VStack(alignment: .leading) {
                    Text("End of screenshot \(index + 1)")
                    Slider(value: Binding(get: { join.previousEnd }, set: {
                        join = StitchJoin(previousEnd: $0, nextStart: join.nextStart, confirmed: false)
                    }), in: (1 / Double(previous.height))...1, step: 1 / Double(previous.height))
                    .accessibilityLabel("End of screenshot \(index + 1)")
                }
                VStack(alignment: .leading) {
                    Text("Start of screenshot \(index + 2)")
                    Slider(value: Binding(get: { join.nextStart }, set: {
                        join = StitchJoin(previousEnd: join.previousEnd, nextStart: $0, confirmed: false)
                    }), in: 0...(1 - 1 / Double(next.height)), step: 1 / Double(next.height))
                    .accessibilityLabel("Start of screenshot \(index + 2)")
                }
                Button("Use this join") {
                    join = StitchJoin(previousEnd: join.previousEnd, nextStart: join.nextStart, confirmed: true)
                }
                .accessibilityIdentifier("confirm-stitch-join")
                Button("Edge to edge") { join = .edgeToEdge }
                if let suggested { Button("Restore suggested overlap") { join = suggested } }
            } footer: {
                Text("Move the two edges until the preview shows each row once. Confirm this join to keep the crop.")
            }
        }
        .navigationTitle("Join \(index + 1) → \(index + 2)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StitchJoinPreview: View {
    let previous: StitchPhoto
    let next: StitchPhoto
    let join: StitchJoin

    var body: some View {
        VStack(spacing: 0) {
            strip(previous.preview, edge: join.previousEnd, ending: true)
            Rectangle().fill(.orange).frame(height: 1)
            strip(next.preview, edge: join.nextStart, ending: false)
        }
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityHidden(true)
    }

    private func strip(_ url: URL, edge: Double, ending: Bool) -> some View {
        Group {
            if let image = UIImage(contentsOfFile: url.path)?.cgImage {
                let position = min(image.height, max(0, Int((Double(image.height) * edge).rounded())))
                let extent = max(24, image.width * 4 / 15)
                let start = ending ? max(0, min(position - 1, position - extent)) : min(image.height - 1, position)
                let end = ending ? max(1, position) : min(image.height, start + extent)
                if let crop = image.cropping(to: CGRect(x: 0, y: start, width: image.width, height: max(1, end - start))) {
                    Image(uiImage: UIImage(cgImage: crop)).resizable().scaledToFit()
                }
            }
        }
    }
}
