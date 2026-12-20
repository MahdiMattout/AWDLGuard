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

Get `AWDLGuard-<version>.dmg` from the
[latest release](https://github.com/MahdiMattout/AWDLGuard/releases/latest).

## Install

1. Open the DMG and drag **AWDLGuard** into **Applications**.
2. Open AWDLGuard from Applications. The first time, macOS says it can't check the app
   for malware: click **Done**.
3. Open **System Settings → Privacy & Security**, scroll down to the message about
   AWDLGuard and click **Open Anyway**, then confirm with your password. You only do this once.
4. AWDLGuard asks to install its helper: click **Install Helper** and enter your password.
   The helper is the small background service that keeps AWDL off; it starts at every boot.

AWDLGuard then lives in the menu bar. Tick **Open at login** in its panel to have it
there after a restart too.

**Why the warning in step 2?** macOS only opens apps without asking if their developer
pays for Apple's Developer Program and sends each build to Apple for checking.
AWDLGuard doesn't go through that, so you approve it yourself once.

## Using it

Click the AWDLGuard icon in the menu bar to see whether AWDL is blocked, your live ping
and the last two minutes of latency. The **Block AWDL** switch turns protection on and off.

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

While a test runs, the ping target can't be changed, and switching Block AWDL takes
effect when the test ends. If your Mac sleeps during a test, the test is discarded:
run it again.

### What's off while AWDL is blocked

AirDrop, AirPlay to Mac, Sidecar, Universal Control, Continuity Camera and iPhone
Mirroring need AWDL. Switch **Block AWDL** off to use them; it takes effect at once.
Switch it back on before you play.

## Update

Quit AWDLGuard (menu bar icon → **⋯** → **Quit AWDLGuard**), download the new DMG,
replace the app in Applications and open it. It asks to update its helper: click
**Update Helper**.

## Uninstall

Menu bar icon → **⋯** → **Uninstall Helper…**. This removes the helper and its
settings and turns AWDL back on. Then drag AWDLGuard from Applications to the Trash.

## Building it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for how it works, building from source,
tests and publishing a release.
