# Mino

A native macOS menu bar monitor for an M4 Max MacBook Pro. The two-line readout shows upload and download, CPU, GPU, memory pressure, battery time, and battery charge.

## Run

Build with Xcode or Command Line Tools that include the macOS 26 SDK or later. Run these commands in the repository.

```sh
make test
make run
```

The development build runs from `build/Mino.app`. To install the app in `~/Applications` and open it automatically when you sign in, run `make login`. To update the installed copy without changing your login preference, run `make install`, then quit and reopen the installed app.

Manage startup in **System Settings → General → Login Items & Extensions**. Mino only requests registration when you run `make login`. To check the current status, run `~/Applications/Mino.app/Contents/MacOS/Mino --login-status`. No separate helper runs at login.

## Menu bar

Click the **M** below the dashboard, or right-click the menu bar readout, and choose **Settings…**. Changes apply immediately. The live preview uses the same readings and spacing as the menu bar. Each switch affects only the menu bar. Turning off all five leaves the M so you can reopen the dashboard.

- **Separate** lets CPU, GPU and memory each show a name and bar, name and number, or bar and number.
- **Combined** stacks the visible bars in a single column with C, G and M labels on the left. Switching back to Separate restores your individual choices.
- **Pairs** puts two named readings per column.
- **Network** offers short or full units. Menu bar speeds use whole numbers. The Network panel retains more precision.
- **Battery** can show time, charge percentage or both. Battery alerts work even when this reading is hidden.

Open **Presets** in Settings to preview and apply one of the five original layouts. Applying a preset restores all five readings.

- **Classic** shows full rate units, CPU, GPU and memory labels, battery time, and charge.
- **Compact** keeps the labels and shortens transfer units to K, M, or G for KB/s, MB/s, or GB/s.
- **Pairs** stacks CPU over GPU and memory over battery time and charge.
- **Meters** replaces CPU, GPU, and memory labels with bars in that order. The three numbers underneath are percentages.
- **Labeled Meters** puts CPU, GPU, and MEM above three horizontal meters. Open the dashboard for exact percentages.

Battery alerts appear for five seconds at the center of the display containing the pointer, including over full-screen apps. The alert lets clicks pass through and leaves keyboard focus and the live menu bar readout alone. A short animation plays on entry unless Reduce Motion is on.

| Event | Alert |
| --- | --- |
| Drops below 20% | Yellow battery pulse |
| Drops below 10% | Orange battery bounce |
| Drops below 3% | Red warning triangle shake |
| Unplugs below 100% | Blue sliding plug |
| Reaches 100% on external power | Green shimmer |

Mino waits for a change after launch. If one update crosses multiple thresholds, only the most urgent alert appears.

## Themes

Choose a dashboard theme at the top of **Settings**. The dashboard and detail panels share the theme. Mino remembers it separately from the menu bar layout. Battery alerts keep their own colors.

| Theme | Appearance |
| --- | --- |
| Tide | The default blue glass panel with colored icons and smooth sparklines |
| Orbit | Three circular gauges above a grid of violet tiles with large readings |
| Folio | Warm ivory paper, numbered rows, serif headings, and fine line charts |
| Terminal | A compact dark display with monospaced type, segmented meters, and stepped charts |

## Dashboard

Click the readout to open the overview. Hover over a row or tile to see the large chart and details in a single top-aligned panel. Move sideways into it to explore. Click any metric to hold it while moving across other metrics, and click it again to resume hovering.

Choose 5m, 1h, or 24h at the top of the detail panel. Each row remembers its interval until the menu closes. Hover over the large chart to open a larger history view with five intervals from one hour to 30 days.

| Row | Details |
| --- | --- |
| CPU | Inspect individual cores, processes, load averages, and uptime. |
| GPU | Check utilization, allocated memory, working set budget, GPU clocks, and processes. |
| Memory | Inspect pressure, memory usage, process footprints, paging, and swap. |
| Network | Check transfers, ping, interfaces, addresses, and per-process rates. Hover over an interface for connection details. |
| Battery | Check charging intervals and hourly screen use. Hover over Battery Health at the bottom for adapter and capacity details, the large chart for expanded history, or connected AirPods for their levels. |
| Storage | Hover over a volume for its capacity ring or the activity graph for read and write history. Click a capacity ring to open that volume in Finder. |
| Thermals | Inspect temperatures, power, current, voltage, and frequency. Hover over a temperature or power reading for its history. |

The large charts use green for increasing charge, more available space, and cooling. Red or orange shows draining, space used, and warming. Muted colors mark steady values. The colored segments show the direction of a change, independent of any alert threshold.

In Tide, both columns use a dark blue gradient over clear Liquid Glass on macOS 26 and later, or over system menu material on earlier versions.

The active row brightens while its panel is open. Terminal uses two-point gaps between panels and three-point corners. Other themes keep an eight-point gap. Longer lists scroll. Nested panels align with their target and shift up to fit the screen. Press Escape to close the menu.

The main menu and flyouts share one click-through backdrop. The blur stays at full strength between columns, then fades over 132 points beyond the panels. The same mask varies the blur radius and opacity where AppKit supports it. A separate neutral shadow softens the edges. The app falls back to a masked Gaussian blur if the variable filter is unavailable and keeps the system material for Reduce Transparency or unfamiliar layer structures.

The centered M opens **Tools**, **Settings…** and **Quit Mino**. Tools contains Activity Monitor, Console, Terminal, Disk Utility, System Information, Network Settings and Battery Settings. Right-click or Control-click the readout for the same menu. Reopening the app opens its dropdown if macOS places its readout under the hidden-items chevron.

## Measurements

One three-second timer drives the menu bar. CPU comes from Mach, network rates from 64-bit physical interface counters, and GPU utilization from the Apple graphics driver. MEM shows the complement of the system's available-memory percentage. The second memory ring breaks down application, wired, and compressed memory. Battery changes arrive through IOKit notifications. The timer pauses while the display or Mac sleeps.

Memory, swap, and process footprints follow the Mac's RAM scale, with 1,024 MB per GB. Disk capacity and throughput use decimal units. System disk counters and swap history use the same three-second timer. Each direction of a transfer graph has its own scale.

Opening the combined menu starts a serial worker for processes, M4 Max clocks, temperatures, fans, display swaps, APFS storage, and connected AirPods batteries. Per-process CPU is a percentage of the Mac's total active CPU capacity. FPS combines display swaps across the connected displays. Missing measurements appear as a dash, including CPU sensors that return calibration offsets while their cluster sleeps.

Mino reads disk capacity, free space and Data volume usage directly from the filesystem. It asks macOS for a purgeable space estimate separately, with at most one request in flight. When the estimate is less than a minute old, Free includes that space and Used excludes it. Otherwise, the disk panel shows the filesystem readings and a dash for Purgeable. Network volume sizes come from cached mount statistics. Reading these sizes does not contact the file server.

The battery overview uses the maximum capacity percentage reported by macOS. Its health panel shows full charge capacity in mAh. Per-process watts are estimates from CPU, GPU, and neural engine energy changes in [macOS resource accounting](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/coalition.h). Using Significant Energy shows up to three regular apps drawing at least 0.1 W in the sample. System services also appear in the separate process list. Mino prepares energy and disk rankings as the menu opens and refreshes them while those sections are active.

Flyouts open immediately using the most recent sample. Hardware scans run separately. The first sample establishes a baseline for rates. An independent follow-up sample runs after 300 ms even if the pointer moves across rows. A tilde on a temperature means the sensor is currently silent and the last valid reading is at most 30 seconds old. These fallback values never enter history. The first menu snapshot can reuse readings from the previous ten seconds. The menu pings `1.1.1.1` up to once every 30 seconds while open. The network panel reads interface configuration, Wi-Fi statistics from CoreWLAN, VPN connection time, and per-process rates from nettop. It requests the public IP and country for each available IP family from Cloudflare over HTTPS. The battery health and Bluetooth helpers run on demand.

The short detail charts retain 89 samples. The five-minute interval uses 100 three-second buckets in memory. The longer charts average observations into fixed-size buckets for five time windows from one hour to 30 days. Menu bar metrics, disk activity, and swap accumulate while the display is awake. With the menu closed, the same timer schedules available storage and CPU temperature readings on a background queue about every 15 seconds. Mino reads the full sensor list when you open the menu and refreshes it while viewing Thermals or Battery. Mino saves the five longer ranges locally every 15 minutes and on normal quit. It keeps the original `~/Library/Application Support/Stats Menu` folder so existing charts carry over.

Battery history also uses power notifications while the display sleeps. On launch and after a pause of at least 30 seconds, Mino checks the Mac’s local power log in the background for missing charge levels, power sources and charging states from the past day. It preserves existing samples. The log is optional and its format can change with macOS.

The battery overview and expanded history each use 96 bars. Green strips under the graph mark intervals with observed charging. The expanded history also shows a blue stripe for external power and dashes for an unknown power source. Lighter bars interpolate gaps of up to a day between known readings. Estimates appear only in the chart. Longer gaps and periods outside the available history stay blank.

Screen On Usage shows the current clock hour and the preceding 23 hours, independent of the level chart's range. Mino reads hourly display-on totals from the local power log on a background queue while Battery is open, at most once per minute. The current hour may lag until macOS updates its totals. If the log is unavailable, Mino shows that status instead of estimating usage.

The app uses AppKit, Core Text, Metal, IOKit, System Configuration, and the system IOReport library. The hardware readers follow the SMC and IOReport interfaces used by [macmon](https://github.com/vladkens/macmon) and the [M4 sensor map in Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift).
