<p align="center">
  <img src="docs/images/mino.png" width="104" height="104" alt="">
</p>
<h1 align="center">Mino</h1>
<p align="center">
  A native macOS system monitor that fits in two lines of your menu bar.
</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="#dashboard">Dashboard</a> ·
  <a href="#themes">Themes</a> ·
  <a href="#menu-bar">Menu bar</a> ·
  <a href="#privacy">Privacy</a>
</p>

![Mino in Tide with the menu bar readout, seven live metrics, and an expanded GPU chart and process list](docs/images/dashboard.jpg)

Watch network speeds, CPU, GPU, memory pressure, and battery life while you work. If CPU usage spikes, click the readout and hover over **CPU** to see when it started and which processes are busy now.

## Install

Mino targets **macOS 13 or later**. Build it with Xcode or Command Line Tools that include the **macOS 26 SDK or later**. The sensor map is tuned for a 14-core M4 Max MacBook Pro. Some readings may be unavailable on other Macs.

```sh
git clone https://github.com/EricLiuEricLiu/Mino.git
cd Mino
make install
open "$HOME/Applications/Mino.app"
```

Look for the readout in the menu bar. Mino runs without a Dock icon. To start it at login, run `make login`. You can change this later in **System Settings → General → Login Items & Extensions**.

<details>
<summary>Updates, developer commands, and troubleshooting</summary>

Quit Mino from its menu before updating. In the repository, run the following commands to keep your settings and login preference.

```sh
git pull --ff-only
make install
open "$HOME/Applications/Mino.app"
```

| Command | What it does |
| --- | --- |
| `make test` | Builds and runs the test suite. |
| `make run` | Opens the development build from `build/Mino.app`. |
| `make install` | Builds, signs locally, and copies Mino to `~/Applications`. |
| `make login` | Installs Mino and registers the app itself as a login item. |
| `~/Applications/Mino.app/Contents/MacOS/Mino --login-status` | Checks whether login is enabled. |

If signing fails with `resource fork, Finder information, or similar detritus not allowed`, try a fresh clone in a local folder outside iCloud Drive. Synced folders can add Finder metadata to the app bundle during the build.

If the menu bar is too crowded to show Mino, open `~/Applications/Mino.app` again to bring up the dashboard.

</details>

## Dashboard

**Hover** over a row or tile to open its details. **Click** to pin the panel while you move around, then click the same metric to unpin it. Press <kbd>Esc</kbd> to close the dashboard.

Choose **5m**, **1h**, or **24h** above the chart. Hover over the chart for up to **30 days** of history.

| Metric | What to look for |
| --- | --- |
| CPU | Per-core activity, the busiest processes, load averages, and uptime |
| GPU | Frame rate, clock speed, temperature, memory budget, and process activity |
| Memory | Pressure, app footprints, compressed memory, paging, and swap |
| Network | Upload and download rates by process, latency, IP addresses, and Wi-Fi details |
| Battery | Charge history, screen time, energy use, battery health, and connected AirPods |
| Storage | Available and purgeable space, disk activity, and mounted volumes |
| Thermals | Sensor history, fan speed, power draw, voltages, and clock speeds |

Click the **M** below the dashboard or right-click the readout for **Settings…**, **Tools**, and **Quit Mino**. Tools opens Mac utilities such as Activity Monitor, Console, and Disk Utility.

## Themes

Open **Settings…** and hover over a theme to preview the live dashboard. Move away to return to your saved theme, or click to save the new one and keep the dashboard open. Press <kbd>Esc</kbd> to dismiss the preview.

**Tide**, shown above, uses blue Liquid Glass on macOS 26 and system menu material on earlier versions. Compare the same sample readings in **Orbit**, **Folio**, and **Terminal** below.

| Orbit | Folio | Terminal |
| :---: | :---: | :---: |
| ![Orbit with circular gauges and violet tiles](docs/images/orbit.jpg) | ![Folio with numbered rows and fine charts on ivory paper](docs/images/folio.jpg) | ![Terminal with green meters on a dark background](docs/images/terminal.jpg) |

## Menu bar

Choose a preset or set up your own layout. The preview in Settings uses your live readings. Switching themes keeps your layout intact.

![Five menu bar presets and the Combined layout, all showing the same sample readings](docs/images/layouts.png)

- **Separate** lets you choose a name and bar, name and number, or bar and number for each of CPU, GPU, and memory.
- **Pairs** stacks two readings per column. **Combined** fits CPU, GPU, and memory into one column labeled C, G, and M.
- **Network** offers short or full units. **Battery** shows time, percentage, or both.
- Hide any reading without removing it from the dashboard. Hide all five and the **M** stays in the menu bar.

## Battery alerts

![Yellow, orange, and red low-charge alerts, a blue unplugged alert, and a green fully charged alert](docs/images/alerts.png)

Mino shows a five-second alert when charge drops below **20%**, **10%**, or **3%**, when you unplug before reaching 100%, or when charging finishes. Alerts appear in the center of the screen and let clicks pass through, even with the battery readout hidden.

## Privacy

Mino saves chart history locally in `~/Library/Application Support/Stats Menu/History.plist`. The original folder name keeps earlier recordings available after updates.

- Opening the dashboard, including a theme preview, can ping `1.1.1.1` to measure latency, at most once every 30 seconds.
- Opening **Network** requests your public IP address and country from Cloudflare over HTTPS for each available IP family.

See [How Mino measures your Mac](docs/measurements.md) for sampling intervals, battery history, network requests, and help interpreting missing readings.
