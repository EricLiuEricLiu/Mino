# Mino

A native macOS menu bar monitor for an M4 Max MacBook Pro. The fixed two-line readout shows upload and download, CPU, GPU, memory pressure, battery time, and battery charge.

## Run

Build with Xcode or Command Line Tools that include the macOS 26 SDK or later. Run these commands in the repository.

```sh
make test
make run
```

The development build runs from `build/Mino.app`. To install the app in `~/Applications` and open it automatically when you sign in, run `make login`. To update the installed copy without changing your login preference, run `make install`, then quit and reopen the installed app.

Manage startup in **System Settings → General → Login Items & Extensions**. Mino only requests registration when you run `make login`. To check the current status, run `~/Applications/Mino.app/Contents/MacOS/Mino --login-status`. No separate helper runs at login.

## Tide

Click the two-line readout to open Tide. Hover over a row to change the large chart and open the details beside it. Click a row to hold its selection while moving up to the 5m, 1h, or 24h control. Each row remembers its interval until you close the menu. The deeper history charts retain all five intervals from one hour to 30 days.

Details normally align with the hovered row. Hold Option as you move over a row to align the panel with the top of Tide instead. This gives longer lists more space. Move sideways into the panel to explore individual readings.

| Row | Details |
| --- | --- |
| CPU and GPU | The hovered processor appears first. Explore individual cores, processes, load averages, and uptime. |
| Memory | Inspect pressure, memory usage, process footprints, paging, and swap. |
| Network | Check transfers, ping, interfaces, addresses, and per-process rates. Hover over an interface for connection details. |
| Battery | Hover over the rings for adapter and battery health details, the small chart for charge history, or connected AirPods for their levels. |
| Storage | Hover over a volume for its capacity ring or the activity graph for read and write history. Click a capacity ring to open that volume in Finder. |
| Thermals | Inspect temperatures, power, current, voltage, and frequency. Hover over a temperature or power reading for its history. |

The large charts use green for increasing charge, more available space, and cooling. Coral shows draining, space used, and warming. Gray marks steady values. The colored segments show the direction of a change, independent of any alert threshold.

Both columns use a dark blue gradient over clear Liquid Glass on macOS 26 and later, or over system menu material on earlier versions.

The active row brightens while its panel is open. Adjacent columns have an eight-point gap. Longer lists scroll, and the panel shifts up if its first card would be cut off. Press Escape to close the menu.

The main menu and flyouts share one click-through backdrop. The blur stays at full strength between cards and columns, then fades over 132 points beyond the panels. The same mask varies the blur radius and opacity where AppKit supports it. A separate neutral shadow softens the edges. The app falls back to a masked Gaussian blur if the variable filter is unavailable and keeps the system material for Reduce Transparency or unfamiliar layer structures.

The small M at the bottom opens macOS utilities and Quit Mino. You can also Control-click the readout to quit. Reopening the app opens its dropdown if macOS places its readout under the hidden-items chevron.

## Measurements

One three-second timer drives the menu bar. CPU comes from Mach, network rates from 64-bit physical interface counters, and GPU utilization from the Apple graphics driver. MEM shows the complement of the system's available-memory percentage. The second memory ring breaks down application, wired, and compressed memory. Battery changes arrive through IOKit notifications. The timer pauses while the display or Mac sleeps.

Memory, swap, and process footprints follow the Mac's RAM scale, with 1,024 MB per GB. Disk capacity and throughput use decimal units. System disk counters and swap history use the same three-second timer. Each direction of a transfer graph has its own scale.

Opening the combined menu starts a serial worker for processes, M4 Max clocks, temperatures, fans, display swaps, APFS storage, and connected AirPods batteries. Per-process CPU is a percentage of the Mac's total active CPU capacity. FPS combines display swaps across the connected displays. Missing measurements appear as a dash, including CPU sensors that return calibration offsets while their cluster sleeps.

The disk percentage uses non-purgeable Data volume bytes divided by APFS container capacity. In the detail ring, Used excludes purgeable space. Free includes that space, matching the main available capacity. Network volume sizes come from cached mount statistics. Reading these sizes does not contact the file server.

The battery overview uses the maximum capacity percentage reported by macOS. Its health panel shows full charge capacity in mAh. Per-process watts are estimates from CPU, GPU, and neural engine energy changes in [macOS resource accounting](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/coalition.h). Using Significant Energy shows up to three regular apps drawing at least 0.1 W in the sample. System services also appear in the separate process list. The energy and disk rankings are calculated when those sections are active.

Flyouts open immediately using the most recent sample. Hardware scans run separately. The first menu snapshot can reuse readings from the previous ten seconds. The menu pings `1.1.1.1` up to once every 30 seconds while open. The network panel reads interface configuration, Wi-Fi statistics from CoreWLAN, VPN connection time, and per-process rates from nettop. It requests the public IP and country for each available IP family from Cloudflare over HTTPS. The battery health and Bluetooth helpers run on demand.

The short detail charts retain 89 samples. Tide's five-minute interval uses 100 three-second buckets in memory. The longer charts average observations into fixed-size buckets for five time windows from one hour to 30 days. Menu bar metrics, disk activity, and swap accumulate while the display is awake. With the menu closed, the same timer schedules available storage and CPU temperature readings on a background queue about every 15 seconds. Full sensor scans run only when their panels are open. Mino saves the five longer ranges locally every 15 minutes and on normal quit. It keeps the original `~/Library/Application Support/Stats Menu` folder so existing charts carry over.

Battery history also uses power notifications while the display sleeps. On launch and after a pause of at least 30 seconds, Mino checks the Mac’s local power log in the background for missing readings from the past day. It reads only timestamps, charge levels, and power source, and preserves existing samples. The log is optional and its format can change with macOS.

The battery detail charts show 69 and 96 bars. The blue stripe marks external power and dashes indicate an unknown power source. Lighter bars interpolate gaps of up to a day between known readings. Estimates appear only in the chart. Longer gaps and periods outside the available history stay blank.

The app uses AppKit, Core Text, Metal, IOKit, System Configuration, and the system IOReport library. The hardware readers follow the SMC and IOReport interfaces used by [macmon](https://github.com/vladkens/macmon) and the [M4 sensor map in Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift).
