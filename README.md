# AWDLGuard

A personal macOS (Apple Silicon) utility, written in C++, that keeps the `awdl0`
(Apple Wireless Direct Link) interface down to stop the periodic Wi-Fi latency
spikes it causes during cloud gaming (GeForce NOW), and shows a live dashboard.

## Planned pieces

- **Core daemon (C++)** – watches interface state changes via a routing socket and
  brings `awdl0` back down the moment macOS re-enables it (needs root, runs as a
  launchd daemon).
- **Latency monitor** – periodic pings to a chosen host to chart jitter/spikes.
- **Dashboard** – live view of AWDL state, re-enable count, and latency.

## Status

Repository initialized. Nothing built yet.
