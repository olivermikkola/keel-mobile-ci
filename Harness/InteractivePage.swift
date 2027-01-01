import Foundation

/// Bundles are picked from the fully inlined document, including local scripts.
/// No model-provided filenames, module imports or remote dependencies.
enum InteractivePage: String, CaseIterable {
    case plot = "InteractivePlot", diagram = "InteractiveDiagram"
    case physics = "InteractivePhysics", scene = "InteractiveScene"

    private var markers: [String] {
        switch self {
        case .plot: return ["<keel-chart", "Keel.chart", "Keel.plot", "new Chart", "Chart."]
        case .diagram: return ["<keel-flow", "Keel.diagram"]
        case .physics: return ["Keel.physics", "Matter."]
        case .scene: return ["Keel.scene", "THREE.", "OrbitControls"]
        }
    }

    static func libraries(in document: String) -> [Self] {
        allCases.filter { $0.markers.contains(where: document.contains) }
    }

    /// Keep a simple first creation away from the headless JS runner. Follow-ups,
    /// data sources, attachments and multi-tool work keep the normal catalog.
    static func firstDraft(query: String, advice: String, tools: [String]) -> String? {
        let words = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard !advice.isEmpty, !WebAddress.containsAddress(in: [query]),
              !words.isDisjoint(with: ["build", "create", "draw", "make", "plot", "render", "generate"]),
              words.isDisjoint(with: ["search", "find", "read", "research", "fetch", "look", "current", "latest",
                                      "file", "files", "csv", "pdf", "website", "github", "weather", "calendar",
                                      "contacts", "image", "photo", "video", "remember", "recall", "send", "then",
                                      "today", "live", "online", "download", "retrieve", "web", "data", "explain"]),
              let create = tools.first(where: { AgentPrompt.toolName($0) == "create_file" }) else { return nil }
        return AgentPrompt.toolBlock([create]) + "\n\nYou are Keel, running locally on this iPhone. Call create_file once with path and new_text to propose the complete file. Use only a filename without slashes. Wait for the result. Describe the draft briefly if successful. Never claim it was saved." + advice
    }

    static func guidance(for query: String) -> String {
        let words = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let lower = query.lowercased()
        guard !["3d print", "3d design", "phone stand"].contains(where: lower.contains),
              words.isDisjoint(with: ["cad", "stl", "parametric"]),
              !words.isDisjoint(with: ["make", "draw", "create", "build", "show", "animate", "interactive",
                                       "render", "generate", "visualize", "visualise", "html", "webpage", "simulate"])
                || lower.hasPrefix("plot ") || lower.hasPrefix("graph ") else { return "" }
        var tips: [String] = []
        if !words.isDisjoint(with: ["chart", "charts", "graph", "plot", "dashboard", "visualize", "visualise"]) {
            if words.contains("chart") && !words.contains("dashboard") && !words.contains("plot") {
                tips.append("Use this complete HTML template for a bar chart with a working slider per value. Replace labels and numbers only: <meta name='viewport' content='width=device-width'><keel-chart labels='A,B,C' values='2,4,8'></keel-chart>. No scripts needed.")
            } else {
                tips.append("Chart.js is built in. Keel.chart(canvas,labels,values,'bar') or Keel.plot(canvas,x=>Math.sin(x),-6,6).")
            }
        }
        if !words.isDisjoint(with: ["diagram", "flowchart", "mindmap", "workflow"]) {
            if words.isDisjoint(with: ["plot", "graph", "branch", "branches", "loop", "mindmap", "feedback", "decision"]) {
                tips.append("For ordered steps use this complete HTML template. Replace the comma-separated steps: <meta name='viewport' content='width=device-width'><keel-flow steps='Start,Middle,End'></keel-flow>. No scripts needed.")
            } else {
                tips.append("Keel.diagram(div,[['Start','End']]) draws directed connections.")
            }
        }
        if !words.isDisjoint(with: ["physics", "bouncing", "gravity", "pendulum", "simulation"]) {
            tips.append("Keel.physics(canvas,(world,M)=>{M.Composite.add(world,M.Bodies.circle(80,40,15))}) runs Matter.js.")
        }
        if !words.isDisjoint(with: ["3d", "threejs", "webgl", "cube"]) || lower.contains("three.js") {
            tips.append("THREE and OrbitControls are built in. Keel.scene(canvas,mesh) frames a THREE object with lights and touch rotation.")
        }
        guard !tips.isEmpty else { return "" }
        return " For interactive creations use create_file for one mobile .html page. If scripting, use inline JS after the elements. Pass DOM elements. No imports, CDN or network. " + tips.joined(separator: " ")
    }
}
