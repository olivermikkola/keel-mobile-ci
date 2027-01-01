import Euclid
import SwiftUI
import UniformTypeIdentifiers

extension TaskFileEdit {
    var isLocalDesign: Bool {
        proposal.snapshot.isLocalFiles && decision != .discarded &&
            (proposal.kind == .create || proposal.kind == .replace) &&
            proposal.path.lowercased().hasSuffix(".cad.json")
    }
    var solidPreview: SolidDraft? {
        guard isLocalDesign, let design = try? SolidDesign.parse(proposal.after) else { return nil }
        return SolidDraft(title: (proposal.path as NSString).lastPathComponent, design: design)
    }
}

struct SolidDraft: Identifiable {
    let id = UUID()
    let title: String
    let design: SolidDesign
    static let example = SolidDraft(title: "Plate", design: try! SolidDesign.parse(SolidDesign.example))
}

private struct SolidExport: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct SolidDesignView: View {
    let draft: SolidDraft
    let saveCopy: ((SolidDesign) throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var design: SolidDesign
    @State private var rendered: SolidDesign?
    @State private var revision = 0
    @State private var output: SolidDesign.Output?
    @State private var buildError: String?
    @State private var actionError: String?
    @State private var placing = false
    @State private var exporting = false
    @State private var exportJSON = false
    @State private var saved: SolidDesign?

    init(draft: SolidDraft, saveCopy: ((SolidDesign) throws -> Void)? = nil) {
        self.draft = draft
        self.saveCopy = saveCopy
        _design = State(initialValue: draft.design)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let output {
                    SolidViewport(raster: output.raster, revision: revision)
                        .opacity(buildError == nil ? 1 : 0.3)
                        .accessibilityLabel("3D model. Drag to rotate and pinch to zoom.")
                    let size = output.mesh.bounds.size
                    if let buildError {
                        Text("Showing the previous model. \(AppText.local(buildError))").foregroundStyle(.secondary)
                    } else if rendered != design {
                        Text("Updating…").foregroundStyle(.secondary)
                    } else {
                        Text(String(format: "%.1f × %.1f × %.1f mm", size.x, size.y, size.z))
                            .monospacedDigit().accessibilityIdentifier("solidDimensions")
                    }
                    Text("Drag to rotate · Pinch to zoom").font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                } else if let buildError {
                    Text(AppText.local(buildError)).foregroundStyle(.secondary).padding().frame(maxHeight: .infinity)
                } else {
                    ProgressView("Building model…").frame(maxHeight: .infinity)
                }
                Form {
                    Section {
                        ForEach(design.parts.indices, id: \.self) { i in
                            partControls(i)
                        }
                        if design.parts.count < 16 {
                            Menu("Add a part") {
                                ForEach([SolidDesign.Shape.box, .cylinder, .sphere], id: \.rawValue) { shape in
                                    Button(AppText.local(shape.title)) { add(shape, cut: false) }
                                    Button("Cut: \(AppText.local(shape.title))") { add(shape, cut: true) }
                                }
                            }
                        }
                    } header: { Text("Dimensions in millimetres") }
                    if let actionError { Text(AppText.local(actionError)).foregroundStyle(.orange) }
                    if let saveCopy {
                        Button(saved == design ? "Copy saved to Library" : "Save a copy in the current chat") {
                            do { try saveCopy(design); saved = design; actionError = nil }
                            catch { actionError = error.localizedDescription }
                        }.disabled(rendered != design || saved == design)
                    }
                }
                .frame(maxHeight: 290)
            }
            .navigationTitle(draft.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if SolidPlacement.supported {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { placing = true } label: { Label("View in your space", systemImage: "arkit") }
                            .disabled(rendered != design)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Export STL") { exportJSON = false; exporting = true }
                        Button("Export editable design") { exportJSON = true; exporting = true }
                        Button("Reset dimensions") { design = draft.design }
                    } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(rendered != design).accessibilityIdentifier("solidExport")
                }
            }
            .fullScreenCover(isPresented: $placing) {
                if let output { SolidPlacement(mesh: output.mesh) }
            }
            .fileExporter(isPresented: $exporting, document: exportDocument,
                          contentType: exportJSON ? .json : (UTType(filenameExtension: "stl") ?? .data),
                          defaultFilename: exportJSON ? "Design.cad.json" : "Design.stl") { result in
                if case .failure(let error) = result { actionError = error.localizedDescription }
            }
            .task(id: design) { await rebuild(design) }
        }
    }

    private var exportDocument: SolidExport? {
        guard let output, rendered == design else { return nil }
        if exportJSON, let text = try? design.json() { return SolidExport(Data(text.utf8)) }
        return SolidExport(output.stl)
    }

    @MainActor private func rebuild(_ input: SolidDesign) async {
        buildError = nil
        rendered = nil
        do {
            try await Task.sleep(for: .milliseconds(150))
            let job = Task.detached(priority: .userInitiated) { try input.build() }
            let value = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled, input == design else { return }
            revision += 1
            output = value
            rendered = input
        } catch {
            if !Task.isCancelled { buildError = error.localizedDescription }
        }
    }

    private func add(_ shape: SolidDesign.Shape, cut: Bool) {
        let size: [Double] = shape == .box ? [20, 20, 20] : (shape == .sphere ? [10] : [5, 40])
        design.parts.append(.init(shape: shape, size: size, cut: cut))
    }

    private func partControls(_ i: Int) -> some View {
        let part = design.parts[i]
        return DisclosureGroup((part.cut == true ? String(localized: "Cut") + " · " : "") + AppText.local(part.shape.title) + " \(i + 1)") {
            ForEach(part.size.indices, id: \.self) { j in
                let value = component(i, j, \.size)
                dimension(part.labels[j], value, range: 0.1...5000)
                Slider(value: value, in: 0.1...sliderLimit(i, j), step: 0.1)
                    .accessibilityLabel(part.labels[j])
            }
            ForEach(0..<3, id: \.self) { j in
                dimension(["X", "Y", "Z"][j], vector(i, j, \.center), range: -10000...10000)
                dimension(AppText.local(["Pitch", "Yaw", "Roll"][j]) + " (°)", vector(i, j, \.rotation), range: -10000...10000)
            }
            if i > 0 { Button("Remove part", role: .destructive) { design.parts.remove(at: i) } }
        }
    }

    private func sliderLimit(_ i: Int, _ j: Int) -> Double {
        guard draft.design.parts.indices.contains(i), draft.design.parts[i].size.indices.contains(j) else { return 5000 }
        return min(5000, max(100, draft.design.parts[i].size[j] * 2, design.parts[i].size[j]))
    }

    private func dimension(_ label: String, _ value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(AppText.local(label))
            TextField(AppText.local(label), value: value, format: .number).multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
            Stepper(label, value: value, in: range, step: 1).labelsHidden()
        }
    }

    private func component(_ i: Int, _ j: Int, _ key: WritableKeyPath<SolidDesign.Part, [Double]>) -> Binding<Double> {
        Binding(get: {
            guard design.parts.indices.contains(i), design.parts[i].size.indices.contains(j) else { return 1 }
            return design.parts[i][keyPath: key][j]
        }, set: { value in
            guard design.parts.indices.contains(i), design.parts[i].size.indices.contains(j) else { return }
            design.parts[i][keyPath: key][j] = min(5000, max(0.1, value))
        })
    }

    private func vector(_ i: Int, _ j: Int, _ key: WritableKeyPath<SolidDesign.Part, [Double]?>) -> Binding<Double> {
        Binding(get: { design.parts.indices.contains(i) ? (design.parts[i][keyPath: key]?[j] ?? 0) : 0 },
                set: { value in
            guard design.parts.indices.contains(i) else { return }
            var values = design.parts[i][keyPath: key] ?? [0, 0, 0]
            values[j] = value
            design.parts[i][keyPath: key] = values
        })
    }
}

private struct SolidViewport: View {
    let raster: SolidRaster
    let revision: Int

    private struct Pose: Equatable {
        var yaw = 0.58, pitch = 0.64, zoom = 1.0
    }

    private struct Request {
        let raster: SolidRaster
        let pose: Pose
        let side: Int
    }

    @State private var pose = Pose()
    @State private var start: Pose?
    @State private var image: CGImage?
    @State private var pending: Request?
    @State private var rendering = false
    @State private var failed = false

    var body: some View {
        ZStack {
            if failed {
                Text("Preview too complex. Double-tap to reset the view or simplify the design.")
                    .multilineTextAlignment(.center).padding()
            } else if let image {
                Image(decorative: image, scale: 1)
                    .resizable().scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture().onChanged { value in
            let initial = start ?? pose
            start = initial
            pose.yaw = initial.yaw - Double(value.translation.width) / 110
            pose.pitch = initial.pitch + Double(value.translation.height) / 110
            draw(side: 280)
        }.onEnded { _ in start = nil; draw() })
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            let initial = start ?? pose
            start = initial
            pose.zoom = min(5, max(0.25, initial.zoom * Double(value.magnification)))
            draw(side: 280)
        }.onEnded { _ in start = nil; draw() })
        .onTapGesture(count: 2) { pose = Pose(); start = nil; draw() }
        .onChange(of: revision, initial: true) { _, _ in draw() }
        .onDisappear { pending = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(image == nil ? "solidLoading" : "solidRendered")
    }

    /// Keep a single render in flight and draw only the latest gesture next.
    @MainActor private func draw(side: Int = 800) {
        pending = Request(raster: raster, pose: pose, side: side)
        guard !rendering else { return }
        rendering = true
        Task { @MainActor in
            defer { rendering = false }
            while let next = pending {
                pending = nil
                let pixels = await Task.detached(priority: .userInitiated) {
                    next.raster.draw(side: next.side, yaw: next.pose.yaw, pitch: next.pose.pitch, zoom: next.pose.zoom)
                }.value
                guard let pixels, let provider = CGDataProvider(data: pixels.rgba as CFData) else {
                    failed = true
                    image = nil
                    continue
                }
                image = CGImage(width: pixels.side, height: pixels.side, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: pixels.side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                failed = image == nil
            }
        }
    }
}
