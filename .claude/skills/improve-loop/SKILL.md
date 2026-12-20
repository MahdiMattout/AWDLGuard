---
name: improve-loop
description: Iteratively find and fix bugs in the AWDLGuard app (dashboard, menu bar panel, A/B test, helper) until a deadline. Load it when the user asks to keep improving the app, hunt for bugs, or work through bugs one PR at a time. Every fix inside the loop still follows change-workflow.
---

# AWDLGuard improvement loop

Repeat **find → log → fix → PR** until the deadline the user gave (for example
"until midnight"). Each fix is one small pull request that follows the
`change-workflow` skill. The user merges; you never do.

## 0. Before the first round

- Note the deadline and check the time with `date` before starting each round.
  Don't start a fix you can't finish (test, PR, CI green) before the deadline;
  log it as an issue instead.
- Start from the user's own bug reports. They come first, in the order given.

## 1. Find bugs

Look for behaviour that is wrong, confusing or fragile. Good places to look:

- **The user's report.** Reproduce it first: read the code path end to end
  (SwiftUI view → `src/app/Logic` → `src/bridge` → daemon command in
  `src/daemon/main.cpp`).
- **Daemon replies the app doesn't expect.** Older helpers (fields missing,
  `"command_error":"unknown command"`), an offline helper, empty or huge
  histories, negative or missing numbers, clock edge cases (yesterday,
  midnight, time zones).
- **The A/B test.** Start, cancel, phase changes, progress, results refresh,
  what each control shows in every phase, and what happens if the helper
  restarts mid-test.
- **The dashboard tabs.** What each tab shows offline, with no data, with a
  lot of data, and while switching tabs; timers that keep running when they
  shouldn't; text that can't fit at the minimum window size (820×600).
- **The tests themselves.** Run the suite a few times and under Rosetta;
  flaky or order-dependent tests are bugs too.
- **Your own earlier fixes.** Re-read what this loop already merged: a fix
  can change behaviour elsewhere (keeping errors on screen made them show on
  the wrong tab, #42).
- **Rounding and units.** Values just under a boundary ("60m ago", "10.0 ms",
  a red "0.0%"): round first, then pick the unit or colour.

Exercise the daemon only on a **temporary socket and config**
(`awdlguardd --socket <tmp> --config <tmp>`, as `tests/daemon_tests.cpp`
does). Never send commands that change state (GUARD, TARGET, ABTEST START)
to the user's helper at `/var/run/awdlguard.sock`; read-only commands
(STATUS, HISTORY, EVENTS, GAMES, ABTEST RESULTS) are fine. Don't drive or
screenshot the user's windows unless they ask.

## 2. Log each bug as a GitHub issue

One issue per bug, labelled `bug`, before you fix it:

```bash
gh issue create --label bug --title "<what is wrong, in user terms>" --body-file - <<'EOF'
**What happens:** …
**Expected:** …
**How to reproduce:** … (daemon reply / steps / failing test)
**Cause:** … (file:line, if known)
EOF
```

Write issues for users to understand: what they see, not internals. Order
the backlog by how much it hurts the user (wrong data or broken controls
first, then confusing text, then polish).

## 3. Fix one bug per pull request

For the top issue, run `change-workflow` from step 1:

1. Branch from freshly pulled `main`: `fix/<issue number>-<short-name>`.
2. Write the test that reproduces the bug and watch it fail for the right
   reason. What the app shows is tested in `tests/swift/` (logic in
   `src/app/Logic/`); move logic out of views so it can be tested.
3. Make the smallest fix. If it changes what a screen shows, update
   `tests/swift/fixtures/golden.json` and say so in the PR.
4. Full suite green, binaries universal.
5. Open the PR with `Fixes #<issue>` in the body, then turn on Auto-fix for
   it right away (`mcp__ccd_pr__set_monitor`, auto_fix and address_comments).

Keep PRs independent: branch each one from `main`, not from another fix
branch. Parallel fixes often add tests in the same place; when one merges,
merge `main` into the others (never rebase or force-push), keep both sides,
rerun the suite and push. If a fix truly needs an unmerged one, say so in the PR and stack it
on that branch, and remind the user to merge the lower one first (a stacked
PR merged before GitHub retargets it lands on the old base branch, not main).

## 4. Next round

Go back to step 1. Bugs you notice while fixing something else become new
issues; don't widen the current PR.

## 5. At the deadline

Stop starting new work. Report to the user: each issue (fixed in which PR,
or still open), which PRs are green and waiting for their merge, and
anything that needs a person (a password, a look at the UI).
