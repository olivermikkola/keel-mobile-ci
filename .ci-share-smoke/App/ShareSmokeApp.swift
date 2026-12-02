import SwiftUI
import UIKit

@main
struct ShareSmokeApp: App {
    var body: some Scene {
        WindowGroup { ShareHost() }
    }
}

private struct ShareHost: View {
    @State private var shareURL: URL?

    var body: some View {
        Button("Share test CSV") {
            let filename = ProcessInfo.processInfo.environment["SHARE_SMOKE_FILENAME"] ?? "sales.csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            do {
                try Data("category,amount\nTravel,12\nFood,7\nTravel,5\nFood,8\n".utf8).write(to: url)
                shareURL = url
            } catch {
                assertionFailure(error.localizedDescription)
            }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ShareSheet(url: shareURL) }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    var url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
