import SwiftUI
import UIKit
import WebKit
#if canImport(KeelHarness)
import KeelHarness
#endif

@MainActor
final class WebPreviewController: ObservableObject {
    weak var webView: WKWebView?
    private var exported: URL?
    private var exporting = false

    /// The page as a PDF file, or nil when it could not be made.
    func exportPDF(title: String) -> URL? {
        guard let webView, !exporting else { return nil }
        exporting = true
        defer { exporting = false }
        // Render via UIPrintPageRenderer (pure UIKit) rather than WKWebView.createPDF,
        // whose Swift overlay links libswiftWebKit.dylib (missing in iOS 18 simulator runtimes).
        let pageSize = CGSize(width: 612, height: 792)
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let printableRect = pageRect.insetBy(dx: 24, dy: 24)
        let renderer = UIPrintPageRenderer()
        renderer.setValue(NSValue(cgRect: pageRect), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: printableRect), forKey: "printableRect")
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))

        let pageCount = renderer.numberOfPages
        var data = Data()
        if pageCount > 0 {
            data = UIGraphicsPDFRenderer(bounds: pageRect).pdfData { context in
                for index in 0..<pageCount {
                    context.beginPage()
                    renderer.drawPage(at: index, in: context.pdfContextBounds)
                }
            }
        }
        if data.isEmpty {
            let bounds = webView.bounds.width > 0 && webView.bounds.height > 0 ? webView.bounds : pageRect
            data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
                context.beginPage()
                webView.drawHierarchy(in: bounds, afterScreenUpdates: false)
            }
        }
        guard !data.isEmpty else { return nil }
        return write(data, name: FileView.pdfFileName(for: title))
    }

    /// A copy in a temporary folder under the file's own name, for the share sheet.
    func write(_ data: Data, name: String) -> URL? {
        cleanup()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent((name as NSString).lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch { return nil }
        exported = url
        return url
    }

    func cleanup() {
        if let exported {
            try? FileManager.default.removeItem(at: exported.deletingLastPathComponent())
            self.exported = nil
        }
    }
}

/// The one export button of a file: it asks what should come out.
struct FileExportMenu: View {
    let name: String
    /// The file as written. Nil offers only the PDF.
    let source: String?
    /// False when the file has no page to print.
    var offersPDF = true
    @ObservedObject var controller: WebPreviewController
    @State private var shared: SharedFile?
    @State private var copied = false
    @State private var failed = false

    private struct SharedFile: Identifiable { let id = UUID(); let url: URL }

    var body: some View {
        Menu {
            if let source {
                Button { share(controller.write(Data(source.utf8), name: name)) } label: {
                    Label(AppText.local(FileExport.fileLabel(for: name)), systemImage: "doc")
                }
                Button {
                    UIPasteboard.general.string = source
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                } label: {
                    Label(AppText.local(FileExport.copyLabel(for: name)), systemImage: "doc.on.doc")
                }
            }
            if offersPDF {
                Button { share(controller.exportPDF(title: name)) } label: {
                    Label("PDF to print or read", systemImage: "printer")
                }
            }
        } label: {
            Label(copied ? "Copied" : "Export", systemImage: copied ? "checkmark" : "square.and.arrow.up")
        }
        .accessibilityIdentifier("exportFile")
        .sheet(item: $shared) { FileShareSheet(url: $0.url) }
        .alert("Couldn't make the file", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func share(_ url: URL?) {
        if let url { shared = SharedFile(url: url) } else { failed = true }
    }
}

// Shows a workspace page (WebPreview.document) on the phone. The page runs its
// own scripts, but cannot load anything from the network (its CSP), keep data
// (non-persistent store), open windows, or navigate away.
struct WebPreviewView: View {
    let title: String
    let document: String
    /// The file as the user would send it; `document` is the sealed preview of it.
    var source: String? = nil
    @StateObject private var controller = WebPreviewController()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WebPreviewPage(document: document, controller: controller)
                .ignoresSafeArea(edges: .bottom)
                .accessibilityIdentifier("webPreview")
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        FileExportMenu(name: title, source: source, controller: controller)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { controller.cleanup(); dismiss() }
                    }
                }
                .onDisappear { controller.cleanup() }
        }
    }
}

struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct WebPreviewPage: UIViewRepresentable {
    let document: String
    let controller: WebPreviewController

    func makeCoordinator() -> Coordinator { Coordinator(document: document) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.dataDetectorTypes = []
        for library in InteractivePage.libraries(in: document) {
            guard let url = Bundle.main.url(forResource: library.rawValue, withExtension: "txt"),
                  let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
            configuration.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsLinkPreview = false
        controller.webView = view
        view.loadHTMLString(document, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        controller.webView = view
        context.coordinator.document = document
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.configuration.userContentController.removeAllUserScripts()
        view.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var document: String
        private var reloadAttempts = 0

        init(document: String) {
            self.document = document
        }

        // The page itself and links within it (about:blank#section) stay; every
        // other navigation, including links to websites, is cancelled.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(navigationAction.request.url?.scheme == "about" ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if reloadAttempts < 1 {
                reloadAttempts += 1
                webView.loadHTMLString(document, baseURL: nil)
            } else {
                let fallback = "<!doctype html><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
                    + "<body style=\"font-family:-apple-system,sans-serif;padding:24px;color:#888\">"
                    + "<p>This preview stopped because your device ran low on memory. Close and reopen it to try again.</p></body>"
                webView.loadHTMLString(fallback, baseURL: nil)
            }
        }
    }
}
