import Foundation

/// Names for the choices in a file's one export button, so that it says what
/// comes out. Before, a preview could only make a PDF, and a saved page had two
/// share buttons that looked the same (iPhone, 2026-12-26).
public enum FileExport {
    /// The choice that sends the file itself, named by what it is.
    public static func fileLabel(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "html", "htm": return "Web page (.\(ext))"
        case "csv": return "Table (.csv)"
        case "md", "markdown": return "Document (.\(ext))"
        case "": return "File"
        default: return "File (.\(ext))"
        }
    }

    /// Code for a page or a script, text for the rest.
    public static func copyLabel(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["html", "htm", "css", "js", "json", "svg", "xml", "swift", "py", "sh"].contains(ext) ? "Copy the code" : "Copy the text"
    }
}
