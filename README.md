# AWDLGuard

A personal macOS (Apple Silicon) utility, written in C++, that keeps the `awdl0`
(Apple Wireless Direct Link) interface down to stop the periodic Wi-Fi latency
spikes it causes during cloud gaming (GeForce NOW), with a live menu bar dashboard.

## How it works

| Piece | Language | Runs as | Job |
|---|---|---|---|
| `awdlguardd` | C++20 | root, via launchd | Listens on a `PF_ROUTE` socket for `RTM_IFINFO` events and clears `IFF_UP` on `awdl0` (`ioctl SIOCSIFFLAGS`) the instant macOS re-enables it, with a 2 s sweep as a safety net. Pings a target once a second (ICMP) and keeps 5 minutes of history. |
| `AWDLGuard.app` | Objective-C++ over the C++ core | you, in the menu bar | Polls the daemon every second over `/var/run/awdlguard.sock` and shows guard state, `awdl0` state, blocked re-enables, a 2-minute latency graph and avg / jitter / max / loss. |

When the daemon stops (or you switch the guard off) it brings `awdl0` back up,
so AirDrop, Sidecar and Universal Control work again.

Settings (guard on/off, ping target) persist in
`/Library/Application Support/AWDLGuard/config`. Log: `/var/log/awdlguard.log`.

## Build

Needs Xcode command line tools and CMake. macOS 13+.

```bash
cmake -S . -B build && cmake --build build
```

## Install / uninstall

```bash
sudo ./scripts/install.sh
```

```bash
sudo ./scripts/uninstall.sh
```

Enable "Open at login" from the dashboard to start the menu bar app with your session.
The daemon starts at boot on its own.

## Handy commands

```bash
./build/awdlguardd --probe 1.1.1.1          # awdl0 state + 5 pings, no root needed
echo STATUS | nc -U /var/run/awdlguard.sock  # raw daemon status JSON
```

Protocol (one line in, one JSON line out): `STATUS`, `GUARD ON`, `GUARD OFF`, `TARGET <host>`.

## Tests and CI

```bash
ctest --test-dir build --output-on-failure
```

- `tests/unit_tests.cpp`: the C++ core (config, stats, interface control, pinger, IPC).
- `tests/daemon_tests.cpp`: runs the real `awdlguardd` on a temp socket and config and
  drives it through the socket protocol.

None of it needs root or internet access. Actually taking `awdl0` down needs root, so it
is only checked by hand. GitHub Actions (`.github/workflows/ci.yml`) builds, checks that
the binaries are arm64, runs the tests and uploads the app on every PR and push to `main`.

Changes go through the `change-workflow` skill: branch, test first, full suite green, PR.

## Running the app against a test daemon

```bash
./build/awdlguardd --socket /tmp/awdlguard-test.sock --config /tmp/awdlguard-test.conf
AWDLGUARD_SOCKET=/tmp/awdlguard-test.sock ./build/AWDLGuard.app/Contents/MacOS/AWDLGuard
```

Without root the daemon can't change `awdl0` and says so in the dashboard; everything else works.
