# AWDLGuard

A personal macOS (Apple Silicon) utility, written in C++, that keeps the `awdl0`
(Apple Wireless Direct Link) interface down to stop the periodic Wi-Fi latency
spikes it causes during cloud gaming (GeForce NOW), with a live menu bar popover and a
desktop dashboard window.

## How it works

| Piece | Language | Runs as | Job |
|---|---|---|---|
| `awdlguardd` | C++20 | root, via launchd | Listens on a `PF_ROUTE` socket for `RTM_IFINFO` events and clears `IFF_UP` on `awdl0` (`ioctl SIOCSIFFLAGS`) the instant macOS re-enables it, with a 2 s sweep as a safety net. Pings a target once a second (ICMP) and keeps 24 hours of per-minute latency, a log of blocked re-enables, game and streaming sessions (spotted by process name every 2 s) and A/B test results. |
| `AWDLGuard.app` | Objective-C++ over the C++ core | you, in the menu bar | Polls the daemon every second over `/var/run/awdlguard.sock` and shows guard state, `awdl0` state, blocked re-enables, a 2-minute latency graph and avg / jitter / max / loss. **Open Dashboard** opens the desktop window (below). |

When the daemon stops (or you switch the guard off) it brings `awdl0` back up,
so AirDrop, Sidecar and Universal Control work again.

Settings (guard on/off, ping target) persist in
`/Library/Application Support/AWDLGuard/config`; the last 20 A/B results and 50 game
sessions in `abtests` and `sessions` next to it. Log: `/var/log/awdlguard.log`.

## Dashboard window

Open it from the menu bar popover (**Open Dashboard**) or by opening AWDLGuard again from
Finder or Spotlight. While it is open the app has a Dock icon and a menu bar (⌘1–⌘5 switch
tabs); closing it goes back to menu-bar-only.

| Tab | Shows |
|---|---|
| Overview | Protected / AWDL active / guard off, today's blocked re-enables, live ping, avg, p95, jitter, loss, the 2-minute graph, the latest "ping saved" and the games running now. |
| Latency | 2 minutes (per second), 1 hour or 24 hours (per minute): average line, a band up to each minute's p95, lost probes and minutes with spikes, plus exact avg / median / p95 / max / jitter / loss / spike counts for the range. |
| Ping Saved | The A/B test: pings with AWDL **allowed** for N seconds, then **blocked** for N seconds, and compares the two (p95 and spikes matter most). Run it while your game or stream is open. Earlier results stay listed. |
| Apps | Games and streaming apps (GeForce NOW, League of Legends, TFT, Steam, Roblox, Moonlight, Parsec, …) with per-session latency and blocks; live per-app network usage (from `nettop`); the Apple features that need AWDL and whether they are available. |
| Activity | Every blocked re-enable with its time and cause. |

A spike is a probe more than 30 ms above the median. During an A/B test the daemon
lets AWDL up for the first phase even with the guard on, forces it down for the second
even with the guard off, then puts your setting back.

## Build

Needs Xcode command line tools and CMake. macOS 13+.

```bash
cmake -S . -B build && cmake --build build
```

## Install

1. Build the disk image (or download `AWDLGuard-<version>.dmg` from a CI run's artifacts):
   ```bash
   cmake --build build --target dmg
   ```
2. Open `build/AWDLGuard-<version>.dmg` and drag **AWDLGuard** into **Applications**.
3. Open AWDLGuard from Applications. It offers to **Install Helper**; enter your admin
   password. The helper (the daemon) starts right away and at every boot.
4. Tick **Open at login** in the menu bar dashboard.

The app carries its own copy of the daemon in `Contents/Resources/helper`. When you
install a newer app, it sees that the running helper's version doesn't match and offers
**Update Helper**. **⋯ → Uninstall Helper…** removes the daemon and its settings and turns
AWDL back on; then drag the app to the Trash.

The app is ad-hoc signed, not notarized. A DMG copied from another Mac or downloaded from
CI is quarantined: the first time, right-click AWDLGuard → **Open**, or allow it under
System Settings → Privacy & Security.

Developer shortcut from a local build (same bundled scripts, no DMG):

```bash
sudo ./scripts/install.sh
```

```bash
sudo ./scripts/uninstall.sh
```

## Handy commands

```bash
./build/awdlguardd --probe 1.1.1.1          # awdl0 state + 5 pings, no root needed
echo STATUS | nc -U /var/run/awdlguard.sock  # raw daemon status JSON
```

Protocol (one line in, one JSON line out): `STATUS`, `GUARD ON`, `GUARD OFF`, `TARGET <host>`,
`HISTORY` (per-minute buckets plus `last_hour` / `last_day` summaries), `EVENTS`, `GAMES`,
`ABTEST START <2-300>`, `ABTEST CANCEL`, `ABTEST RESULTS`.
`STATUS` includes the daemon `version`, `blocks_today`, the A/B test state (`abtest`),
running `games` and a `summary` of the reported samples; `awdlguardd --version` prints the version.

## Tests and CI

```bash
ctest --test-dir build --output-on-failure
```

- `tests/unit_tests.cpp`: the C++ core (config, stats and percentiles, minute history,
  event log, A/B test, game detection and sessions, process list, `nettop` parsing,
  interface control, pinger, IPC).
- `tests/daemon_tests.cpp`: runs the real `awdlguardd` on a temp socket and config and
  drives it through the socket protocol, including a full A/B test and a stand-in game
  process (`tests/fake_game.cpp`, built as `RobloxPlayer`).
- `tests/helper_scripts_test.sh`: checks the helper bundled in the app and runs its
  install/uninstall scripts against a temp prefix.
- `tests/dmg_test.sh`: builds the DMG, mounts it and checks its contents.

None of it needs root or internet access. Actually taking `awdl0` down needs root, so it
is only checked by hand. GitHub Actions (`.github/workflows/ci.yml`) builds, checks that
the binaries are arm64, runs the tests and uploads the DMG on every PR and push to `main`.

Changes go through the `change-workflow` skill: branch, test first, full suite green, PR.

## Running the app against a test daemon

```bash
./build/awdlguardd --socket /tmp/awdlguard-test.sock --config /tmp/awdlguard-test.conf
AWDLGUARD_SOCKET=/tmp/awdlguard-test.sock ./build/AWDLGuard.app/Contents/MacOS/AWDLGuard -OpenDashboardAtLaunch YES
```

Without root the daemon can't change `awdl0` and says so in the dashboard; everything else works.
