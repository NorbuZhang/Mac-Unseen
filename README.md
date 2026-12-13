# Mac Unseen

[简体中文](README.zh-CN.md) · [Download](https://github.com/NorbuZhang/Mac-Unseen/releases) 

See what your Mac is doing—from CPU and memory usage to battery details, temperatures, and sensors macOS usually keeps out of sight. Built with SwiftUI for Apple Silicon Macs.
<img width="2784" height="1744" alt="image" src="https://github.com/user-attachments/assets/3a8576d3-ebe8-4f8d-be78-18dd95f27344" />

## What you can see

- **Performance:** Check memory pressure, disk I/O, and network throughput. Search and sort apps or processes by CPU and GPU usage, memory changes, disk transfer rates, and swap-ins.
- **Battery and power:** macOS battery health, full-charge capacity, Qmax, cycle count, cell readings, charging power, and available MagSafe firmware details. Health and capacity ratios are shown separately.
- **Hardware:** temperatures, fan speeds, storage health, Wi-Fi, ports, and connected devices. USB-C ports show their capabilities when idle. Connect a cable to see its rated speed or, if unavailable, the current link. Specifications sit alongside live readings. Software and system reports are searchable.
- **Sensors:** motion, vibration, lid angle, ambient light, and trackpad contacts. There are a few extras to discover, including a lid-powered accordion.

Check live readings in the menu bar or rearrange cards on each page. The toolbar gear lets you set sampling intervals and history limits for **19 charts**. By default, CPU, GPU, and memory usage are sampled every 5 seconds in the background. History stays in memory until you quit. Standard Design is the default. Switch to Accent Design from the toolbar palette.

Some readings use undocumented Apple interfaces, so availability varies by model and macOS version.


<details>
<summary>More screenshots </summary>

<img width="1392" height="872" alt="image" src="https://github.com/user-attachments/assets/8b7923a3-66bd-47d6-9261-77bd0c9f99ad" />

<img width="1392" height="872" alt="image" src="https://github.com/user-attachments/assets/bbf40656-e2a6-484b-b5f9-8a29e110c613" />

<img width="1392" height="872" alt="image" src="https://github.com/user-attachments/assets/6d325ef1-b473-4f6c-b6e3-2c3a7ba6ca9b" />
<img width="1392" height="872" alt="image" src="https://github.com/user-attachments/assets/e3cb0d3d-c2f2-4ef5-a59c-a54cabe87b70" />
<img width="1392" height="872" alt="image" src="https://github.com/user-attachments/assets/9c110b3f-f788-44b4-8125-9535eb42b858" />
<img width="1392" height="872" alt="image" src="https://github.com/user-attachments/assets/b1cba723-51e4-4b51-bce2-9ae0b863c348" />


</details>

## Download and run

Requires **Apple Silicon and macOS 15 or later**. Download a ZIP from [Releases](https://github.com/NorbuZhang/Mac-Unseen/releases), unzip it, and move the app to Applications.

| Build | Which to choose |
| --- | --- |
| Standard | Smaller download. Uses an installed Python 3 for advanced sensors. |
| Python Runtime | Includes Python. Choose this if you do not have Python or are unsure. |

Basic monitoring does not need Python. These builds are not notarized; if macOS blocks the first launch, go to **System Settings → Privacy & Security → Open Anyway**.

Most readings need no administrator access. Choose **Enable Hidden Sensors** when you want advanced sensor, fan, power, or full NVMe SMART readings, then approve the macOS prompt. Wi-Fi network names may also need Location permission.

## Running the App

If you download a built app, unzip it and move `Mac Unseen.app` to `Applications` if you want to keep it installed or run it directly.

Because community builds may not be notarized, macOS can block the first launch. If that happens:

<img width="265" height="290" alt="image" src="https://github.com/user-attachments/assets/42c05292-a2bb-4aca-b941-195d020b4308" />

1. Open `System Settings`.
2. Go to `Privacy & Security`.
3. Scroll to the security message for Mac Unseen.
4. Choose `Open Anyway`, then confirm the next launch prompt.
<img width="1442" height="940" alt="image" src="https://github.com/user-attachments/assets/7648f782-7a78-4478-b6da-64da43eda9cc" />

You can also try right-clicking the app and choosing `Open`, but newer macOS versions may still ask you to approve it in `Privacy & Security`.

Most basic pages work without administrator access. Hidden sensors, fan telemetry, SMC power data, and full internal NVMe SMART data need an administrator prompt because macOS does not expose those readings through ordinary public APIs. In the app, choose `Enable Hidden Sensors` and approve the macOS prompt when it appears.

Wi-Fi SSID display may also require Location permission. macOS treats the current Wi-Fi network name as location-sensitive data. Mac Unseen only shows it locally.

## Privacy

Hardware readings stay on your Mac. The app does not upload telemetry or change fan speeds, power limits, or brightness. The advanced collector runs after authorization and does not install a persistent service.

## Build from source

Use Xcode with Swift 6.2 or newer:

```sh
swift build -c release
swift test
```

To package an app, first extract the release's `Mac-Unseen-0.2.0-build-inputs.tar.xz` at the repository root, then run `scripts/build_app.sh`. See [BUILDING.md](BUILDING.md) for dependencies and the Python Runtime build.

## Feedback and credits

Found a bug or have an idea? [Open an issue](https://github.com/NorbuZhang/Mac-Unseen/issues). If you would like to support development, **Buy me a coffee** in the app offers WeChat, Alipay, and PayPal.

Mac Unseen's original code is licensed under [MPL-2.0](LICENSE). Third-party components retain their own licenses; see [attributions](Resources/Attributions.txt) and [source-distribution notes](OPEN_SOURCE_COMPLIANCE.md).
