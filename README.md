# AWDLGuard

AWDLGuard stops the Wi-Fi lag spikes macOS causes during cloud gaming (GeForce NOW,
Parsec, Moonlight…) and online games (League of Legends, …). It keeps AWDL off while
you play, shows your live ping in the menu bar, and can measure how much ping it saves you.

AWDL (Apple Wireless Direct Link) is the Wi-Fi link behind AirDrop, AirPlay and
Sidecar. To keep it ready, your Mac's Wi-Fi keeps briefly leaving your network to
listen on other channels, and every time it does, your ping spikes. AWDLGuard keeps
AWDL switched off, and switches it off again whenever macOS turns it back on.

Works on macOS 13 Ventura or later, on Apple silicon and Intel Macs.

## Download

Get `AWDLGuard-<version>.pkg`, the installer, from the
[latest release](https://github.com/MahdiMattout/AWDLGuard/releases/latest).

## Install

1. Open the package you downloaded. The first time, macOS says it can't check it for
   malware: click **Done**.
2. Open **System Settings → Privacy & Security**, scroll down to the message about the
   package and click **Open Anyway**, then confirm with your password. You only do this once.
3. The installer opens: click **Continue**, then **Install**, and enter your password.
   It installs AWDLGuard, including the background service that keeps AWDL off and
   starts at every boot, then opens it.

AWDLGuard then lives in the menu bar. Tick **Open at login** in its panel to have it
there after a restart too.

**Why the warning in step 1?** macOS only opens downloads without asking if their
developer pays for Apple's Developer Program and sends each build to Apple for checking.
AWDLGuard doesn't go through that, so you approve it yourself once.

## Using it

Click the AWDLGuard icon in the menu bar to see whether AWDL is blocked, your live ping
and the last two minutes of latency. The **Block AWDL** switch turns protection on and off.

Your ping is measured to 1.1.1.1, a fast server that is always on. It shows how steady
your connection is, which is what AWDL disturbs; your game's own ping will be different.

**Open Dashboard** opens the full window (so does opening AWDLGuard again):

| Tab | What it shows |
|---|---|
| Overview | Whether you're protected, how often macOS tried to turn AWDL back on today, live ping, jitter and packet loss, and the games running now. |
| Latency | Your ping over the last 2 minutes, hour or day: average, worst moments, spikes and lost packets. |
| Ping Saved | Measures how much ping blocking AWDL saves you (below). |
| Apps | Games and streaming apps it has seen, with your ping during each session; which apps are using the network right now; and which Apple features are available. |
| Activity | Every time macOS turned AWDL back on and AWDLGuard switched it off. |

### How much ping does it save?

Open the **Ping Saved** tab while your game or stream is running, pick a length and
click **Run Test**. AWDLGuard pings with AWDL allowed for that long, then with AWDL
blocked for the same time, and shows the difference. Spikes and the p95 (your ping
in the worst 5% of moments) are where it matters most. Your Block AWDL setting is
restored when the test ends.

Switching Block AWDL during a test takes effect when the test ends. If your Mac sleeps
during a test, the test is discarded: run it again.

### What's off while AWDL is blocked

AirDrop, AirPlay to Mac, Sidecar, Universal Control, Continuity Camera and iPhone
Mirroring need AWDL. Switch **Block AWDL** off to use them; it takes effect at once.
Switch it back on before you play.

## Update

Menu bar icon → **⋯** → **Check for Updates…**. If there is a new version, click
**Update**: AWDLGuard downloads it and opens the installer. Click **Continue**, then
**Install**, and enter your password. Your settings and history stay.

AWDLGuard only contacts GitHub when you check for updates. Version 0.5.0 and older don't
have this button: download and open the new package as in [Install](#install).

## Uninstall

Menu bar icon → **⋯** → **Uninstall AWDLGuard…**, then enter your password. This
removes AWDLGuard with its settings and history, and turns AWDL back on.

## Building it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for how it works, building from source,
tests and publishing a release.
