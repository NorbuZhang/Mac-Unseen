# Mac Unseen

[简体中文](README.zh-CN.md) · [Download](https://github.com/NorbuZhang/Mac-Unseen/releases) 

See what your Mac is doing—from CPU and memory usage to battery details, temperatures, and sensors macOS usually keeps out of sight. Built with SwiftUI for Apple Silicon Macs.
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/399db89c-7fd7-44db-b399-9a263c87b349" />


## What you can see

- **Chip power breakdown.** Open Live Power in the sidebar or press ⇧⌘P to compare CPU, GPU, ANE, DRAM, memory controller and chip power in watts. Each plot shows the peak over the selected range. Hover to compare the same instant. Expand Chip power in the menu bar overview to pin individual readings. Readings appear after two samples without enabling hidden sensors. Chip total excludes devices such as the display. Available counters depend on the chip and macOS version.
- **Overview and menu bar.** Hover over a chart to compare CPU, GPU and memory at the same instant. Pin several readings to the menu bar in the order you want. Press ⌘K to find a page.
- **Performance and processes.** Switch between Board and Focus. Check individual cores, memory pressure, swap activity, disk I/O and network traffic. Sort apps and processes by CPU usage, CPU time, thread count or network transfer rate. The Network tab reads local process summaries from macOS only while visible. Byte totals can fall when connections close.
- **Power and hardware.** Check battery health, charge capacity, power, temperatures and fan speeds. Use Fan speed check to record brief changes in actual and target RPM. Explore Wi-Fi, USB-C ports and connected devices. Supported MacBooks show port locations on a diagram. Storage shows lifetime NVMe reads and writes separately from activity since boot.
- **Sensors and flight.** Explore lid angle, ambient light and color temperature, motion and trackpad contacts. In Motion & Vibration, click the attitude indicator and press Space to fly. Steer with the arrow keys or drag. Press L to approach a runway or return to free flight. Keyboard and pointer controls work without motion sensor access.

New chart samples appear on the right. Gaps in sampling stay visible. The dashboard keeps updating while part of the window is visible, even when another app has focus. When hidden, it records only the charts enabled for background sampling. Motion and trackpad sampling while inactive require separate opt-in. Set intervals and history limits in Settings. Chart history stays in memory until you quit.

Some readings use undocumented Apple interfaces, so availability varies by model and macOS version.


<details>
<summary>More screenshots </summary>

<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/a6d85635-5880-48a0-8817-b185f3c3e2d7" />

<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/a82b2eef-139c-4ddc-9db8-67b8d07bd2aa" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/84d9dd3e-eed6-4cd9-a40b-6d293b334c5b" />

<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/65e3f46b-f932-4233-b339-2d6639ce80a7" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/6919a907-fcdc-468a-923e-e402ab414e23" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/2de28a54-9f80-4c68-9c5d-8bad7fe15db0" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/729cc1bd-13a1-42af-ab88-cba6157b3663" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/0225c727-c16d-4114-ac1f-c489d673e991" />

</details>

Install or upgrade

**Mac Unseen** requires **Apple Silicon and macOS 15 or later**.

1. Download `Mac.Unseen.zip` from [Releases](https://github.com/NorbuZhang/Mac-Unseen/releases). The app uses the matching `.sig` file for in-app updates. For a manual installation, the ZIP is all you need.

| Build | Which to choose |
| --- | --- |
| Standard | Smaller download. Uses an installed Python 3 for advanced sensors. |
| Python Runtime | Includes Python. Choose this if you do not have Python or are unsure. |

2. Quit any older copy, unzip the download and move `Mac Unseen.app` to Applications. If you’re upgrading from 0.2.2 or earlier, replace the old copy manually this time. You’ll need to set your preferences again.
3. Open Mac Unseen. This build is not notarized by Apple. If macOS blocks it and you trust the download, go to **System Settings → Privacy & Security**, find the message for Mac Unseen, click **Open Anyway** and confirm.

<img width="265" height="290" alt="image" src="https://github.com/user-attachments/assets/42c05292-a2bb-4aca-b941-195d020b4308" />

<img width="1442" height="940" alt="image" src="https://github.com/user-attachments/assets/7648f782-7a78-4478-b6da-64da43eda9cc" />

## Permissions and privacy

Basic monitoring works without Python or administrator access. Some readings depend on your Mac model and macOS version.

- **Hidden sensors** use an installed Python 3. Choose **Enable Hidden Sensors** in Overview and approve the macOS prompt. The collector does not install a persistent service.
- **Storage** tries to read internal SSD counters without administrator access first. If the device restricts access, you can try the authorization option. A dash means the reading is unavailable.
- **Fan control** requires separate approval to install a local service. Applied settings stay in effect after you quit. Updating the app does not replace an installed fan service. Check the Fans page for a service update.
- **Wi-Fi** may require Location permission to display the network name. Hardware readings stay on your Mac. Update checks contact GitHub without sending sensor data.

## Build and contribute

Use Xcode with Swift 6.2 or newer. See [BUILDING.md](BUILDING.md) for the required build inputs and packaging instructions.

```sh
swift build -c release
swift test
scripts/build_app.sh
```

[Report an issue](https://github.com/NorbuZhang/Mac-Unseen/issues) or use **Buy me a coffee** in the app to support development.

Copyright © 2026 [Xuanyu Zhang](https://github.com/NorbuZhang/Mac-Unseen). Original code is licensed under [MPL-2.0](LICENSE). Third-party components retain their own licenses. See [credits](Resources/Attributions.txt) and [source distribution](OPEN_SOURCE_COMPLIANCE.md).
