# Keel harness on the phone

Desktop Keel (`olivermikkola/keel`, Rust) exists to make small local models do
useful coding work. Keel Mobile ports the techniques, not the code: there is no
shell, no subprocess and no plugin kernel on iOS.

| Keel technique (desktop source) | What it does | Keel Mobile |
| --- | --- | --- |
| Repeat-tool reminder (`keel-agent/src/guard.rs`) | Same tool + same arguments again → append an escalating reminder at 2, 4 and 7 repeats so the model breaks the loop | Built: `Harness/RepeatGuard.swift`, same thresholds and wording. Used by the app's tool loop |
| Tolerant multi-format & multi-call parsing (`<tool_call>`, JSON, XML, LFM) | Small and imported models emit Qwen XML, JSON `<tool_call>{...}`, MiniCPM5 XML, or LFM `<|tool_call_start|>[...]` calls, and often batch 2–4 calls in one turn | Built: `Harness/ToolCallParser.swift`, `Harness/ToolRegistry.swift`, and `Harness/ToolCallText.swift` parse 1–6 calls per turn across all four formats, strip leaked reasoning before `</think>`, decode XML entities consistently, and return schema-aware correction hints (exact signatures + alias/typo suggestions) on invalid calls. Wired into `LocalChat` |
| Grammar-constrained tool calls (llama.cpp lazy grammar, as `llama-server` does for tool templates) | Once the model starts a call, sampling can only produce an offered tool, its own parameters (any order, no duplicates, required present), typed values (`integer`, `number`, `boolean`, `enum`, single-line, `<`-capable search queries), and up to N batched calls | Built: `Harness/ToolCallGrammar.swift` builds GBNF (Qwen XML, MiniCPM5 XML, and JSON formats) with an order-independent parameter bitmask DAG, `<`-safe `query` rules, typed values, and multi-call turns. Wired into `LocalInference` and `LocalChat` alongside `ToolCallStopDetector` (`Harness/GenerationStop.swift`) |
| KV-cache-safe progressive tool disclosure (`ToolRouter` + `DynamicToolSelector` + `load_tools`) | Large tool catalogs (Calendar, GitHub, MCP connectors) and Apple's 4K model suffer when 20+ schemas sit in the system prompt, yet mutating the system prompt mid-chat busts KV-cache prefix reuse | Built: `Harness/ToolRouting.swift` caps upfront schemas by context budget (5 on Apple 4K, 10–12 on local GGUFs). When the catalog exceeds the budget, `DynamicToolSelector` (`Harness/CustomModel.swift`) picks the active set before the turn using warm tools from recent assistant markup, follow-up edges, keywords, and chat-context boosts — harness plumbing, not a model-callable classifier. `load_tools(group, names, query)` loads deferred schemas into `<tool_response>` and expands the active grammar/Apple tool plan without mutating the system prompt. Day-level date context when Calendar tools are enabled. Wired into `LocalChat` |
| Tool-result pruning (`compaction.rs`, `ToolResultPruner`) | Long tool outputs from older turns are shortened so recent ones keep their room | Built: `ToolResultPruner` in `Harness/ContextBudget.swift`, desktop defaults 8192/4096/1024 |
| Context budget sized to the real window (`ContextBudget`, `AdaptiveCompactor`) | Estimate tokens, compact older turns before the window is full, keep recent turns intact | Built: `ContextBudget`, desktop ratios (compact at 75%, aim for 50%, keep 3 recent steps). Folds the oldest whole steps into one summary note. The aim is a share of the room left after the prompt and reply reserve. The newest step is never folded, and its results are shortened only when they cannot fit by themselves. Used by the app; a task still stops after 8 tool calls |
| Environment circuit breaker (`guard.rs`) | Several environment failures in a row → tell the model to stop retrying | Built: `Harness/CircuitBreaker.swift`, trips after 3 failures in a row with advice per GitHub failure kind. Used by the app's tool loop |
| Approvals as data (`keel-cli` approvals) | Model output is a request, never permission | Done: proposals need a UI decision (audit P0-1) |

## The task workspace ("virtual disk")

Desktop Keel works in a checkout on disk. The phone has no checkout, so each
task gets one SQLite database instead (`Harness/TaskWorkspace.swift`):

| Piece | What it does |
| --- | --- |
| Pinned base | The recursive Git tree of the task's commit. A file's bytes are stored only after their Git blob hash matches that tree (`GitBlob`), whether they arrive in a tarball or one at a time |
| Archive import | `importArchive` unpacks GitHub's gzip tarball in plain Swift (`Inflate.swift`, `TarReader.swift`): two requests fetch a whole repository instead of one request per file. Nothing is written to disk as a file |
| Overlay | The changes the user applied in this task (create, edit, delete, rename), rebuilt from the saved task whenever they change. Listing, reading and search all see it |
| Search | `search` covers every stored text file: exact bytes first, then ignoring ASCII case, then files ranked by the query's words (SQLite FTS5, with camelCase parts indexed). The result says which mode matched and how many files it could not cover |
| Repository map | `repoMap` is a table of contents for the system prompt (folders, files, declarations) within a character budget. Byte-stable for the same state, so the prompt prefix stays cached |

Paths are database keys compared byte for byte, never filesystem paths. There
is nothing to traverse out of and no symlink to follow, and `Makefile` and
`makefile`, or two Unicode forms of one name, stay separate files. A folder on
the phone's case-insensitive disk could not promise that.

The app uses it: opening a project imports the archive into the task's
workspace, and the tools read from there.

## Running code

The phone cannot start a process, so code runs in sandboxes inside the app's process.

| Piece | What it does |
| --- | --- |
| SQL (`Harness/SQLSandbox.swift`) | `run_sql` against a scratch SQLite database, with limits on time, rows, output and database size. Wired into the app (#52). A chat's CSV files load as in-memory tables for each call (`Harness/FileTables.swift`): `sales.csv` is queryable as `sales.csv` or `sales`. The read-only view `files` lists every file of the chat (path, folder, name, extension, bytes, lines, kind), so "how many notes do I have?" is one query |
| Scripts (`Harness/ScriptSandbox.swift`) | JavaScript whose only way out is a small set of host calls into the task workspace, each counted against a budget. No network function exists. Wired into the app as `run_js` (#56) |
| Shell (`Harness/ShellTool.swift`, `Resources/KeelShell.js`) | `shell`: one bash command over the chat's own files. No process: just-bash (Apache-2.0, built by `tools/keel-shell`) interprets it inside the same web view as `run_js`, behind the same prelude, so its only way out is the four `keel.*` file calls. Files load on first read; every path a command writes is recorded and each net change becomes a proposal. Before each command, pending non-delete proposals are applied (as at the start of a turn), so the next command sees the last one's writes; deletes always wait for the user. `/tmp` is scratch. No `curl`, Python or Node. Plain Work chats offer it in place of `list_files`, `delete_file` and `rename_file`; apps and Chat mode keep their tools |
| Website builder (`Harness/SiteKit.swift`) | Websites offers `build_site`: the model sends short texts and Keel draws one offline `index.html` proposal. Pages that must do something (calculator, cart, form, search) stay with `create_file`: the grammar withholds `build_site` for them and for hand-written pages. For a new page the grammar demands `brand`, `hero` and the lists the user named or gave prices for. Later calls change named fields only; a row with a new price replaces just that row; `-` removes a field. Unknown themes, colons and list dashes are accepted. Emails, phone numbers, prices and quotes the user never gave are taken out. A checksum at the end of the page tells a Keel page from one changed by hand, also after the design changes in an update. Content is capped at 8 KiB, lists at 12 rows, output at 32 KiB. |
| Web preview (`Harness/WebPreview.swift`) | Builds one self-contained page from a workspace HTML file: local CSS and JS inlined, a no-network Content Security Policy first. The review screen's Preview button shows it |
| File viewers (`Harness/FileView.swift`, `Markdown.swift`, `StudyDeck.swift`) | Markdown documents, CSV tables and study decks (`Q:`/`A:` cards, `- [x]` multiple choice) as pages behind the same policy. Markdown is escaped, never passed through as HTML; card text is set with `textContent` |

Compiled projects and test suites run on GitHub Actions; the agent reads the
result.

Not ported: shell sandboxing (Landlock), LSP, subagents and swarms, MCP. They
need a host, or they are frozen in desktop Keel. In-app compute stays sandboxed
against task data only (`SQLSandbox` for scratch SQLite; `ScriptSandbox` inside a
locked-down `WKWebView` with no network or host filesystem access).

## Rules

- Harness code is plain Foundation Swift with no UIKit or SwiftUI, so its tests
  run on Linux with `swift test` as well as in the iOS suite.
- A harness change is proven by its tests. Wiring it into the app is a separate
  PR, proven only by the iOS simulator workflow.
- Thresholds and budgets are named constants with the desktop value noted, so
  the two products can be compared.

## Calls that leave the phone (`Harness/TurnTaint.swift`)

Small models follow instructions planted in a web page, a connector result or
a repository file. The harm needs three things in one chat: private data, text
someone else wrote, and a call that sends model-chosen arguments off the phone.
Keel records the first two on every tool result (`ChatMessage.taint`, carried
across turns) and gates the third:

| Chat holds | Read-only connector call | Other connector call | GitHub open |
| --- | --- | --- | --- |
| Nothing private | Runs | Asks (Always allow offered) | Runs |
| Private data only | Asks unless Always allowed | Asks unless Always allowed | Runs |
| Private data from elsewhere **and** outside text | Asks **every time**, no Always allow | Asks every time | Asks every time |

Memory with saved facts, attachments and project files count as private data
from the start. A call back to the only service the private data came from
(list mail, then read one message) keeps the user's usual choice: many
services do not mark tools read-only, and prompting on every repeat call
trains people to tap Allow. The cost is that a tool marked Always allow on a
service can still be steered by text from that same service. Web search
always asks and `read_url` only opens addresses the user wrote or a search
returned, so neither needs the gate.

## Running the tests

On Linux (Swift 6.2 toolchain, no Xcode) or macOS, from the repo root:

```sh
swift test
```

Linux needs the SQLite headers once: `sudo apt install libsqlite3-dev`. Apple
platforms use the SDK's own SQLite. The same tests are part of the iOS test
target, so the simulator workflow runs them against the phone SDK's SQLite.

`HarnessTests/ArchiveFixture.swift` is a real `git archive` of a tiny
repository, generated by `tools/make-archive-fixture.py`.

`ToolCallTextTests` reads the strict call pattern straight from
`Sources/RepositoryAgent.swift`, so it fails if the app's parser changes shape.
