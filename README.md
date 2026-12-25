# Pulse

**[Try the interactive Pulse demo →](https://pulse-mac-seven.vercel.app/)**

**Your Mac’s heartbeat.** Pulse is a native macOS menu bar monitor written with [Blood](https://blood-lang.org/). When your Mac slows down, point at the spike. The process list shows what was active at that moment, even if the app has since quit.

<p align="center">
  <img src="docs/pulse.png" width="464" alt="Pulse with the CPU peak selected at 10:41:36. A Swift compiler process that descended from Codex leads the list.">
  <br>
  <em>The native panel with demonstration data. The example contains no captured user activity.</em>
</p>

## Install

The universal app runs on Intel and Apple silicon Macs with **macOS 15 or later**.

### Homebrew (recommended)

The formula provides the app and the terminal command. Use the full name. The unqualified [`pulse` cask](https://formulae.brew.sh/cask/pulse) installs a different product (`com.egoist.pulse`).

Finish your inspection and quit Pulse before you switch. If you installed this project's cask, run `brew uninstall --cask cyriltovena/tap/cyriltovena-pulse` first.

```sh
brew install cyriltovena/tap/pulse && pulse --link-app
```

Open Pulse from your Applications folder, Raycast or Spotlight, or run `pulse`. The link in `~/Applications` follows upgrades. If you already use the formula, upgrade it and run `pulse --link-app` once.

The launcher verifies the signature and bundle identifier (`dev.cyriltovena.pulse`). If you have another `Pulse.app` in Applications, skip `&& pulse --link-app` and use the terminal command. The link command never replaces an existing app. The app has an ad hoc signature and no Apple notarization. macOS can block the first launch.

If another command already uses the name `pulse`, avoid overwriting it. Open this copy directly.

```sh
open "$(brew --prefix cyriltovena/tap/pulse)/libexec/Pulse.app"
```

Click the red trace in the menu bar. Select **… → Open at Login** to start Pulse when you sign in. The option starts off. If macOS requests approval, use **Login Items Settings…** in the same menu.

- Use `pulse --show` or `pulse --pin` to open the panel at launch. The pin keeps it visible when another app has focus.
- Use `pulse --version` to check the version. Run `pulse --sample` to print a summary and exit.
- To update a Homebrew installation, finish your inspection first. Quit Pulse, run `brew update`, then run `brew upgrade cyriltovena/tap/pulse`.
- To uninstall, turn off **Open at Login**, choose **… → Quit Pulse**, then run `pulse --unlink-app && brew uninstall cyriltovena/tap/pulse`.

<details>
<summary><strong>Alternative: install the app only</strong></summary>

Use `brew install --cask cyriltovena/tap/cyriltovena-pulse` for a copy in `/Applications` without the terminal command. Choose just one method. Use `brew upgrade --cask cyriltovena/tap/cyriltovena-pulse` to update or `brew uninstall --cask cyriltovena/tap/cyriltovena-pulse` to remove it.

</details>

### Release archive

Download the archive and its checksum from the same release. For version 0.1.10, use an empty folder and run these commands there.

```sh
shasum -a 256 -c pulse-0.1.10-macos-universal.tar.gz.sha256 &&
tar -xzf pulse-0.1.10-macos-universal.tar.gz &&
codesign --verify --deep --strict pulse-0.1.10-macos-universal/Pulse.app &&
open "$PWD/pulse-0.1.10-macos-universal/Pulse.app"
```

The app has an ad hoc signature and no Apple notarization. The checksum verifies the download against the release. The signature checks bundle integrity. Neither establishes a verified developer identity. If macOS blocks launch, you can build from source. Keep the app in its own folder. To remove it, turn off **Open at Login**, quit Pulse and delete that folder.

## Investigate a slowdown

1. Select **CPU**, **Memory**, **GPU** or **Network**. Choose **1m**, **5m** or **15m**. A new session shows only the history it has collected.
2. Point at the chart to preview a sample. Click or drag to hold it. **Peak** jumps to the highest visible value. The chart, four values and list share one timestamp. Live samples continue in the background.
3. Press **←** or **→** to move one sample. Hold **Shift** to move ten. Switch metrics to compare the same instant.
4. Click a row to inspect that process across time. Check its parent, children, ports or transfer rates. **Back to list** keeps the selected time.
5. Click **Back to live** or press **Space**. **Esc** leaves search, detail or history, then hides the panel.

Press **⌘F** to filter by name or process ID (PID). **Return** keeps the filter and restores timeline keys. **Esc** in the field clears it. Click a column heading to sort. Click it again to reverse the order. Missing values stay last.

### Processes and agents

**All** lists processes with readable counters. **Tree** shows the visible parent chain. Each row shows only that process’s own use. **Agents** includes recognized executables and their visible descendants. Its count covers the recognized executables.

Pulse recognizes `codex`, `claude`, `cursor-agent`, `opencode`, `gemini`, `aider` and `copilot` by exact executable name. A **via** label requires a visible parent chain in that sample. Pulse never guesses from a generic runtime such as Node or Python.

**Caution:** Stopping a process can discard unsaved work. **Force Kill** gives the process no chance to clean up.

Click **Stop** on a live process row or in its detail view. Check the name, PID and parent. Choose **Cancel**, **Quit Process** (`SIGTERM`) or **Force Kill** (`SIGKILL`). A process can ignore the quit request. Pulse checks the user and start time and uses a kernel audit token to prevent signaling a reused PID. It refuses protected or stale targets. Actions apply to one process. History, app groups, containers and Pulse itself have no stop action.

### CPU, memory and GPU

- **CPU** shows the busy fraction of all logical cores. One fully occupied core on a 14-core Mac is about 7.1%. Process CPU uses the same denominator. The visible-process subtotal and the system chart use separate counters. Click **cores** for each core’s history. Select a core to see user, system and idle time. E and P mark efficiency and performance cores when available.
- **Memory** estimates use from internal, wired and compressed pages, less purgeable pages. Process memory is the physical footprint that macOS reports. The process values do not sum to system memory.
- **GPU** shows the busiest reported device. **GPU detail** shows device history, renderer, tiler, memory and core count where the driver supplies them. The driver may omit individual core loads. Process GPU time is measured in milliseconds per second. Parallel work can overlap, so the sum can exceed 1,000 ms/s. A driver-only client without a verified process identity is read-only.

### Network

**Traffic** ranks apps or individual processes by **Down** or **Up**. Pulse groups processes that share an app bundle identifier. A search for one helper still shows the full measured app total. Click a group to see its member processes. Choose **Processes** to see PIDs.

The chart adds downloads and uploads on active Wi-Fi and Ethernet (`en`) interfaces. It excludes loopback, bridges and tunnels. The table uses external TCP and UDP counters from macOS `nettop`. These counters have different coverage and sampling times. App totals can differ from the chart. The first observation, a counter reset or an unmatched identity cannot supply a rate.

**Ports** lists TCP listeners and unconnected, bound UDP sockets. Select **All**, **TCP** or **UDP**. Search by app, PID, port or binding. Combine terms such as `tcp :443` for an exact port or `pid:1234` for one process. Click **Port** to reverse the order.

**Loopback** means a local address. **All IPs** means a wildcard address. **One IP** means a specific address. A binding does not establish external reachability. Pulse reads socket metadata without probes. The footer reports coverage. Permissions, rapid changes and a 40 ms scan budget can limit it.

### Local Docker

Docker starts off. Select **Docker → Monitor local Docker** to include future samples. The menu saves your choice. Queries can keep a virtual machine awake.

Pulse uses the local Docker Engine API (v1.44) through `/var/run/docker.sock`, `~/.docker/run/docker.sock` or `~/.orbstack/run/docker.sock`. It refreshes the list about every five seconds and requests one-shot stats for up to 24 containers per sample within a combined 150 ms budget. It ignores remote contexts.

**100% container CPU is one guest core.** Memory excludes inactive file cache where available. Do not add these readings to Mac process use. The main chart always shows the Mac.

## Check for updates

In a build with Transfusion, open **…** or right-click the menu bar trace. Choose **Check for Updates…**. Pulse shows the installed version and the latest stable release notes as plain text. **View release** opens that exact tag in the [Pulse repository](https://github.com/cyriltovena/pulse/releases).

**Back** or **Esc** cancels a pending manual check and returns to the same sample. The menu bar and live history continue to update. If you leave Pulse to read the release in your browser, reopen the panel to resume your inspection.

- **Install update** appears only for a verified upgrade. Transfusion checks the Homebrew receipt, app, pin and locally available version. Only Homebrew can upgrade its formula or cask. An unknown source, pinned install, stale tap or plain archive keeps the release link.
- **Install future updates automatically** starts off. Enable it on a verified offer for checks at launch and about once a day while Pulse runs. Pulse waits to start an installation while you inspect a sample, process, CPU, GPU or stop request.
- Choose **… → Turn Off Automatic Updates** to cancel a pending automatic check and stop future automatic updates. A manual check or an installation in progress continues.
- **Restart clears in-memory history.** Finish your inspection first. Choose **… → Update Ready to Restart… → Restart Pulse** when you are ready. If a Homebrew restart is cancelled, choose **Restart Pulse** again. A later ordinary quit will not relaunch Pulse.

If Pulse cannot check Homebrew, **View release** still opens the verified release page. Pulse does not change tap trust. If GitHub limits a request, Pulse shows the wait time when available. Choose **Retry** after that delay. Pulse does not schedule a retry.

## Permissions and privacy

Run Pulse as your normal user. It asks for no administrator rights, Accessibility, Screen Recording or Full Disk Access. macOS can hide counters and restrict process actions. Optional Docker access requires permission to use the local socket. macOS controls login item approval.

A dash means a reading is unavailable. Pulse breaks the trace across missing data and intervals longer than 1.5 seconds. New processes need consecutive observations for rates. Very short tasks can escape detection. A simultaneous spike alone does not establish cause.

History stays in memory. An inspected view holds its snapshot until you return to live data or hide the monitor. Closing the update view preserves the snapshot. Quitting discards all history. Pulse uses executable and app metadata for labels. It does not collect process arguments or environments. It discards Docker list payloads after extracting IDs. It retains no network addresses, destinations or packet contents. It sends no telemetry.

Pulse contacts the public GitHub releases API only for a manual check or after you enable automatic updates. It compares versions locally. The request sends no history, process names, credentials or installed version. For a newer release, Transfusion can query the matching local Homebrew installation. An approved upgrade uses that provider's network access.

## Build and test

Use a logged-in Apple silicon Mac with Xcode Command Line Tools, a Metal-capable GPU and [Blood 0.0.23](https://github.com/anomalyco/blood/releases/tag/v0.0.23). The default compiler is `~/.blood/bin/blood`. Set `BLOOD` to override it. The first build resolves the pinned `motion`, `transfusion` and `semver` packages.

```sh
export BLOOD_TOOLCHAIN=0.0.23
make test
make run
```

The local app is `build/Pulse.app`. Quit it before you reopen a new build. The tests run on the build Mac. To check a release on Intel, run `Pulse.app/Contents/MacOS/Pulse --sample` from the extracted directory and check the menu bar and chart labels.

- `make test` runs Blood tests, a real sample and native AppKit tests. Tests use loopback sockets and signal only disposable child processes. A test service exercises login settings without registration. Offline Transfusion fixtures simulate provider checks, installation, failures and relaunch. `make test-update-quit` exercises real AppKit termination in disposable test processes with isolated preferences.
- `make test-updates` also fetches real Pulse release metadata from GitHub. It exercises the update panel with older and current version inputs and saves the native views in `build/updates/`. It does not install anything.
- `make demo` renders the CPU and traffic examples in `build/demo/`. Only the test executable contains the demonstration data.
- `make capture` records native test views in `build/` after about 32 seconds. **These captures contain real process names, IDs and open ports.** Review them before sharing.
- `make release` runs the tests and creates a versioned archive and SHA-256 checksum in `dist/`. It verifies the extracted bundle, architecture, signature, version and sample command.

## How it works

Pulse's application code is written in Blood. [The entry point](entry.blood) starts AppKit or runs the `--version` and `--sample` commands. [The class registry](runtime.blood) uses the Objective-C runtime to register native views, the panel and the application delegate. Blood calls AppKit with `@objc` and `@objc_super`. AppKit calls back into Blood with `@c_fn`. The panel uses native glass on macOS 26 and later, with a visual effect view on earlier systems.

[The update view](updates.blood) shares one [Transfusion](https://github.com/cyriltovena/transfusion) updater across AppKit callbacks. Transfusion uses Blood to build GitHub requests, check responses and Homebrew receipts, and apply update policy. Its macOS bridge handles HTTPS, file access and installation. [Pulse](updater.blood) owns consent and checks the inspection state before restart. Only the matching [`applicationWillTerminate:`](application.blood) callback can approve a Homebrew relaunch, after a final inspection check. With automatic updates off, Pulse has no idle update timer.

The universal Homebrew archive contains no Sparkle framework or installer plug-in. A direct build needs a separate ZIP with the matching signed Sparkle framework, Transfusion plug-in and signed feed. Follow the [Transfusion direct-app instructions](https://github.com/cyriltovena/transfusion/tree/v0.1.0-alpha.9#release-automation-for-direct-apps) in a separate staging directory. Never add those components to the tap archive.

[A serial worker](queue.blood) reads Mach, process, network and IOKit counters about once per second. Each [history frame](frame.blood) keeps its measurements and process identities together. The main thread holds a snapshot when you inspect a spike. Blood uses `std.slice.partition_point` to find nearby samples, `std.slice.sort_by_key` to rank processes and `std.json.Cursor` to read local Docker statistics.

[A separate Blood tool](tools/icon/main.blood) runs the Metal shaders at build time to create the icon, heart frames and liquid chart texture. The `motion` package sets the beat and recoil. Core Animation interpolates between samples. The heart responds to the selected activity, with CPU as the source in Memory. History and Reduce Motion disable the animation. There is no continuous render loop.

The [native tests](tests/Tests.m) use Objective-C to exercise the same Blood classes from a separate test library. They compare method signatures with AppKit and [system record layouts](tests/SDK.h) with the macOS SDK. The app bundle excludes the test library, test fixtures and artwork tool.

## License

[MIT](LICENSE) © 2026 Cyril Tovena. Transfusion shares this license and copyright notice. See the [Blood license](third-party/blood/LICENSE), [third-party notices](third-party/blood/THIRD-PARTY-NOTICES.md) and [Unicode license](third-party/blood/UNICODE-LICENSE.txt). The system supplies the symbols and app icons in the interface.
