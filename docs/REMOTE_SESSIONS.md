# Remote sessions: a supervisor, not a chat window

Design direction for Keel Mobile's paired-computer mode, compared against the
Claude iOS app's **Code** tab + `claude remote-control` (`claude rc`). Written
2026-12-14 against `keel-mobile@main` (3252e91) and `keel-desktop`
`crates/keel-core/src/mobile_host.rs`.

## Status

Checked against the code of both apps on 2026-12-30. Sections 1 to 8 below are
the original design; where they differ from this table, the table is right.

| Piece | State |
|---|---|
| §3.0 Sidebar | **Shipped** (#257, #260), without line counts, `Wake` or a second computer |
| §3.1 Sessions inbox | Partly: the sidebar covers it; the full list is still a sheet without swipe actions |
| §3.2 Plan and activity rows | **Shipped** (#261, #262), and a finished row opens to its result |
| §3.2 Rest of the cockpit | Not started: session menu, permission mode, file previews |
| §3.3 Decisions | Bar **shipped** (#258), and approvals open on the whole screen. Links into it wait for push |
| §3.4 Diff review | **Shipped** (#296): every waiting file, its full change, apply or discard per file, then Apply all and Undo with a Keel Desktop that supports them. Accepting part of a file and the "why" line need the host |
| §5 Host events | Partly: `tool_result` with a duration, `plan`, and `needs_you` for approvals are sent, with `branch` and `pending_edits` per session. `diffstat`, `mode` and `artifact` are not |
| §5 Return digest | **Shipped**: one line on what changed since the app was left |
| §5 Push | Not started. Instead the phone can check now and then while closed and notify (off at first); instant notifications need a relay |
| §6 `keel rc` | Partly: `keel-desktop-cli host` prints the QR code in a terminal. Live status, resuming and worktrees per phone session are not started |

The boards in `docs/brand/remote-sessions/` show the state at that commit:
frame B is the chat screen **before** #257/#258 landed, not today's build.

![Reference, before, target](brand/remote-sessions/board.png)

![Target cockpit, enlarged](brand/remote-sessions/cockpit.png)

---

## 1. Why it feels like "only a chat window"

Not a styling problem. The screen inherits a chat client's information model
and points it at something that is really a runtime.

| # | Cause | Where it lives |
|---|---|---|
| 1 | **The session is not an object.** Threads live in a `.sheet` behind a ☰ button, listing `title · preset · N msgs`. Nothing tells you which one needs you. | `ComputerChatView.swift` → `showingThreads` sheet |
| 2 | **The body is a transcript.** Plan, tool activity, approvals, and diffs were all appended into one scroll. Reading order = speaking order, not work order. *(Approvals and edits fixed in #258; plan and activity still pending.)* | `messageBubble` in the same `LazyVStack` |
| 3 | **Work collapses to one line.** The host emits `tool_start {name, summary}` and the phone keeps a single `activeToolLabel`. Three tool calls 40 seconds apart read as silence. | `mobile_host.rs:1189`, `ComputerHostStore.activeToolLabel` |
| 4 | **Decisions are scroll position.** An approval only existed where the model happened to ask. *(Fixed in #258: one pinned queue above the composer. Push and the inbox badge are still missing.)* | `respondApproval` has no notification yet |
| 5 | **Same shell for two different things.** On-device chat and a desk computer render with the same bubbles, same composer. The remote mode has no identity of its own — so it reads as "a chat that is somehow worse". | `ComputerChatView` vs `LocalChat` |

The pairing layer is genuinely good (pinned cert, Keychain token, Tailscale
fallback). The failure is entirely above the transport.

---

## 2. The organising idea

> The phone is a **supervisor**. The desktop is the **worker**.
> A supervisor's job is: know what is running, approve what is blocked,
> redirect what is wrong, and leave.

That gives three objects and four surfaces.

**Objects**

- **Machine** — the paired computer. Name, online/asleep, last seen, model, folders.
- **Session** — a long-lived piece of work: repo + branch + preset (Chat/Work/Code) +
  plan + diffstat + status + unread. Survives app restarts. Several at once.
- **Decision** — an approval, a plan to accept, a staged edit to apply, a question.
  Has an owner session, an age, and a resolution. Never inline-only.

**Surfaces** (drawn in `docs/brand/remote-sessions/`)

1. **Sessions** (inbox) — a first-class destination, not a sheet.
2. **Session cockpit** — plan spine + activity + the one pending decision + composer.
3. **Decision sheet** — full-screen, deep-linkable, one decision, large targets.
4. **Diff review** — file list → per-file unified diff → apply / discard / edit.

Transcript becomes surface 5: a tab inside the cockpit, opened deliberately.

---

## 3. Surface specs

### 3.0 Sidebar (where sessions live) — shipped in #257

![Sidebar: shipped, target](brand/remote-sessions/sidebar.png)

Today the sidebar gives a paired machine one row — `olivermikkola / Offline` —
between "Connections" and the recents. It is a setting, not a destination, and
it is the only place the phone can answer "is anything waiting for me?".

Replace it with sections, machines outermost:

```
STUDIO                              online · 2
  ● api-migration        needs you   rust row + inset bar
    feat/retry · +142 −38
  ● docs-pass              running
    main · 2 files · 2m
OLIVERMIKKOLA                    asleep · 12m
  No sessions · Wake · Start here
———————————————————————————————
ON THIS IPHONE                 local · 4B
  3D Tools for iPhone                3d
  Futuristic Solarpunk Car Chat       5d
```

- Section header is 9.5pt uppercase, dim; machine state on the right in mono.
- Session row: title 13.5pt + one mono fact line (branch · diffstat · age).
  Status is a **word**, not only a dot: `needs you` / `running` / `done`.
- A sleeping machine still shows its last session titles, dimmed — plus `Wake`
  (WoL/SSH) and `Start here` instead of a dead "Offline".
- Local chats get their own header so a phone chat and a desk session never look
  like the same object.
- The bottom model chip is scoped: `Bonsai 2 · 4B` under "On this iPhone", never
  next to a remote session's model.
- Nav rows stay where they are (Library, Apps, Projects, Scheduled, Customize,
  Connections); the machine section slots between Connections and the recents.

### 3.1 Sessions inbox

Replaces the ☰ sheet. Lives in the sidebar (today: "Connections") and gets a
tab position when a computer is paired.

Row anatomy, one line of title + one line of facts:

```
● api-migration                      +142 −38
  Studio · feat/retry · 3 files · 4m
```

- Status dot: jade = running, **rust = needs you**, dim = idle/done, hollow = asleep machine.
- Sort: needs-you → running → recent. Never pure recency; that is what makes a
  chat list feel like a chat list.
- Section header per machine, with online state and a session count.
- Swipe actions: Star (pin above the fold), Stop, Open diff.
- One `+` starts a session: pick machine → folder → preset → prompt. Defaults to
  the folder you used last, so the common case is one tap.

### 3.2 Session cockpit

Three zones, top to bottom, fixed. Only the middle scrolls.

**Header (fixed)**
`‹ api-migration` / `feat/retry · 3 files` / right pill `2/5 · 4m`.
Tap the title → session menu (rename, fork, stop, open diff, PR).

**Body (scrolls)**
1. **Plan** — the spine. 5 steps max visible, tick / spinner / hollow. Each step
   carries a one-line machine note (`+42 −11 · staged`). Revised plans animate the
   changed row, they do not re-render the list.
2. **Activity** — append-only mono rows: `14:04 run_shell cargo test … ✓`.
   Collapsed to the last 6; tap to expand a row into its full tool result.
   This is the "what is it doing" answer the single spinner cannot give.
3. **Needs you** — at most one card, rust, pinned above the composer. If several
   decisions are pending, the card says `3 waiting` and opens the decision queue.
4. **Artifacts** — files the session produced, as chips that open a preview.

**Foot (fixed)**
Composer with a mode strip above it: `Accept edits · Plan · Manual` and the model
chip right-aligned. Permission mode is a *visible state*, not a buried setting —
it is the main thing a supervisor changes mid-run.

### 3.3 Decision sheet — the bar shipped in #258; the full sheet is next

Full-screen, not a card in a scroll. Arrives from the card, a push notification,
or the inbox badge.

- Title states the consequence, not the tool: "Run your test suite" / "Write 3 files".
- Monospace block for the exact command or path.
- Primary `Allow once`, secondary `Always allow <scope>`, tertiary `Deny`.
- `Always` must name its scope (`in this folder`, `for cargo test`) — an
  unbounded "always" from a phone is how trust gets destroyed.
- Resolving it returns to the cockpit with the plan step already advanced.

### 3.4 Diff review

Today `editCard` truncates to 8 lines with Apply/Discard. Replace with:

- changed-files list (path, +/−, state) → tap → per-file unified diff, hunk
  headers sticky, long lines wrap (phone has no horizontal scroll).
- Per-hunk accept where the host supports it; otherwise per-file.
- A one-line "why" pulled from the model's `thinking` for that edit, so review
  is not blind pattern-matching.

---

## 4. Visual feel

Keel already owns a palette; the work is **assigning meaning**, not adding colour.

| Token | Role | Notes |
|---|---|---|
| `ink #0A1112` | ground | remote mode is dark-only; it is a status surface, not a reading surface |
| `surface #101A1C` | cards | cards, not bubbles, for anything machine-generated |
| `jade #36B394` / `#76DFC2` | live, healthy, running | ticks, live dot, primary action inside the app |
| `rust #DC7648` | **needs you** | replaces the current orange-on-approval. One meaning only |
| `#8FA3A5` | secondary text | machine facts, timestamps |
| `#5F7274` | tertiary | labels, disabled |

Rules:

- **Two accents, two meanings.** Rust = a human is required. Jade = the machine is
  fine. Never use rust for errors the machine can retry itself.
- **Mono is machine truth.** Anything the desktop said or did — commands, paths,
  diff lines, tool names — is `JetBrains Mono`/SF Mono at 10–11pt. Anything a
  human wrote or reads as prose is Inter/SF at 12–15pt. That single contrast is
  most of the "this is a tool, not a chatbot" feeling.
- **No bubbles for the agent.** Full-width blocks with a 14pt radius; only the
  user's own messages get a right-aligned bubble.
- **Density:** 44pt minimum hit targets, 8pt grid, 12–14pt gaps between zones,
  4pt inside rows. A phone shows ~5 plan steps + 6 activity rows + 1 decision
  without scrolling — that is the target arithmetic.
- **Numbers are tabular.** Diffstats, ages, step counts use `font-variant-numeric: tabular-nums`
  so they don't jitter while streaming.
- **Motion:** 160–200ms ease-out for status transitions; a step tick is a single
  jade fill sweep (no bounce); the needs-you card enters with a 200ms spring
  (damping 0.85) and is the *only* thing that may animate on arrival. A live dot
  pulses at 2.4s, opacity 0.4→1, and stops when the session is idle.
- **Haptics:** `.success` on step complete, `.warning` on a new needs-you, `.light`
  on mode change, nothing on token streaming.
- **Offline is a first-class state:** machine asleep → header pill says `asleep ·
  last seen 12m`, composer disabled with "Wake Studio" (WOL / SSH) rather than a
  spinner that implies work.

---

## 5. What the host has to emit

The client cannot invent this. Current event kinds: `status`, `token`,
`thinking`, `tool_start`, `staged_edit_added`; approvals are polled from the
thread snapshot.

Add to `mobile_host.rs`:

| Event | Payload | Why |
|---|---|---|
| `tool_end` | `name, ok, duration_ms, summary` | activity rows need an end and a result |
| `plan` | `steps[{id,title,state}]`, `revision` | the spine; without it the cockpit is guesswork |
| `needs_you` | `kind(approval\|edit\|question), id, session_id` | badge, push, inbox sort |
| `diffstat` | `files, added, removed` | row facts without opening the session |
| `mode` | `mode` | keeps phone and desktop permission mode in sync |
| `artifact` | `path, kind` | files to preview |

Plus session-list fields the phone needs for the inbox: `machine`, `repo`,
`branch`, `preset`, `diffstat`, `status`, `needs_you_count`, `last_activity`.

Push is the honest gap: iOS will not run a background poll, so "it finished while
you were in another app" needs APNs from the desktop (a key in
`~/.local/share/keel-desktop/secrets/`, device tokens registered at pairing) or a
relay. Until then, ship a *return digest*: on foreground, one line at the top of
the inbox — "2 sessions changed: api-migration needs you, docs-pass done".

---

## 6. Desktop half: `keel rc`

Parity with `claude remote-control` / `/remote-control`:

```
keel rc [--name "api-migration"] [-c|--continue] [--spawn same-dir|worktree|session]
        [--capacity N] [--permission-mode acceptEdits] [--verbose]
```

- Prints the `keelpair://v1?...` URI and, on space, a QR — today this only exists
  inside the Desktop GUI (Settings → Connect Keel Mobile).
- Live status line in the terminal: connected devices, current turn, decisions waiting.
- `keel --rc` attaches an interactive session without leaving the TUI; `/rc` from
  inside `keel-code` does the same.
- `--spawn worktree` is the one that makes multi-session real: each phone-started
  session gets its own git worktree, so two sessions can't fight over `src/charge.rs`.
- `--continue` / `--session-id` so a stopped server can bring back its sessions
  instead of orphaning them.

---

## 7. Build order

| Phase | Ship | Effort |
|---|---|---|
| **0 — Identity** | Sessions as a real destination (sidebar row + status dot + needs-you sort); cockpit header with machine/repo/branch/mode; transcript demoted to a tab | 1–2 days, no host change |
| **1 — Spine** | `tool_end` + `plan` events; activity rows; step ticks | 2–3 days |
| **2 — Decisions** | Decision sheet, needs-you badge, return digest, deep links | 2 days |
| **3 — Review** | Diff screen (file list → per-file), per-file accept | 2–3 days |
| **4 — Desktop** | `keel rc`, QR in terminal, `--spawn worktree`, start-from-phone | 2 days |
| **5 — Push** | APNs registration at pairing, notification → decision sheet | 3–4 days + entitlement |

Phase 0 + 1 is what changes the feel; do those before touching visuals further.

---

## 8. Non-goals

- Cloning the Claude Code UI. Take the information architecture (inbox, plan,
  decision, diff), keep Keel's palette and its local-first story.
- Live token-by-token streaming as the centrepiece. On a phone, the current turn's
  *state* matters more than its prose; prose can be read when it finishes.
- On-device model parity in remote mode. Remote sessions run on the computer's
  model; the header should say which, and never pretend otherwise.