---
name: change-workflow
description: Required workflow for EVERY change to the AWDLGuard repo (source, build files, scripts, CI, launchd plist). Work on a branch, write a test for the use case first, prove there is no unintended behavioral change by running the full test suite, then open a pull request. Load it before editing any file in this repo, including small fixes and refactors.
---

# AWDLGuard change workflow

Follow these steps in order for every change. Do not skip a step because the
change looks small. If a step can't be done, stop and tell the user why instead
of working around it.

## 1. Branch first

- Never commit to `main`. Start from an up-to-date `main`:
  `git switch main && git pull --ff-only` (skip the pull if there is no remote).
- Create a branch named `<type>/<short-kebab-description>`, where type is one of
  `feat`, `fix`, `refactor`, `test`, `ci`, `docs`, `chore`.
  Example: `git switch -c fix/watcher-missed-event`.
- One branch per change. Don't mix unrelated work.

## 2. Baseline: the suite must be green before you touch anything

```bash
cmake -S . -B build && cmake --build build --parallel && ctest --test-dir build --output-on-failure
```

- Record the result (number of tests, all passing).
- If the baseline is red, stop and report it. Don't start the change on a red suite.

## 3. Write the test for the use case first

Pick the case that matches the change:

| Change | Test to write first | Expected result before the change |
|---|---|---|
| New behavior | A test that exercises the new use case | Fails, for the right reason |
| Bug fix | A test that reproduces the bug | Fails, showing the bug |
| Refactor / cleanup / perf | Characterization tests that pin the current observable behavior of the code you will touch (if not already covered) | Passes |

- Unit tests go in `tests/unit_tests.cpp`. Behavior through the daemon's
  socket protocol goes in `tests/daemon_tests.cpp`, which runs the real
  `awdlguardd` binary against a temporary socket and config. What the app
  shows goes in `tests/swift/` (logic in `src/app/Logic/`); a change to a
  screen updates `tests/swift/fixtures/golden.json` and says so in the PR.
- Logic that can't be tested where it lives should be moved into `src/core/`
  (or `src/app/Logic/` for the app) so it can be. Do that extraction as a refactor, covered by step 3's
  characterization rule.
- Run the new test and show its result before implementing.

## 4. Implement the smallest change that makes the test pass

- Keep the core in C++20 and the app in Swift (`src/app/`); Swift reaches the core
  only through the C bridge in `src/bridge/`.
- Build with no new warnings.

## 5. Validate there is no unintended behavioral change

- Run the full suite again (same command as step 2). Everything must pass.
- The test from step 3 must now pass (or still pass, for a refactor).
- Existing tests must pass unmodified. If an existing test had to be changed,
  that is a behavioral change: say so explicitly to the user and in the PR,
  with the reason. Never weaken or delete a test just to get green.
- Confirm the binaries are still universal (Apple silicon + Intel):
  `for f in build/awdlguardd build/AWDLGuard.app/Contents/MacOS/AWDLGuard; do lipo -archs "$f"; done`
  must print `x86_64 arm64` for both (the `architectures` test checks this too).
- Things CI can't cover (anything needing root, such as actually taking `awdl0`
  down, and how the menu bar UI looks) must be checked by hand or listed in the PR
  as "not verified".

## 6. Commit, push, open a pull request

- Commit on the branch with a message that says what changed and why.
- Push: `git push -u origin <branch>`.
- Open the PR against `main` with `gh pr create --base main --fill-first` or an
  explicit body containing:
  - **Summary**: what changed and why.
  - **Use case / test**: which test covers it and what it asserts.
  - **Behavioral change**: "None" or an exact description.
  - **Test evidence**: the ctest summary line from step 5.
  - **Not verified**: anything from step 5 that CI can't check.
- Wait for the `CI` workflow to pass. If it fails, fix it on the same branch.
- Never merge the PR yourself; the user merges.
