import Foundation

/// Result of planning which tool schemas go directly into the system prompt vs
/// stay deferred behind `load_tools` to keep prompts lean and KV-cache stable.
public struct ToolRoutingPlan: Equatable, Sendable {
    /// Full JSON tool schema lines placed in the system prompt's `<tools>` block.
    public let activeToolLines: [String]
    /// Full JSON tool schema lines held back by category (still authorized for this chat).
    public let deferredByGroup: [ToolCategory: [String]]
    /// Every tool line authorized for this chat (active + deferred, excluding `load_tools`).
    public let allAvailableToolLines: [String]
    /// Compact one-line summary of deferred tool groups for the system prompt, or nil if none deferred.
    public let deferredSummary: String?
    /// True when at least one tool was deferred behind `load_tools`.
    public var usesProgressiveDisclosure: Bool { !deferredByGroup.isEmpty }

    /// Names of tools currently deferred.
    public var deferredToolNames: [String] {
        deferredByGroup.values.flatMap { $0 }.map(AgentPrompt.toolName)
    }

    /// Looks up the schema line for any authorized tool in this chat.
    public func schemaLine(named name: String) -> String? {
        allAvailableToolLines.first { AgentPrompt.toolName($0) == name }
    }
}

/// Pins a chat's `ToolRoutingPlan` across turns so the system prompt prefix stays
/// byte-identical (preserving the KV prefix cache) and tools used earlier in the
/// chat are never evicted from the active prompt or GBNF grammar on follow-up turns.
public struct ToolRoutingSession: Sendable {
    public struct Key: Equatable, Sendable {
        public let taskID: UUID
        public let mode: ChatMode
        public let modelID: String
        public let contextSize: UInt32
        public let availableToolNames: [String]

        public init(taskID: UUID, mode: ChatMode, modelID: String, contextSize: UInt32, availableToolNames: [String]) {
            self.taskID = taskID
            self.mode = mode
            self.modelID = modelID
            self.contextSize = contextSize
            self.availableToolNames = availableToolNames
        }
    }

    private var pinnedKey: Key?
    private var pinnedPlan: ToolRoutingPlan?
    private var activatedTools: Set<String> = []

    public init() {}

    public mutating func reset() {
        pinnedKey = nil
        pinnedPlan = nil
        activatedTools.removeAll()
    }

    public mutating func recordActivated(_ names: [String]) {
        activatedTools.formUnion(names)
    }

    /// Returns a stable `ToolRoutingPlan` and the set of already-activated deferred tool names.
    /// When the chat, mode, model, context size, and authorized tool list are unchanged, the
    /// exact previous plan is reused so the KV cache stays hot and active tools are never dropped.
    public mutating func planForTurn(
        taskID: UUID,
        mode: ChatMode,
        modelID: String,
        contextSize: UInt32,
        availableToolLines: [String],
        query: String,
        budget: Int,
        hasFiles: Bool,
        hasLink: Bool,
        assistantToolTexts: [String],
        routeCandidates: [ToolRouteCandidate] = []
    ) -> (plan: ToolRoutingPlan, initialActivated: Set<String>) {
        let toolNames = availableToolLines.map(AgentPrompt.toolName)
        let key = Key(
            taskID: taskID,
            mode: mode,
            modelID: modelID,
            contextSize: contextSize,
            availableToolNames: toolNames
        )
        let previouslyUsed = ToolRouter.recentToolNames(fromAssistantToolTexts: assistantToolTexts, limit: 16)

        if let existingKey = pinnedKey, existingKey == key, let existingPlan = pinnedPlan {
            let activeNames = Set(existingPlan.activeToolLines.map(AgentPrompt.toolName))
            let authorized = Set(existingPlan.allAvailableToolLines.map(AgentPrompt.toolName))
            for name in previouslyUsed where authorized.contains(name) && !activeNames.contains(name) {
                activatedTools.insert(name)
            }
            activatedTools = activatedTools.intersection(authorized).subtracting(activeNames)
            return (existingPlan, activatedTools)
        }

        let warm = ToolRouter.recentToolNames(fromAssistantToolTexts: assistantToolTexts, limit: 6)
        let plan = ToolRouter.plan(
            availableToolLines: availableToolLines,
            initialQuery: query,
            mode: mode,
            budget: budget,
            hasFiles: hasFiles,
            hasLink: hasLink,
            recentToolNames: warm,
            routeCandidates: routeCandidates
        )
        let sameTask = pinnedKey?.taskID == taskID
        let activeNames = Set(plan.activeToolLines.map(AgentPrompt.toolName))
        let authorized = Set(plan.allAvailableToolLines.map(AgentPrompt.toolName))
        var carried = sameTask ? activatedTools : Set<String>()
        for name in previouslyUsed where authorized.contains(name) && !activeNames.contains(name) {
            carried.insert(name)
        }
        carried = carried.intersection(authorized).subtracting(activeNames)

        pinnedKey = key
        pinnedPlan = plan
        activatedTools = carried
        return (plan, carried)
    }
}

/// KV-cache-safe progressive tool router and date-context helper.
///
/// Why this works on a phone without busting KV cache:
/// - `plan(...)` runs ONCE at the start of a turn/chat to build a fixed system prompt.
/// - When total available tools fit within the model's comfortable budget, every tool
///   is active upfront with zero indirection.
/// - When tools exceed the budget (e.g., Apple's 4K model with 5-tool ceiling, or a chat
///   with Calendar + GitHub + MCP connectors enabled), only the most relevant tools +
///   `load_tools` go into the system prompt. Selection is `DynamicToolSelector`
///   (warm tools, follow-ups, keywords) plus chat-context score boosts — harness
///   plumbing, not a model-callable classifier tool.
/// - If the model needs a deferred group later in the chat, it calls `load_tools`.
///   The system prompt stays byte-identical (100% KV prefix cache preserved), the tool
///   response returns the requested schemas, and the runtime adds those tools to the
///   active grammar/Apple tool set for subsequent steps!
public enum ToolRouter {
    /// Recommended active tool schema cap by runtime and context window.
    /// - Apple on-device (4K context): 5 tools (matches Apple TN3193 guidance).
    /// - <= 8K context models: 10 tools (covers standard local workspace directly).
    /// - 16K–32K local models: 12 tools (covers workspace + 1–2 extensions directly,
    ///   and activates progressive disclosure once larger sets like Calendar + MCP are enabled).
    public static func activeBudget(contextSize: UInt32, isAppleSystemModel: Bool, isSmallModel: Bool = false) -> Int {
        if isAppleSystemModel { return 5 }
        if contextSize <= 8_192 { return 10 }
        return 12
    }

    /// Plans active vs deferred tool schemas for a chat.
    /// - Parameter recentToolNames: Tool names used in the last few turns (warm set).
    ///   Prefer `recentToolNames(fromAssistantToolTexts:)` so follow-up tools stay active
    ///   without mutating the system prompt mid-chat.
    public static func plan(
        availableToolLines: [String],
        initialQuery: String,
        mode: ChatMode,
        budget: Int,
        hasFiles: Bool = true,
        hasLink: Bool = false,
        recentToolNames: [String] = [],
        routeCandidates: [ToolRouteCandidate] = []
    ) -> ToolRoutingPlan {
        // Deduplicate while preserving catalog order.
        var seen = Set<String>()
        let unique = availableToolLines.filter { line in
            let name = AgentPrompt.toolName(line)
            return !name.isEmpty && seen.insert(name).inserted
        }
        let cap = max(2, budget)
        guard unique.count > cap else {
            return ToolRoutingPlan(
                activeToolLines: unique,
                deferredByGroup: [:],
                allAvailableToolLines: unique,
                deferredSummary: nil
            )
        }

        let slots = cap - 1 // Reserve 1 slot for `load_tools`.
        let catalog = routeCatalog(for: unique, extras: routeCandidates)
        var boosts: [String: Int] = [:]
        for line in unique {
            let name = AgentPrompt.toolName(line)
            boosts[name] = contextBoost(
                toolName: name,
                mode: mode,
                hasFiles: hasFiles,
                hasLink: hasLink
            )
        }

        let chosen = DynamicToolSelector.select(
            from: catalog,
            query: initialQuery,
            recentToolNames: recentToolNames,
            maxActiveTools: slots,
            scoreBoosts: boosts
        )
        let chosenSet = Set(chosen.map(\.name))
        // Keep chosen tools in their original stable catalog order so prompt prefixes are deterministic.
        let activeLines = unique.filter { chosenSet.contains(AgentPrompt.toolName($0)) } + [ToolRegistry.loadToolsSchemaLine]
        let deferredLines = unique.filter { !chosenSet.contains(AgentPrompt.toolName($0)) }

        var byGroup: [ToolCategory: [String]] = [:]
        for line in deferredLines {
            let category = ToolRegistry.category(for: AgentPrompt.toolName(line))
            byGroup[category, default: []].append(line)
        }

        let summary = buildDeferredSummary(byGroup)
        return ToolRoutingPlan(
            activeToolLines: activeLines,
            deferredByGroup: byGroup,
            allAvailableToolLines: unique,
            deferredSummary: summary
        )
    }

    /// Pulls the most recent tool names from assistant tool-call texts (markup left
    /// in chat history). Used as the warm set for the next turn's `plan`.
    public static func recentToolNames(fromAssistantToolTexts texts: [String], limit: Int = 2) -> [String] {
        var newestFirst: [String] = []
        var seen = Set<String>()
        for text in texts.reversed() {
            guard let parsed = try? ToolCallParser.parseAll(text) else { continue }
            for call in parsed.calls.reversed() where call.name != ToolRegistry.loadToolsName {
                guard seen.insert(call.name).inserted else { continue }
                newestFirst.append(call.name)
                if limit > 0 && newestFirst.count == limit {
                    return Array(newestFirst.reversed())
                }
            }
        }
        return Array(newestFirst.reversed())
    }

    /// Resolves a `load_tools` call without changing the system prompt.
    /// Returns the newly activated tool names and a concise schema payload for `<tool_response>`.
    public static func resolveLoadTools(
        arguments: [String: String],
        plan: ToolRoutingPlan,
        alreadyActive: Set<String>
    ) -> (newlyActivated: [String], responseText: String) {
        let allowedKeys: Set<String> = ["group", "names", "query"]
        guard Set(arguments.keys).isSubset(of: allowedKeys) else {
            return ([], "Invalid load_tools arguments. Pass group, names, or query.")
        }

        let groupArg = (arguments["group"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let namesArg = (arguments["names"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let queryArg = (arguments["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var matchedLines: [String] = []
        var seen = Set<String>()

        func add(_ line: String) {
            let name = AgentPrompt.toolName(line)
            guard !name.isEmpty, seen.insert(name).inserted else { return }
            matchedLines.append(line)
        }

        // 1. Match by explicit tool names (comma- or space-separated).
        if !namesArg.isEmpty {
            let requested = namesArg
                .components(separatedBy: CharacterSet(charactersIn: ", \n\t"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for rawName in requested {
                let resolved = ToolRegistry.commonAliases[rawName.lowercased()] ?? rawName
                if let line = plan.schemaLine(named: resolved) {
                    add(line)
                }
            }
        }

        // 2. Match by group name (or "all").
        if !groupArg.isEmpty {
            if groupArg == "all" {
                for category in ToolCategory.allCases {
                    for line in plan.deferredByGroup[category] ?? [] { add(line) }
                }
            } else if let category = matchCategory(groupArg) {
                for line in plan.deferredByGroup[category] ?? [] { add(line) }
                // Also include any already-active tools in that category if the model asked for the group.
                if matchedLines.isEmpty {
                    for line in plan.allAvailableToolLines where ToolRegistry.category(for: AgentPrompt.toolName(line)) == category {
                        add(line)
                    }
                }
            } else {
                // Allow matching a connector server slug like `group="notion"`.
                for line in plan.deferredByGroup[.connectors] ?? [] {
                    if AgentPrompt.toolName(line).hasPrefix("mcp_\(groupArg)_") { add(line) }
                }
            }
        }

        // 3. Match by free-text query across deferred tools.
        if !queryArg.isEmpty {
            let qTokens = tokenize(queryArg)
            for line in plan.allAvailableToolLines {
                let name = AgentPrompt.toolName(line)
                let haystack = (name + " " + line).lowercased()
                if haystack.contains(queryArg) || qTokens.contains(where: { haystack.contains($0) }) {
                    add(line)
                }
            }
        }

        // If nothing is specified, list only tools that still need loading.
        if groupArg.isEmpty && namesArg.isEmpty && queryArg.isEmpty {
            let groups = ToolCategory.allCases.compactMap { cat -> String? in
                let pending = (plan.deferredByGroup[cat] ?? []).map(AgentPrompt.toolName)
                    .filter { !alreadyActive.contains($0) }
                guard !pending.isEmpty else { return nil }
                return "\(cat.rawValue): " + pending.joined(separator: ", ")
            }
            if groups.isEmpty {
                return ([], "All available tools for this chat are already loaded.")
            }
            return ([], "Available deferred tool groups:\n" + groups.map { "- \($0)" }.joined(separator: "\n") + "\nCall load_tools with group or names to load their schemas.")
        }

        guard !matchedLines.isEmpty else {
            let remainingGroups = ToolCategory.allCases.filter { category in
                (plan.deferredByGroup[category] ?? []).contains { !alreadyActive.contains(AgentPrompt.toolName($0)) }
            }.map(\.rawValue)
            if remainingGroups.isEmpty {
                return ([], "No matching tools found. All available tools for this chat are already loaded.")
            }
            return ([], "No matching tools found in this chat. Available groups: \(remainingGroups.joined(separator: ", ")).")
        }

        // Page through new matches before repeating schemas the model already has.
        let pending = matchedLines.filter { !alreadyActive.contains(AgentPrompt.toolName($0)) }
        let isNamedLookup = !namesArg.isEmpty && groupArg.isEmpty && queryArg.isEmpty
        if pending.isEmpty && !isNamedLookup {
            return ([], "All matching tools are already loaded. Call them directly, or use load_tools with a tool name to see its signature.")
        }

        let schemaLimit = 8
        let bounded = (pending.isEmpty ? matchedLines : pending).prefix(schemaLimit)
        let newlyActivated = pending.isEmpty ? [] : bounded.map(AgentPrompt.toolName)
        let status = pending.isEmpty ? "Already loaded" : "Loaded"
        var lines = ["\(status) \(bounded.count) tool\(bounded.count == 1 ? "" : "s") (now ready to call):"]
        for line in bounded {
            if let schema = ToolSchema(line) {
                lines.append("- \(ToolRegistry.signature(for: schema)): \(schema.description)")
            } else {
                lines.append("- \(line)")
            }
        }
        if pending.count > schemaLimit {
            lines.append("Call load_tools again with the same arguments to see more matching tools.")
        }
        return (newlyActivated, lines.joined(separator: "\n"))
    }

    /// Day-level current date string for calendar/reminder grounding.
    /// Deliberately excludes hours/minutes/seconds so the system prompt prefix
    /// stays byte-identical across turns (zero KV-cache invalidation).
    public static func dateContextLine(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEEE, yyyy-MM-dd"
        return "Today is \(formatter.string(from: now)) (\(timeZone.identifier))."
    }

    // MARK: - Scoring Helpers

    /// Chat-context priors passed into `DynamicToolSelector` as score boosts.
    /// Keyword and warm/follow-up scoring live in the selector; this only encodes
    /// signals the selector cannot see (files present, linked URL, Work mode).
    private static func contextBoost(
        toolName: String,
        mode: ChatMode,
        hasFiles: Bool,
        hasLink: Bool
    ) -> Int {
        switch toolName {
        case "read_file", "list_files", "search_repo":
            return hasFiles ? 6 : 2
        case "propose_edit", "create_file":
            return mode == .work ? 5 : 0
        case "run_js":
            return mode == .work ? 4 : 0
        case ShellTool.name:
            return mode == .work ? (hasFiles ? 6 : 4) : 0
        case "run_sql":
            return (mode == .work && hasFiles) ? 4 : 1
        case "read_url":
            return hasLink ? 12 : 1
        case "web_search":
            return 3
        case WikipediaTool.name:
            return 2
        case "run_shortcut":
            return 4
        default:
            return 1
        }
    }

    /// Builds `ToolRouteCandidate` rows for every authorized schema line so
    /// `DynamicToolSelector` can rank them. Prefers the shared workspace catalog
    /// and any MCP/extra candidates; synthesizes the rest from schema text.
    private static func routeCatalog(
        for lines: [String],
        extras: [ToolRouteCandidate]
    ) -> [ToolRouteCandidate] {
        let known = Dictionary(uniqueKeysWithValues:
            (DynamicToolSelector.workspaceCatalog() + extras).map { ($0.name, $0) })
        return lines.map { line in
            let name = AgentPrompt.toolName(line)
            if let existing = known[name] { return existing }
            let description = ToolSchema(line)?.description ?? name
            return ToolRouteCandidate(
                name: name,
                summary: description,
                keywords: toolKeywords(for: name, schemaLine: line),
                followUpTools: defaultFollowUps(for: name),
                isCoreFallback: defaultCoreFallback.contains(name)
            )
        }
    }

    private static let defaultCoreFallback: Set<String> = [
        "search_repo", "read_file", "list_files", "propose_edit", "create_file"
    ]

    private static func defaultFollowUps(for toolName: String) -> [String] {
        switch toolName {
        case "search_repo", "list_files": return ["read_file"]
        case "read_file": return ["propose_edit", "create_file"]
        case "propose_edit", "delete_file", "rename_file": return ["read_file"]
        case "run_sql": return ["create_file"]
        case "read_url": return ["propose_edit", "create_file"]
        case "web_search", WikipediaTool.name: return ["read_url"]
        case "github_repos": return ["github_open"]
        case "calendar_events": return ["create_calendar_event", "create_reminder"]
        case "reminders_list": return ["create_reminder"]
        case "generate_image": return []
        default: return []
        }
    }

    private static func toolKeywords(for toolName: String, schemaLine: String) -> [String] {
        switch toolName {
        case "search_repo": return ["search", "find", "where", "grep", "locate"]
        case "read_file": return ["read", "file", "show", "open", "readme", "notes", "code"]
        case "list_files": return ["list", "files", "folder", "directory"]
        case "propose_edit": return ["edit", "fix", "change", "update", "replace", "modify", "bug"]
        case "create_file": return ["create", "make", "write", "new", "build", "website", "page", "html", "csv", "markdown", "slides", "flashcards", "chart", "graph", "plot", "diagram", "3d", "simulation", "interactive"]
        case "delete_file": return ["delete", "remove", "drop"]
        case "rename_file": return ["rename", "move"]
        case "run_sql": return ["sql", "csv", "table", "sum", "total", "average", "count", "highest", "spreadsheet", "rows", "group"]
        case "run_js": return ["javascript", "js", "script", "calculate", "compute", "math", "transform"]
        case CalculateTool.name: return ["calculate", "math", "convert", "percent", "celsius", "fahrenheit", "miles", "km", "pounds", "kg", "inches", "feet", "liters", "gallons", "sqrt"]
        case ShellTool.name: return ["shell", "bash", "command", "terminal", "grep", "sed", "ls", "find", "jq", "rename", "replace", "files"]
        case "read_url": return ["http://", "https://", "url", "link", "webpage", "website", "article"]
        case "web_search": return ["search the web", "web", "online", "latest", "news", "look up", "today", "current", "price", "weather"]
        case WikipediaTool.name: return ["wikipedia", "wiki", "who is", "what is", "history of", "biography", "encyclopedia", "population", "capital of"]
        case WeatherTool.name: return ["weather", "forecast", "temperature", "rain", "snow", "jacket", "umbrella", "wind", "degrees"]
        case MapsTool.name: return ["maps", "places", "restaurant", "cafe", "coffee", "hotel", "directions", "nearby", "address", "pharmacy", "museum"]
        case "github_repos", "github_open": return ["github", "repo", "repository", "branch", "commit", "pull request"]
        case "remember": return ["remember", "don't forget", "preference", "my name", "about me"]
        case "recall": return ["earlier", "previous", "before", "last chat", "past", "remember when"]
        case "generate_image": return ["image", "picture", "draw", "generate", "illustration", "photo", "art", "png"]
        case "create_short_video": return ["video", "short", "reel", "tiktok", "storyboard", "narration", "tts", "slideshow", "clip", "mp4"]
        case "run_shortcut":
            var words = ["shortcut", "shortcuts", "homekit", "lights", "music", "message"]
            if let schema = ToolSchema(schemaLine) {
                for param in schema.parameters where param.name == "name" {
                    if case .enumValues(let values) = param.kind {
                        for value in values {
                            let lower = value.lowercased()
                            words.append(lower)
                            words.append(contentsOf: lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 })
                        }
                    }
                }
            }
            return words
        case "calendar_events": return ["calendar", "schedule", "meeting", "events", "today", "tomorrow", "week", "busy", "free"]
        case ContactsTools.name: return ["contact", "contacts", "phone number", "number for", "email address", "call ", "text ", "address book"]
        case ClipboardTool.name: return ["copied", "clipboard", "i copied", "what i copied", "pasted", "paste"]
        case HealthTool.name: return ["health", "steps", "sleep", "workout", "workouts", "calories", "exercise", "fitness", "walking", "running"]
        case "reminders_list": return ["reminders", "reminder", "todo", "to-do", "tasks", "checklist"]
        case "create_reminder": return ["remind", "reminder", "add task", "todo", "don't forget"]
        case "create_calendar_event": return ["schedule", "calendar", "event", "meeting", "appointment", "book"]
        default:
            if MCPConnector.isConnectorCall(toolName) {
                return toolName.dropFirst(4).split(separator: "_").map(String.init).filter { $0.count >= 2 }
            }
            return []
        }
    }

    private static func matchCategory(_ raw: String) -> ToolCategory? {
        if let exact = ToolCategory(rawValue: raw) { return exact }
        switch raw {
        case "file", "read", "reading", "workspace": return .files
        case "edits", "write", "writing": return .edit
        case "code", "sql", "js", "javascript", "data": return .compute
        case "internet", "search", "url": return .web
        case "repo", "repos", "git": return .github
        case "reminders", "reminder", "events", "schedule": return .calendar
        case "shortcut": return .shortcuts
        case "image", "images", "picture", "video", "videos", "media", "tts": return .media
        case "mcp", "connector", "integrations": return .connectors
        default: return nil
        }
    }

    private static func buildDeferredSummary(_ byGroup: [ToolCategory: [String]]) -> String? {
        let parts = ToolCategory.allCases.compactMap { category -> String? in
            guard let lines = byGroup[category], !lines.isEmpty else { return nil }
            let names = lines.map(AgentPrompt.toolName).joined(separator: ", ")
            return "\(category.rawValue) (\(names))"
        }
        guard !parts.isEmpty else { return nil }
        return "More tools are available on demand via load_tools(group or names): \(parts.joined(separator: "; "))."
    }

    private static func tokenize(_ text: String) -> Set<String> {
        // Keep in sync with DynamicToolSelector.stopword filtering so load_tools
        // query matching and pre-turn selection share the same token notion.
        let stop: Set<String> = [
            "a", "an", "the", "and", "or", "of", "to", "in", "on", "at", "for", "from",
            "with", "by", "as", "is", "are", "was", "be", "been", "it", "its", "this",
            "that", "these", "those", "my", "me", "we", "you", "your", "our", "their",
            "she", "he", "her", "his", "them", "they", "i", "im", "do", "does", "did",
            "can", "could", "would", "should", "will", "just", "one", "two", "into",
            "about", "over", "under", "out", "up", "down", "so", "if", "then", "than",
            "also", "only", "not", "no", "yes"
        ]
        let parts = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Set(parts.filter { $0.count >= 2 && !stop.contains($0) })
    }
}
