# Stats Menu

A native macOS menu bar monitor for an M4 Max MacBook Pro. The fixed two-line readout shows upload and download, CPU, GPU, memory pressure, battery time, and battery charge.

## Run

Build with Xcode or Command Line Tools that include the macOS 26 SDK or later. Run these commands in the repository.

```sh
make test
make run
```

The build produces `build/Stats Menu.app`. Click the readout to open the combined menu. Hover over a card to open its detailed panel. Move sideways into the panel to inspect individual cores, network interfaces, temperature sensors, and history charts. Graphs have a time-range selector. The battery bar opens charge history. The disk activity dots open read/write history. The disk capacity ring opens Finder.

On macOS 26 and later, both columns use the same soft, clear Liquid Glass with light text and colored graphs. Earlier macOS versions use the system menu material.

Hovering brightens the active card while its flyout is open. The first card in the flyout lines up with the top of the hovered card. Longer lists scroll, and the flyout shifts up only if the first card would be cut off. Press Escape to close the menu.

The main menu and flyouts share one click-through backdrop. A small blur softens details between cards and columns. A separate neutral shadow fades more gradually beyond the cards. Stats Menu tunes the blur when it recognizes AppKit’s effect layers. It keeps the system material when Reduce Transparency is enabled or the layer structure is unfamiliar.

The footer opens macOS utilities. Control-click the readout to quit. Reopening the app opens its dropdown if macOS places its readout under the hidden-items chevron.

## Measurements

One three-second timer drives the menu bar. CPU comes from Mach, network rates from 64-bit physical interface counters, and GPU utilization from the Apple graphics driver. MEM shows the complement of the system's available-memory percentage. The second memory ring breaks down application, wired, and compressed memory. Battery changes arrive through IOKit notifications. The timer pauses while the display or Mac sleeps.

The combined menu starts a serial worker for process accounting, M4 Max clocks, temperatures, fans, display swaps, APFS storage, and connected AirPods batteries. Process CPU percentages count 100% per occupied CPU core. The disk readout measures non-purgeable usage on the Data volume against container capacity and shows the capacity available for important usage. Its detail ring breaks down the whole container using immediately free, purgeable, and used bytes. A dash indicates an unavailable measurement.

Hovering opens a flyout immediately using the most recent sample. Hardware scans run separately. The first menu snapshot can reuse readings from the previous ten seconds. The menu pings `1.1.1.1` up to once every 30 seconds while open. The network detail panel uses macOS interface configuration, samples per-process rates with nettop, and looks up the public IP and country using Cloudflare's HTTPS trace endpoint. The battery health and Bluetooth helpers run on demand.

The short charts retain 89 samples. The longer charts average observations into fixed-size buckets for five time windows from one hour to 30 days. Menu bar metrics accumulate while the Mac is awake. Detailed hardware metrics accumulate while their panels are open. History starts with this app's observations and is saved locally every 15 minutes and on normal quit under `~/Library/Application Support/Stats Menu`.

The app uses AppKit, Core Text, Metal, IOKit, System Configuration, and the system IOReport library. The hardware readers follow the SMC and IOReport interfaces used by [macmon](https://github.com/vladkens/macmon) and the [M4 sensor map in Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift).
