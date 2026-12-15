# Stats Menu

A native macOS menu bar monitor for an M4 Max MacBook Pro. The fixed two-line readout shows upload and download, CPU, GPU, memory pressure, battery time, and battery charge.

## Run

Build with Xcode or Command Line Tools that include the macOS 26 SDK or later. Run these commands in the repository.

```sh
make test
make run
```

The build produces `build/Stats Menu.app`. Click the readout to open the combined menu. Hover over a card to open its detailed panel. Move sideways into the panel to inspect individual cores, network interfaces, temperature sensors, and history charts. Graphs have a time-range selector. Battery and AirPods open the power overview. Hover over the rings for adapter and battery health details or the small chart for charge history. Disk opens the volume list and activity overview. Hover over a disk for its capacity ring or the activity graph for read and write history. Click a capacity ring to open that volume in Finder.

On macOS 26 and later, both columns use the same soft, clear Liquid Glass with light text and colored graphs. Earlier macOS versions use the system menu material.

Hovering brightens the active card while its flyout is open. Adjacent columns have an eight-point gap. The first card in the flyout lines up with the top of the hovered card. Longer lists scroll, and the flyout shifts up only if the first card would be cut off. Press Escape to close the menu.

The main menu and flyouts share one click-through backdrop. A small blur softens details between cards and columns. A separate neutral shadow fades more gradually beyond the cards. Stats Menu tunes the blur when it recognizes AppKit’s effect layers. It keeps the system material when Reduce Transparency is enabled or the layer structure is unfamiliar.

The footer opens macOS utilities. Control-click the readout to quit. Reopening the app opens its dropdown if macOS places its readout under the hidden-items chevron.

## Measurements

One three-second timer drives the menu bar. CPU comes from Mach, network rates from 64-bit physical interface counters, and GPU utilization from the Apple graphics driver. MEM shows the complement of the system's available-memory percentage. The second memory ring breaks down application, wired, and compressed memory. Battery changes arrive through IOKit notifications. The timer pauses while the display or Mac sleeps.

Memory, swap, and process footprints follow the Mac's RAM scale, with 1,024 MB per GB. Disk capacity and throughput use decimal units. System disk counters and swap history use the same three-second timer. Each direction of a transfer graph has its own scale.

Opening the combined menu starts a serial worker for processes, M4 Max clocks, temperatures, fans, display swaps, APFS storage, and connected AirPods batteries. Per-process CPU is a percentage of the Mac's total active CPU capacity. FPS combines display swaps across the connected displays. Missing measurements appear as a dash, including CPU sensors that return calibration offsets while their cluster sleeps.

The disk percentage uses non-purgeable Data volume bytes divided by APFS container capacity. In the detail ring, Used excludes purgeable space. Free includes that space, matching the main available capacity. Network volume sizes come from cached mount statistics. Reading these sizes does not contact the file server.

The battery overview uses the maximum capacity percentage reported by macOS. Its health panel shows full charge capacity in mAh. Per-process watts are estimates from CPU, GPU, and neural engine energy changes in [macOS resource accounting](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/coalition.h). Using Significant Energy shows up to three regular apps drawing at least 0.1 W in the sample. System services also appear in the separate process list. The energy and disk rankings are calculated when those sections are active.

Flyouts open immediately using the most recent sample. Hardware scans run separately. The first menu snapshot can reuse readings from the previous ten seconds. The menu pings `1.1.1.1` up to once every 30 seconds while open. The network panel reads interface configuration, Wi-Fi statistics from CoreWLAN, VPN connection time, and per-process rates from nettop. It requests the public IP and country for each available IP family from Cloudflare over HTTPS. The battery health and Bluetooth helpers run on demand.

The short charts retain 89 samples. The longer charts average observations into fixed-size buckets for five time windows from one hour to 30 days. Menu bar metrics, disk activity, and swap accumulate while the Mac is awake. Detailed hardware metrics accumulate while their panels are open. History starts with this app's observations and is saved locally every 15 minutes and on normal quit under `~/Library/Application Support/Stats Menu`.

The app uses AppKit, Core Text, Metal, IOKit, System Configuration, and the system IOReport library. The hardware readers follow the SMC and IOReport interfaces used by [macmon](https://github.com/vladkens/macmon) and the [M4 sensor map in Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift).
