# Harness eval

Measures how a real local model's tool calls fare against Keel Mobile's
parser, before and after the harness cleanup (`Harness/ToolCallText.swift`).
It uses the app's own system prompt, prompt rendering and sampler, so it
measures what the phone would see apart from Metal-vs-CPU numeric differences.
Nothing is executed: only model output format is classified.

## Run

1. Start a llama.cpp server with a Bonsai GGUF, for example the 4B on CPU:
   ```sh
   llama-server -m Ternary-Bonsai-2-4B-Q2_0.gguf --port 8091 -c 16384 -ngl 0
   ```
2. Collect outputs (12 repository tasks × 2 turns × samples):
   ```sh
   python3 tools/harness-eval/collect.py --server http://127.0.0.1:8091 --out /tmp/out.jsonl --samples 3
   ```
3. Classify them with the app's real `RepositoryCall.parse`:
   ```sh
   bash tools/harness-eval/run.sh /tmp/out.jsonl
   ```

Turn 1 is the user's question. Turn 2 adds a real root listing of this
repository after a `list_files` call, which is where models start to drift.

## Multi-turn agent eval

`agent.sh` runs whole tasks (read, edit, local chat) through the harness's
prompt rendering, parsers, tools and guards, and scores the outcome:

```sh
bash tools/harness-eval/agent.sh --server http://127.0.0.1:8080 --kind local --samples 3
```

- `--family bonsai|lfm3|miniCPM5`: render that model's native template, read
  its native call format as the app does, and use its sampler defaults.
- `--grammar`: send the tool-call grammar (`Harness/ToolCallGrammar.swift`)
  to llama-server as a lazy grammar, as the phone would.
- `--print-grammar director|local|repository`: print that tool set's GBNF and
  exit, for llama.cpp's `test-gbnf-validator`.
- `--task-file tasks.json`: run the local tasks in this file instead of the
  built-in suite (`agent/TaskFile.swift`). Each task has an `id`, a `prompt`,
  and optionally `mode` (`chat`/`work`), `app`, `attachments` (in the message),
  `files` (already in the chat, not in the message), `memory`, `image`, and a
  declarative `check` (`answer` groups, `answer_excludes`, `files` with
  `path`/`suffix`/`contains`/`excludes`, `min_steps`, `max_steps`). Tasks get
  one user turn, as in the app, and may not reuse an eval task's id or prompt.
  LLM-lab records training conversations this way: its teacher server stands in
  for llama-server, so the data carries the app's exact prompts and real tool
  results.

- `--save-files dir`: write each sample's finished files to
  `dir/<task>-<sample>/`, to open them. A `contains` check passes pages whose
  prices are missing or whose script does not run; look at the page too.
- `--thinking`: Thinking on, as the chat's switch. The prompt ends inside
  `<think>` and each step gets the thinking budget on top.
- `--step-cap auto|small|normal`: the per-step token cap. `auto` (default)
  reads the model file size from llama-server and caps models under 1.8 GB at
  1,024 tokens, as the app does.
- `--no-rescue`: turn off what the app does at the cap (cut a long thought
  and go on, finish a tool call the cap cut, redo a step that only thought).
  Use it to check that a task really reaches the cap.

Steps run through `Harness/StepBudget.swift`, the same limits and rescues as
`LocalChat`, so a cap bug the phone hits shows up here too. The output counts
cap hits, thoughts cut, cut calls finished and steps redone without thinking.

### Field regressions

`field/` holds tasks taken from real phone recordings, one file per day. Run
them before and after any change to steps, caps, thinking or tool calls, on the
small models the phone runs:

```sh
llama-server -m LFM3-1.7B-Q4_K_M.gguf --port 8131 -c 16384 -ngl 99
bash tools/harness-eval/agent.sh --server http://127.0.0.1:8131 --family lfm3 --grammar \
  --task-file tools/harness-eval/field/2026-12-17.json --samples 2 --thinking
```

When a recording shows a new failure, add its prompt here first, confirm it
fails with `--no-rescue` (or on the old code), then fix it.

The summary counts rejected calls and JSON-wrapped calls (every argument as
JSON inside one `parameters` parameter, LFM3's known failure).

## Reading the result

- **valid call / plain answer**: the app would run the call or show the answer.
- **rejected**: the strict parser refuses it, and the model gets a correction
  message, which costs a step.
- **regressions** must be 0: the cleanup may never turn a valid call invalid.
  `run.sh` exits with status 2 if it does.

The parser is extracted from `Sources/RepositoryAgent.swift` at run time, so
results always reflect the current app code.

## Results, 2026-11-12

Beelink, llama.cpp `prism-b12128` build, 72 samples per model (12 tasks × 2
turns × 3 seeds), app sampler (top_k 40, top_p 0.9, temperature 0.6).
4B ran on CPU, 9B on the Vulkan iGPU.

| Model | Parser | valid call | plain answer | rejected |
| --- | --- | --- | --- | --- |
| Bonsai 2 4B | before #40 | 57 | 11 | 4 |
| Bonsai 2 4B | after #40 | 60 | 11 | 1 |
| Bonsai 2 9B | before #40 | 64 | 6 | 2 |
| Bonsai 2 9B | after #40 | 65 | 6 | 1 |

What this says:
- The main format failure was a search query on its own line, copied from the
  call template. #40 fixed it in the parser.
- The remaining rejection in both models is `search_file` with path `.`,
  a real argument error that the model is told to correct.
- `ToolCallText` cleanup changed 4–5 outputs per model and recovered none: in
  the first two turns neither model fences its calls or adds trailing prose.
  It caused no regressions. Longer tasks are not measured yet.
- The 4B answers 11 of 72 questions without reading anything, despite the
  prompt saying to read first. That is the next thing worth a harness check.
