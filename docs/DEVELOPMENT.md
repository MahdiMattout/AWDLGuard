# Developing AWDLGuard

How it works, building from source, tests and releases. For installing and using the
app, see the [README](../README.md).

## How it works

| Piece | Language | Runs as | Job |
|---|---|---|---|
| `awdlguardd` | C++20 | root, via launchd | Listens on a `PF_ROUTE` socket for `RTM_IFINFO` events and clears `IFF_UP` on `awdl0` (`ioctl SIOCSIFFLAGS`) the instant macOS re-enables it, with a 2 s sweep as a safety net. Pings a target once a second (ICMP) and keeps 24 hours of per-minute latency, a log of blocked re-enables, and game and streaming sessions (spotted by process name every 2 s). |
| `AWDLGuard.app` | Swift: SwiftUI views and Swift Charts in an AppKit shell, over the C++ core | the user, in the menu bar | Polls the daemon every second over `/var/run/awdlguard.sock` and shows whether AWDL is blocked, blocked re-enables, how steady the connection is, and a 2-minute latency graph. **Open Dashboard** opens the desktop window. |

When the daemon stops (or the guard is switched off) it brings `awdl0` back up, so
AirDrop, Sidecar and Universal Control work again.

The daemon's code:

- `src/core/`: everything that can be tested without running the daemon: interface control,
  pings, statistics, what gets recorded (`recorder`), saved files, and the replies (`replies`).
- `src/daemon/`: `daemon` (the guard, the threads and the commands), `server` (the socket) and
  `main` (the command line).

The app's code:

- `src/app/Logic/`: decoding the daemon's replies and working out what every screen
  shows (texts, colours, which controls are enabled), one file per screen. No UI code, so it
  is tested.
- `src/app/UI/`: the menu bar item, popover, dashboard window and alerts (AppKit), the
  panel and tabs (SwiftUI), the latency graphs (Swift Charts) and the tables (`NSTableView`,
  for right-aligned headers on macOS 13).
- `src/bridge/`: a plain C interface to the C++ core (IPC, helper state, `nettop`
  sampling, game names), imported into Swift as the `AWDLBridge` module.
- `resources/AppIcon.png`: the 1024 px app icon (designed with Recraft). The build turns
  it into `AppIcon.icns` with `scripts/make-icns.sh`; replace the PNG to change the icon.

Settings (guard on/off, ping target) persist in
`/Library/Application Support/AWDLGuard/config`; the last 50 game sessions in `sessions` next to it. Log: `/var/log/awdlguard.log`.

Dashboard details:

- A spike is a probe more than 30 ms above the median.
- Per-app network usage comes from `nettop`, which cuts process names at 15 characters;
  the app looks up the full name by pid.

### Install and uninstall

AWDLGuard ships as one installer package, `AWDLGuard-<version>.pkg`
(`scripts/make-pkg.sh`). Installer copies the app to `/Applications` (the package is
not relocatable, so it never updates another copy of the app instead), then the
package's `postinstall` (`scripts/pkg/`) installs the helper from the app and opens the
app. Its `preinstall` quits a running copy first. The same package installs and
updates.

The app carries its own copy of the daemon, its launchd plist and the install and
uninstall scripts in `Contents/Resources/helper`. `install-helper.sh` copies the daemon
to `/usr/local/libexec/awdlguardd` and the plist to
`/Library/LaunchDaemons/local.awdlguard.daemon.plist`, clears the download quarantine
flag on both, and starts the job. Besides `postinstall`, the app runs it through the
macOS administrator prompt when the helper is missing, stopped or a different version
(**Repair…** in the panel and dashboard). On screen the helper is only ever "AWDLGuard"
or its "background service": users don't install it separately.

Only one copy of the app runs: a second one opens the first one's dashboard and quits,
unless it has its own `AWDLGUARD_SOCKET`.

**⋯ → Check for Updates…** asks GitHub for the latest release (`Updates.swift`,
`Updater.swift`), only when clicked. It offers a newer version only if the release has
`AWDLGuard-<version>.pkg` at this repository's download address with a SHA-256, checks
the download against it and opens it in Installer. macOS doesn't mark files the app
downloads as coming from the internet, so there is no **Open Anyway** step: the package
is trusted because it comes from this repository's releases over HTTPS.

**⋯ → Uninstall AWDLGuard…** removes the app's Open at login entry, then runs
`uninstall-awdlguard.sh` through the administrator prompt: it removes the helper, its
settings and history, the log, the installer's receipt and the app, turns AWDL back on,
and quits every running copy. It refuses to delete a folder that isn't an AWDLGuard app.

## Build

Needs the Xcode command line tools (Swift 5.9 or later) and CMake 3.24+. Builds
universal binaries (Apple silicon + Intel) for macOS 13+. CMake's Makefile generator
can't compile Swift, so `CMakeLists.txt` runs `swiftc` once per architecture, joins the
two with `lipo` and assembles `AWDLGuard.app` itself.

```bash
cmake -S . -B build && cmake --build build --parallel
```

Installer package: `cmake --build build --target pkg` writes `build/AWDLGuard-<version>.pkg`.

### Signing for your own Mac (free)

Builds are signed ad-hoc unless this Mac has the self-signed certificate
"AWDLGuard Local Signing". Create it once:

```bash
./scripts/make-signing-identity.sh
```

It creates the certificate in your login keychain and trusts it for code signing only;
macOS asks for your login password. Then reconfigure and build
(`cmake -S . -B build && cmake --build build`); the first build that signs asks once
more for your keychain password: click **Always Allow**. CMake prints which identity it
signs with; `-DAWDLGUARD_SIGN_IDENTITY=-` forces ad-hoc. CI and GitHub releases have no
such certificate and stay ad-hoc.

Every build on this Mac then carries the same signature, so macOS keeps treating new
versions as the same app. A copy you build here isn't marked as downloaded, so it opens
without the Open Anyway step. Only Apple's paid Developer ID with notarization makes the
app open cleanly on other Macs.

Install from a local build: this builds the installer package and installs it, the same
way a download does. Uninstall runs the same uninstaller as the app's menu.

```bash
sudo ./scripts/install.sh
```

```bash
sudo ./scripts/uninstall.sh
```

## Handy commands

```bash
./build/awdlguardd --probe 1.1.1.1          # awdl0 state + 5 pings
echo STATUS | nc -U /var/run/awdlguard.sock  # raw daemon status JSON
echo "TARGET 8.8.8.8" | nc -U /var/run/awdlguard.sock  # ping another server (default 1.1.1.1; not in the app)
```

Protocol (one line in, one JSON line out): `STATUS`, `GUARD ON`, `GUARD OFF`, `TARGET <host>`,
`HISTORY` (per-minute buckets plus `last_hour` / `last_day` summaries), `EVENTS`, `GAMES`.
`STATUS` includes the daemon `version`, `blocks_today`,
running `games` and a `summary` of the reported samples; `awdlguardd --version` prints the version.

Run the app against a separate daemon on its own socket and config:

```bash
./build/awdlguardd --socket /tmp/awdlguard-test.sock --config /tmp/awdlguard-test.conf
```

```bash
AWDLGUARD_SOCKET=/tmp/awdlguard-test.sock ./build/AWDLGuard.app/Contents/MacOS/AWDLGuard -OpenDashboardAtLaunch YES
```

## Tests

```bash
ctest --test-dir build --output-on-failure
```

- `unit_tests` (`tests/unit_tests.cpp`): the C++ core (config, stats and percentiles,
  minute history, event log, game detection and sessions, process list,
  `nettop` parsing and sampling, interface control, pinger, IPC).
- `daemon_tests` (`tests/daemon_tests.cpp`): runs the real `awdlguardd` on a temporary
  socket and config and drives it through the socket protocol, including a
  stand-in game process (`tests/fake_game.cpp`, built as `awdlguard-test-game`; only
  a helper started with `AWDLGUARD_TEST_GAME` set to that name counts it, so the installed
  helper doesn't record test runs). Tests
  that depend on `awdl0`'s state skip when it isn't in the state they need (and as root).
- `app_tests` (`tests/swift/`): the app's logic and C bridge. Feeds the daemon replies
  in `tests/swift/fixtures/replies.json` to every screen and compares what it would show
  with `tests/swift/fixtures/golden.json`, recorded from v0.3.0's screens. A change that
  is meant to alter a screen updates `golden.json` and says which values in its PR.
  The panel and Overview are pinned in `ScreenTests.swift`, the charts in `ChartTests.swift`.
  Tests for bugs reported as GitHub issues are named `issue_<number>_…`
  (`registerRegressionTests`; daemon and core ones sit next to the related tests).
- `helper_scripts` (`tests/helper_scripts_test.sh`): checks the helper bundled in the app
  and runs its install and uninstall scripts against a temporary prefix, including an
  install from a quarantined (downloaded) copy of the app, and an uninstall that removes
  the app but refuses a folder that isn't AWDLGuard.
- `app_icon` (`tests/app_icon_test.sh`): the bundle names its icon and carries it in
  every size, with transparent corners.
- `signing` (`tests/signing_test.sh`): ad-hoc signing, a missing certificate stopping the
  build, and creating the local signing certificate in a throwaway keychain.
- `pkg` (`tests/pkg_test.sh`): builds the installer package and checks it: native on both
  Mac types, macOS 13+, startup disk only, not relocatable, the app in its payload, and
  its postinstall installing the helper (against a temporary prefix).
- `release` (`tests/release_test.sh`): the release tag check and release notes.
- `architectures` (`tests/archs_test.sh`): every shipped binary is universal and the
  daemon starts as either architecture.
- `unit_tests_intel`, `daemon_tests_intel`, `app_tests_intel`: the same suites again as
  Intel code under Rosetta (`tests/run_intel.sh`); skipped on a Mac without Rosetta.

Changes go through the `change-workflow` skill
(`.claude/skills/change-workflow/SKILL.md`): branch, test first, full suite green, PR.
To work through bugs one issue and one PR at a time, use the `improve-loop` skill
(`.claude/skills/improve-loop/SKILL.md`).

## CI and releases

`.github/workflows/ci.yml` runs on every pull request and push to `main`: it builds,
checks the binaries are universal, runs the tests and uploads the installer package as a
workflow artifact.

`.github/workflows/release.yml` publishes a release. To cut one:

1. Bump `VERSION` in `project(AWDLGuard VERSION …)` in `CMakeLists.txt` on a branch and
   merge it.
2. Tag the merged commit on `main` and push the tag:

   ```bash
   git switch main && git pull --ff-only
   ```

   ```bash
   git tag v0.3.0 && git push origin v0.3.0
   ```

The workflow checks the tag matches the version (`scripts/release-version.sh`), builds,
runs the full suite, builds the installer package and creates the GitHub release with the
package attached and install notes (`scripts/release-notes.sh`). A tag like `v0.3.0-rc.1` publishes a
pre-release instead.

The app is ad-hoc signed, the package isn't signed, and neither is notarized, so a
downloaded package needs **Open Anyway** once (see the README). What Installer puts on
the Mac isn't marked as downloaded, so the app then opens without asking. Signing with a Developer ID and notarizing would remove that step;
it needs an Apple Developer Program membership.
