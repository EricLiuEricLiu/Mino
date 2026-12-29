# How Mino measures your Mac

[Back to Mino](../README.md)

## When a reading is missing

A dash means Mino has no reliable value for that sample. An idle CPU cluster can stop reporting temperatures, and different Mac models expose different sensors. A temperature marked with `~` is the last valid reading, at most 30 seconds old. Mino leaves those fallback values out of history.

Rates need two observations. When you open the dashboard, Mino can reuse details collected in the previous ten seconds while a background worker takes a fresh sample. It schedules a second sample 300 milliseconds after the first for clock speeds, process activity, and frame rates. Moving across rows keeps that second sample scheduled.

## Sampling and history

| When | What Mino collects |
| --- | --- |
| Every 3 seconds while awake | CPU, GPU, memory, network traffic, disk activity, and swap |
| About every 15 seconds with the dashboard closed | Available storage and CPU temperature |
| When the dashboard opens | Process rankings, hardware counters, sensors, disks, and connected accessory batteries |
| While inspecting a section | Additional readings such as per-process network rates, battery health, or the full sensor list |

The three-second timer pauses when the display or Mac sleeps. Battery notifications can still arrive while the display sleeps.

The five-minute chart keeps 100 three-second intervals in memory. Longer charts average samples into 160 intervals for each window of **1 hour**, **12 hours**, **1 day**, **7 days**, and **30 days**. A brief peak can look smaller when you zoom out. Mino saves those five ranges every 15 minutes and on normal quit in `~/Library/Application Support/Stats Menu/History.plist`.

[Sampling loop](../Sources/main.m) · [History storage](../Sources/History.m)

## CPU, GPU, and memory

- **CPU** comes from Mach counters. Mino divides each process’s CPU time by the Mac’s total active CPU capacity. A process keeping one of ten active cores busy would show about 10%.
- **GPU** utilization comes from the Apple graphics driver. Frame rate counts display swaps across connected displays, so it can exceed the refresh rate of a single display.
- **MEM** estimates pressure by subtracting the kernel’s available-memory percentage from 100. If that value is unavailable, Mino uses the wired and compressed share of physical memory. The second gauge shows the share of RAM occupied by apps, wired memory, and compressed memory, so the percentages can differ.
- **Units** follow a binary scale for memory, swap, and process footprints (1,024 MB per GB). Disk capacity and transfer rates use decimal units.

[System counters](../Sources/Sampler.m) · [Process accounting](../Sources/Details.m)

## Battery

**Charge history.** Green strips below the bars mark observed charging. In the expanded history, blue marks external power and dashes indicate an unknown power source. A plugged-in Mac can be running on external power while charging is paused.

Mino uses IOKit power notifications. On launch and after a pause of at least 30 seconds, it looks for missing samples in the local macOS power log, going back at most one day. Existing observations take priority. Lighter bars bridge gaps of up to a day between known levels. These estimates appear only in the chart. Longer gaps stay blank.

**Screen On Usage** covers the current clock hour and the previous 23 hours, regardless of the charge chart’s range. While the Battery panel is open, Mino checks hourly totals in the local power log at most once per minute. The current hour can lag. If the log is unavailable, Mino shows that status. Its format and availability vary by macOS version.

**Battery Health** shows the maximum capacity percentage reported by macOS. Hover over it to see full charge capacity in mAh, cycle count, and adapter details when available. Hover over connected AirPods for individual battery levels.

**Using Significant Energy** lists up to three regular apps drawing an estimated 0.1 W or more during the sample. Mino estimates watts from changes in CPU, GPU, and Neural Engine energy in [macOS resource accounting](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/coalition.h). The process list can also include system services.

**Alerts** start after the first observed change. If the battery crosses several thresholds in one update, only the most urgent alert appears. Alerts follow the pointer’s display and respect Reduce Motion.

[Charge and screen history](../Sources/History.m) · [Alert thresholds](../Sources/BatteryAlert.m)

## Network

Mino reads 64-bit counters on active physical Wi-Fi and Ethernet interfaces, avoiding duplicate VPN traffic. The dashboard shows download speed. The menu bar rounds both directions to whole numbers, and the detail panel shows more precision. Each direction has its own chart scale.

Hover over an interface for connection details. Mino uses CoreWLAN for Wi-Fi statistics, System Configuration for VPN status, and `nettop` for per-process traffic.

Two features contact Cloudflare.

- **Latency** sends a single ping to `1.1.1.1` at most once every 30 seconds while the dashboard is open. This includes theme previews.
- **Public address** uses an ephemeral HTTPS session when you open Network. Mino requests `/cdn-cgi/trace` from `1.1.1.1` for IPv4 and `2606:4700:4700::1111` for IPv6 when each family is available. It reads the IP address and country code from the response. Within the same dashboard session, Mino reuses the result for up to ten minutes unless local addresses change.

[Interface and address lookup](../Sources/NetworkDetails.m) · [Latency check](../Sources/Details.m)

## Storage and thermals

**Storage** shows available space. Mino reads capacity and free space from the filesystem, then asks macOS separately how much space it can reclaim. When the estimate is less than a minute old, **Free** includes purgeable space and **Used** excludes it. If the estimate expires, Mino shows filesystem values and a dash for **Purgeable**.

Hover over a volume for a capacity breakdown. Click its ring to open the volume in Finder. Mino reads network volume sizes from cached mount statistics. Hover over the activity graph for read and write history.

**Thermals** shows CPU temperature in the overview. Hover over individual temperature and power readings to see their history. The hardware reader uses SMC and IOReport interfaces also used by [macmon](https://github.com/vladkens/macmon) and the [M4 sensor map in Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift).

On the larger charts, green indicates charging, more free space, or cooling. Red or orange indicates draining, less free space, or warming. A color change shows the direction of the trend, independent of any alert threshold.

[Hardware reader](../Sources/Hardware.m) · [Chart rendering](../Sources/TideGraph.m)
