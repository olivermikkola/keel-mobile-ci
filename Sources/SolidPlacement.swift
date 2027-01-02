import ARKit
import AVFoundation
import Euclid
import SwiftUI

/// A temporary, on-device view. The camera starts only on an explicit tap.
struct SolidPlacement: View {
    let mesh: Mesh
    @EnvironmentObject private var chat: LocalChat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var allowed = false
    @State private var hint = "Move slowly, then tap a detected table or floor."
    static var supported: Bool { ARWorldTrackingConfiguration.isSupported }

    var body: some View {
        ZStack {
            SwiftUI.Color.black.ignoresSafeArea()
            if allowed && phase == .active {
                SurfacePlacement(mesh: mesh, hint: $hint).ignoresSafeArea()
            }
            VStack {
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                }
                Spacer()
                Text(AppText.local(hint)).padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }.padding()
        }
        .preferredColorScheme(.dark)
        .task {
            guard Self.supported else {
                hint = "Viewing models in your space requires AR support on this device."
                return
            }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else {
                hint = "Allow camera access in Settings to preview this model in your space."
                return
            }
            await chat.unloadModelsNow()
            allowed = true
        }
    }
}

/// Keep the surface hit in metres and the geometry in millimetres.
/// The child origin is the centre of the base even for off-centre parts.
final class SolidPlacementNode {
    private let anchor = SCNNode()

    init(mesh: Mesh) {
        let geometry = SCNGeometry(triangles: mesh)
        let material = SCNMaterial()
        material.diffuse.contents = UIColor.systemTeal
        geometry.materials = [material]
        let part = SCNNode(geometry: geometry)
        let c = mesh.bounds.center
        part.simdPosition = SIMD3<Float>(-Float(c.x), -Float(mesh.bounds.min.y), -Float(c.z))
        anchor.simdScale = SIMD3<Float>(repeating: 0.001)
        anchor.addChildNode(part)
    }

    func place(at hit: SIMD3<Float>, in scene: SCNScene) {
        anchor.simdPosition = hit
        if anchor.parent !== scene.rootNode { scene.rootNode.addChildNode(anchor) }
    }
}

private struct SurfacePlacement: UIViewRepresentable {
    let mesh: Mesh
    @Binding var hint: String

    final class Coordinator: NSObject, ARSessionDelegate {
        let model: SolidPlacementNode
        let hint: Binding<String>
        init(mesh: Mesh, hint: Binding<String>) {
            self.hint = hint
            model = SolidPlacementNode(mesh: mesh)
        }

        @MainActor @objc func place(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? ARSCNView,
                  let query = view.raycastQuery(from: gesture.location(in: view),
                                                allowing: .existingPlaneGeometry, alignment: .horizontal),
                  let hit = view.session.raycast(query).first else {
                hint.wrappedValue = "No surface detected yet. Move the camera across a flat area and tap again."
                return
            }
            let p = hit.worldTransform.columns.3
            model.place(at: SIMD3<Float>(p.x, p.y, p.z), in: view.scene)
            hint.wrappedValue = "Actual size · Tap to reposition. Confirm critical measurements by hand."
        }

        func session(_ session: ARSession, didFailWithError error: Error) {
            DispatchQueue.main.async { self.hint.wrappedValue = "Tracking stopped. Close the preview and try again." }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(mesh: mesh, hint: $hint) }
    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.autoenablesDefaultLighting = true
        view.session.delegate = context.coordinator
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.place(_:))))
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        view.session.run(configuration)
        return view
    }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
    static func dismantleUIView(_ uiView: ARSCNView, coordinator: Coordinator) {
        uiView.session.delegate = nil
        uiView.session.pause()
    }
}
