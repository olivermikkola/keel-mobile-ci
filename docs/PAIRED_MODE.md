# Paired mode (Advanced)

Optional. Paired mode lets Keel Mobile pair with **Keel Desktop** (or `keel-desktop-cli host`) on a computer you own via a single QR code scan, so heavy or 24/7 tasks run on your computer while your iPhone stays free for on-device local models. No core feature depends on it, and the app stays fully usable standalone without a computer.

## QR pairing with Keel Desktop

1. On your computer, open **Keel Desktop → Settings → Connect Keel Mobile** and click **Turn on & show QR** (or run `keel-desktop-cli host` on a headless mini PC).
2. On your iPhone, open **Connections → Pair a computer** and tap **Scan QR code** (or paste the `keelpair://v1?...` link).

Keel Desktop generates a local self-signed TLS certificate and 256-bit bearer token stored under its private `secrets/` folder. The QR code carries:
- Your computer's display name
- Ordered HTTPS origins (home Wi-Fi IP first, plus Tailscale IPv4 automatically if installed)
- The leaf certificate's SHA-256 fingerprint (pinned by `PinnedHostDelegate` via `SecTrust` — no manual certificate setup, no plain HTTP, no redirects)
- The bearer token (stored only in iOS Keychain while unlocked; never in `UserDefaults`, logs, or prompts)

Computer threads run independently of `LocalChat`'s on-device runtime, so you can delegate a heavy or scheduled job to your computer and immediately switch back to a fast local model on your phone.

## Sessions in the menu

Once paired, the menu holds the computer as a section rather than a single
button: its name and condition ("Online · 2 sessions", "Online · 1 waiting",
"Asleep · 12m"), then up to three sessions ordered by what needs a human —
waiting approvals first, then failures, then running work, then the rest,
newest first. Each row names the kind of work, the folder and the git branch it
runs on (`Code · api · feat/retry`) and how long ago it moved. A session with
files staged for review says so — `2 edits to review` — because a staged change
is a decision waiting on the user, exactly like an approval. A fourth session is reachable through
**See all sessions**. The order and wording are computed in
`Harness/ComputerSessions.swift` and covered by `HarnessTests/ComputerSessionsTests.swift`;
`UITests/MachineSessionsUITests.swift` renders the same list from a recorded
fixture, which proves the layout, not a real computer's behaviour.

## Decisions stay visible

Approvals and staged edits are pinned above the composer, not printed into the
conversation: a session can run for pages, and a decision that scrolled past is
a session that silently waits. The bar says how many are queued ("2 waiting"),
shows one card, and opens the rest with **Show all**; approvals are listed
before edits because an approval can unblock the run that produces more edits.
Order and wording live in `Harness/ComputerDecisions.swift` with
`HarnessTests/ComputerDecisionsTests.swift`, and
`UITests/ComputerDecisionsUITests.swift` checks the bar renders from a recorded
session (no host, no model).

## Activity, not a spinner

While a session works, the screen above the conversation lists what the computer
has actually done — `read_file src/charge.rs`, `run_shell cargo test`, each with
the host's duration (`84ms`, `1.4s`) and a pass or fail mark. The newest three
rows show until **Show all**; the strip keeps the last 50 calls of the open
session and is cleared only by starting a new turn or opening another session, so
a finished turn still shows how it got there. Pairing order and labelling live in
`Harness/ComputerActivity.swift`, tested by `HarnessTests/ComputerActivityTests.swift`.

## The plan, when there is one

A session that calls `todo_write` (Keel Desktop ≥ 0.8.5) sends its checklist with
the thread, and the screen shows it above the activity strip: the steps around
the current one, ticked, hollow, or ringed, with `2 of 5` beside the label. The
list is the model's, not the app's — a session whose model never wrote a plan
shows no plan rather than an invented one, and a step is only "current" because
the model said `in_progress`. Ordering and the five-step window live in
`Harness/ComputerPlan.swift`, tested by `HarnessTests/ComputerPlanTests.swift`.

## Manual gateway (legacy)

The manual HTTPS gateway client (`Gateway.swift`, extracted from `webgpu-agent`) remains available in **Pair a computer → Manual gateway** for running raw host commands, approvals, and diffs over a manually entered HTTPS origin and bearer token.
