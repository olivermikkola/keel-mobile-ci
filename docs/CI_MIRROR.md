# Public CI mirror

Keel Mobile’s canonical repository stays private. A separate public repository
contains a **clean, single-commit source snapshot** so GitHub’s free public-repo
macOS runners can build and test it. The mirror is not the source of truth and
is overwritten on every snapshot.

The source is **all rights reserved** (`LICENSE`); public visibility does not
grant a right to reuse it. GitHub users can still view and fork a public repo
under GitHub’s Terms of Service. If that is not acceptable, use Bitrise Hobby or
a self-hosted Mac runner instead.

## One-time setup

Create an empty public repo (UI or CLI):

```sh
gh repo create olivermikkola/keel-mobile-ci \
  --public \
  --description "Keel Mobile CI mirror — all rights reserved"
```

Then publish a clean snapshot from the private checkout:

```sh
scripts/make-ci-mirror.sh \
  --ref main \
  --remote git@github.com:olivermikkola/keel-mobile-ci.git \
  --push
```

The script:

- exports only tracked files at the chosen commit (no `.git` history);
- removes `ci/`, `build/` and `artifacts/`;
- adds `LICENSE`, `README.md` and `.github/workflows/ios.yml`;
- refuses `.env`, signing certificates, keys, connector secrets and token-like
  strings;
- creates one commit and force-pushes it to the mirror’s `main`.

Without `--push` it only prepares and scans the snapshot; add `--keep` to inspect
the temporary directory.

## Testing a pull request branch

Mirror a private branch to its own mirror branch and start CI there, without
touching the mirror's `main`:

```sh
scripts/make-ci-mirror.sh \
  --ref origin/feat/wire-harness \
  --branch feat/wire-harness \
  --remote https://github.com/olivermikkola/keel-mobile-ci.git \
  --push
```

Each branch is still one clean commit with no history. Delete mirror branches
when their pull request is merged:
`git push https://github.com/olivermikkola/keel-mobile-ci.git --delete <branch>`.

## Running checks

One run uses at most four Macs, so several branches can be checked at once
without queueing behind each other:

- `Build and unit tests`: builds the app and both test bundles once, then runs
  the unit tests on the same Mac;
- `Simulator tests (ui-1 … ui-4)`: the UI suite in four parts balanced by measured time (`scripts/ui-test-weights.txt`), reusing that build;
- `Unsigned iPhone compile`: the real device target, including the device-only path.

**Light and full checks.** For a branch, `make-ci-mirror.sh` compares it with
`origin/main` and prints its choice. It runs the UI tests only when the branch
changed a screen (a SwiftUI file in `Sources/`), a UI test or its fixtures,
`Resources/`, `project.yml` or the CI itself. Anything else gets a light check:
the iPhone compile and the unit tests, about 15 minutes. Force either with
`--checks light` or `--checks full`.

The mirror's `main` always runs everything, so publish `main` after each merge
(`--ref origin/main`, no `--branch`). A light check can miss a UI test broken
by a logic change; the run on `main` is where that shows up, after the merge.

**When GitHub has no free Mac.** GitHub cancels a job that got no Mac within 15
minutes ("not acquired by Runner"). In the 40 runs up to 30 December 2026 that
happened to 105 of 255 Mac jobs. Nobody needs to re-run anything by hand:

- A Mac that finishes its own UI part also runs parts whose job got no Mac, and
  the Mac that ran the unit tests does the iPhone compile if that has none.
- A UI job that gets its Mac late and finds its part already passed ends at once.
- Once every part has passed, the run ends itself instead of waiting for Macs
  that are no longer needed, and its next attempt turns green in about a minute.
- If something is still missing when the run ends, the run restarts itself, up
  to ten attempts. A short extra run called "Restart run …" does that; ignore it.
- The new attempt keeps every part that passed on this same commit and repeats
  only the rest. So a run can show "cancelled" for a moment; look at the newest
  attempt.
- A test that really fails, a run someone cancels, and a run replaced by a newer
  push are not restarted.

GitHub runs at most five Mac jobs at once for the whole account, so branches
checked at the same time share those five. Intel Macs (`macos-26-intel`) were
free sooner when tried, but the runner died 45 minutes into the iPhone compile.
The rules are in `scripts/ci-*.py` and tested by
`scripts/ci-scripts-test.py`.

Download the `ios-simulator-results-*` and `ios-device-compile-log` artifacts
from the mirror’s Actions run. A green mirror run is evidence for the
corresponding private commit, not a TestFlight or physical-device claim.

## TestFlight

Build and sign TestFlight releases from the **private** repository. Do not put
signing certificates, App Store Connect keys or the GitHub connector secrets in
the public mirror. The mirror is test-only.

## Refreshing and removing

Re-run the script after each private merge; it force-replaces the mirror’s one
commit. To remove the mirror:

```sh
gh repo delete olivermikkola/keel-mobile-ci --yes
```

Deleting the repo does not automatically delete forks or copies made while it
was public. The clean snapshot avoids exposing private history, but it cannot
make already-published source private again.
