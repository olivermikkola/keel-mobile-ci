import AVFoundation
import SwiftUI
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import RoomPlan
#endif
import simd

extension RoomMeasurements.Element {
    // Use the same input conversion on device and in simulator tests.
    static func scan(kind: String, dimensions: SIMD3<Float>, transform: simd_float4x4,
                     confidence: String) -> Self {
        let p = transform.columns.3, axis = transform.columns.0
        return .init(kind: kind, width: Double(dimensions.x), height: Double(dimensions.y), depth: Double(dimensions.z),
                     x: Double(p.x), y: Double(p.y), z: Double(p.z),
                     angle: atan2(Double(axis.z), Double(axis.x)) * 180 / .pi, confidence: confidence)
    }

    var previewDesign: SolidDesign? {
        guard !["wall", "door", "window", "opening"].contains(kind) else { return nil }
        return SolidDesign.measuredBox(width: width, height: height, depth: depth)
    }
}

struct RoomScanView: View {
    let attach: (Attachment) -> Void
    @EnvironmentObject private var chat: LocalChat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var measuredDraft: SolidDraft?
    @State private var showingPlan = false
    @State private var measurements: RoomMeasurements?
    @State private var ready = false
    @State private var finishing = false
    @State private var failure: String?
    @State private var session = UUID()

    static var supported: Bool {
        #if canImport(RoomPlan) && !targetEnvironment(simulator)
        RoomCaptureSession.isSupported
        #elseif DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--room-review-fixture")
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if let measurements {
                    review(measurements)
                } else if let failure {
                    ContentUnavailableView("Room scan stopped", systemImage: "viewfinder", description: Text(AppText.local(failure)))
                } else if ready {
                    capture
                } else {
                    ProgressView("Preparing room scan…")
                }
            }
            .navigationTitle(measurements == nil ? "Scan room" : "Room measurements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { session = UUID(); dismiss() } }
            }
        }
        .sheet(isPresented: $showingPlan) {
            if let measurements { RoomPlanPreview(room: measurements) }
        }
        .sheet(item: $measuredDraft) { draft in
            SolidDesignView(draft: draft)
        }
        .task {
            #if DEBUG && targetEnvironment(simulator)
            if Self.supported {
                measurements = try? RoomMeasurements(elements: [
                    .init(kind: "wall", width: 4, height: 2.5, depth: 0, x: 2, y: 1.25, z: 0, angle: 0, confidence: "high"),
                    .init(kind: "wall", width: 3, height: 2.5, depth: 0, x: 0, y: 1.25, z: 1.5, angle: 90, confidence: "high"),
                    .init(kind: "table", width: 1.5, height: 0.8, depth: 0.8, x: 2, y: 0.4, z: 1.2, angle: 30, confidence: "medium")
                ])
                return
            }
            #endif
            guard Self.supported, await AVCaptureDevice.requestAccess(for: .video) else {
                failure = "Room scanning needs LiDAR and camera access. Check camera access in Settings."
                return
            }
            await chat.unloadModelsNow()
            ready = true
        }
        .onChange(of: phase) { _, value in
            if value == .background && measurements == nil {
                session = UUID()
                failure = "The camera stopped when Keel left the foreground. Start a new scan."
            }
        }
    }

    @ViewBuilder private var capture: some View {
        #if canImport(RoomPlan) && !targetEnvironment(simulator)
        RoomScanner(finishing: finishing) { [session] result in
            guard session == self.session else { return }
            switch result {
            case .success(let room): measurements = room
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button(finishing ? "Processing…" : "Review measurements") { finishing = true }
                .buttonStyle(.borderedProminent).disabled(finishing).padding()
        }
        .task(id: finishing) {
            let atFinish = finishing
            try? await Task.sleep(for: .seconds(atFinish ? 45 : 300))
            if !Task.isCancelled && measurements == nil {
                session = UUID()
                failure = "The scan timed out. Try a smaller area."
            }
        }
        #else
        Text("Room scanning needs a supported LiDAR device.")
        #endif
    }

    private func review(_ room: RoomMeasurements) -> some View {
        VStack(spacing: 0) {
            List {
                Section {
                    RoomFootprint(room: room).frame(height: 200)
                    Button { showingPlan = true } label: {
                        Label("Open interactive floor plan", systemImage: "square.grid.2x2")
                    }.buttonStyle(.borderless)
                    Text("Estimated dimensions in metres. Check important distances by hand.")
                    Text("Only the measurements, positions, orientations and categories will be attached as a CSV. Camera images stay out of chat.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Width × height × depth") {
                    ForEach(room.elements.indices, id: \.self) { i in
                        let e = room.elements[i]
                        VStack(alignment: .leading) {
                            Text(AppText.local(e.kind.capitalized))
                            Text(String(format: "%.2f × %.2f × %.2f m", e.width, e.height, e.depth))
                                .font(.subheadline.monospacedDigit())
                            Text("Classification confidence · \(e.confidence)").font(.caption).foregroundStyle(.secondary)
                            if let model = e.previewDesign {
                                Button {
                                    measuredDraft = SolidDraft(title: e.kind.capitalized + " · Approximate box", design: model)
                                } label: {
                                    Label("Preview size in 3D", systemImage: "cube")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("roomObject-\(i)")
                                Text("A box using the estimated outer dimensions. Check the fit by hand.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Attach measurements") { attach(room.attachment()); dismiss() }
                .buttonStyle(.borderedProminent).padding().accessibilityIdentifier("attachRoom")
        }
    }
}

struct RoomPlanPreview: View {
    let room: RoomMeasurements
    var body: some View {
        WebPreviewView(title: "Floor plan", document: WebPreview.document(html: room.planHTML, path: "plan.html") { _ in nil })
    }
}

private struct RoomFootprint: View {
    let room: RoomMeasurements
    var body: some View {
        Canvas { context, size in
            let points = room.elements.flatMap(\.footprint)
            guard let x0 = points.map(\.x).min(), let x1 = points.map(\.x).max(),
                  let z0 = points.map(\.z).min(), let z1 = points.map(\.z).max() else { return }
            let scale = min((Double(size.width) - 16) / max(0.1, x1 - x0), (Double(size.height) - 16) / max(0.1, z1 - z0))
            for element in room.elements {
                let outline = element.footprint.map {
                    CGPoint(x: Double(size.width)/2 + ($0.x - (x0 + x1)/2) * scale,
                            y: Double(size.height)/2 + ($0.z - (z0 + z1)/2) * scale)
                }
                var path = Path()
                path.addLines(outline)
                path.closeSubpath()
                context.fill(path, with: .color(KeelStyle.accent.opacity(0.18)))
                context.stroke(path, with: .color(element.kind == "wall" ? .primary : KeelStyle.accent),
                               lineWidth: element.kind == "wall" ? 4 : 2)
            }
        }.accessibilityLabel("Top-down room estimate")
    }
}

#if canImport(RoomPlan) && !targetEnvironment(simulator)
private struct RoomScanner: UIViewRepresentable {
    let finishing: Bool
    let completed: (Result<RoomMeasurements, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }
    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.delegate = context.coordinator
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {
        if finishing && !context.coordinator.stopped {
            context.coordinator.stopped = true
            view.captureSession.stop()
        }
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: Coordinator) {
        view.delegate = nil
        if !coordinator.stopped { view.captureSession.stop() }
    }

    @objc(KeelRoomCaptureCoordinator)
    final class Coordinator: NSObject, RoomCaptureViewDelegate {
        let completed: (Result<RoomMeasurements, Error>) -> Void
        var stopped = false
        init(completed: @escaping (Result<RoomMeasurements, Error>) -> Void) { self.completed = completed }

        // The delegate owns a live SwiftUI callback. Do not persist a scan or
        // restore it to a different chat through RoomPlan's NSCoding interface.
        required init?(coder: NSCoder) { return nil }
        func encode(with coder: NSCoder) {}

        func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
            if let error {
                DispatchQueue.main.async { self.completed(.failure(error)) }
                return false
            }
            return true
        }

        func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
            let result = Result<RoomMeasurements, Error> {
                if let error { throw error }
                func element(_ kind: String, _ d: SIMD3<Float>, _ t: simd_float4x4,
                             _ confidence: CapturedRoom.Confidence) -> RoomMeasurements.Element {
                    let name: String
                    switch confidence {
                    case .high: name = "high"
                    case .medium: name = "medium"
                    case .low: name = "low"
                    @unknown default: name = "unknown"
                    }
                    return .scan(kind: kind, dimensions: d, transform: t, confidence: name)
                }
                var elements: [RoomMeasurements.Element] = []
                for (kind, list) in [("wall", processedResult.walls), ("door", processedResult.doors),
                                     ("window", processedResult.windows), ("opening", processedResult.openings)] {
                    for surface in list { elements.append(element(kind, surface.dimensions, surface.transform, surface.confidence)) }
                }
                for object in processedResult.objects {
                    let category = String(describing: object.category).filter(\.isLetter)
                    let trimmed = String((category.isEmpty ? "object" : category).prefix(48))
                    elements.append(element(trimmed, object.dimensions, object.transform, object.confidence))
                }
                let valid = Array(elements.filter(\.valid).prefix(256))
                return try RoomMeasurements(elements: valid)
            }
            DispatchQueue.main.async { self.completed(result) }
        }
    }
}
#endif
