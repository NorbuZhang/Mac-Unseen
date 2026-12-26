# Mac Unseen

[English](README.md) · [下载](https://github.com/NorbuZhang/Mac-Unseen/releases)

看看你的 Mac 正在做什么：Mac Unseen 是一款用 SwiftUI 开发的 Apple Silicon Mac 监测工具。你可以把常用读数固定在菜单栏，找出占用突然升高的进程，也可以看看 SSD 从出厂至今一共写入了多少数据。
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/89d02d39-5922-4f07-b280-e79aa1157cf4" />

## 能看什么

- **芯片功耗明细**　从侧栏打开「实时功耗」或按 ⇧⌘P，查看 CPU、GPU、ANE、内存、内存控制器和芯片总计的瓦数及区间峰值。悬停任一小图可对照同期读数。在菜单栏总览展开「芯片功耗」，点击图钉即可固定多项读数。无需开启隐藏传感器，采集两个样本后即可显示功耗。芯片总计不含屏幕等设备的功耗。可用项目随芯片和系统版本而异。
- **总览和菜单栏**　把指针移到曲线上，对照同一时刻的 CPU、GPU 和内存读数。菜单栏可以按选择顺序同时显示多项读数。按 ⌘K 快速查找页面。
- **性能与进程**　在「全景」和「聚焦」之间切换，查看单个核心、内存压力、Swap、磁盘读写和网络流量。进程页可按 CPU 占用、CPU 时间、线程数或网络收发速率排序。仅在「网络」标签可见时读取本机进程的流量汇总。连接关闭后，收发总量可能回落。
- **电源与硬件**　查看电池健康度、充电容量、功耗、温度、风扇转速、Wi-Fi、USB-C 接口和外设。用「转速诊断」记录风扇实际转速与目标转速的短时变化。部分 MacBook 可通过机身示意图定位接口。「存储」会把内置 NVMe SSD 的终身读写量和本次开机的读写量分开显示。
- **传感器与飞行**　查看屏幕角度、环境光、环境色温、机身运动和触控板触点。在「运动与震动」点姿态仪，按空格起飞，用方向键或拖动操控。按 L 进入降落，再按 L 返回自由飞行。键盘和鼠标操控无需体感权限。

曲线从右向左滚动，没有采样的时段保留空白。切到其他应用时，只要窗口还有一部分可见，当前页面就会继续刷新。窗口隐藏后，只记录已开启后台采样的曲线。运动和触控板在失焦后采样需要单独开启。在「设置」里可以调整采样间隔和保留时长，退出应用后曲线历史会清空。
<details>
<summary>更多截图</summary>
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/e9b717c8-6a40-4e54-b02c-97153c0a1e07" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/128aafb4-57c9-4975-bbda-c639597549e6" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/9b748901-c356-4240-babe-d73564f6b676" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/0c27fdb5-3c2a-4c60-a1c3-6029462da929" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/ee70b1a0-18b4-4723-87a4-7fba961e1d78" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/ae4eae8b-5068-40eb-a802-4a4cc485d4c7" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/b98c73ab-01b9-4a83-82c3-ac16ed2696fe" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/8492e0b8-8915-44b6-915a-1d506f60e10d" />
<img width="1283" height="875" alt="image" src="https://github.com/user-attachments/assets/30107444-c23d-4937-bbc6-e838ecf4cf84" />

</details>

## 安装与升级

**Mac Unseen 0.3.1**需要 **Apple Silicon Mac 和 macOS 15 或更新版本**。

1. 从 [Releases](https://github.com/NorbuZhang/Mac-Unseen/releases) 下载 `Mac.Unseen.zip`。同名的 `.sig` 文件供应用内更新时验证签名，手动安装只需下载 ZIP。
| 版本 | 怎么选 |
| --- | --- |
| 标准版 | 下载更小，适用于已安装Python 3的Mac。 |
| 内置 Python 版 | 自带 Python；没装 Python，或不确定有没有，选这个即可。 |
2. 退出旧版，解压后把 `Mac Unseen.app` 移到「应用程序」文件夹。**从 0.2.2 或更早版本升级，这次需要手动替换旧版。** 原来的偏好设置不会自动迁移，首次打开后请按需重新设置。
3. 打开 Mac Unseen。此版本未经过 Apple 公证。如果 macOS 拦截首次启动，确认下载来源可信后，打开「系统设置 → 隐私与安全性」，找到 Mac Unseen 的安全提示，点「仍要打开」，再按提示确认。

<img width="269" height="243" alt="image" src="https://github.com/user-attachments/assets/1b356c3d-ab7a-4569-86c3-e3a23d974f58" />
<img width="1436" height="1238" alt="image" src="https://github.com/user-attachments/assets/a1adc774-ccca-42ac-97ae-3057de35f82f" />

安装 0.3.1 后，Mac Unseen 默认每天检查一次 GitHub 正式版。自动或手动检查发现新版后，主窗口各页、设置窗口和菜单栏面板都会显示同一条横幅。关闭横幅后，这个版本不再提醒。点「更新并重启」，应用会下载更新包并验证签名。应用所在目录需要有写入权限。可以在「设置」关闭自动检查，之后仍能在「关于」里点「检查更新」。

权限与隐私

基础监测无需 Python 或管理员权限。部分读数取决于 Mac 机型和 macOS 版本。

- **隐藏传感器**使用本机安装的 Python 3。在总览点「启用隐藏传感器」，按 macOS 提示授权。采集器不会安装常驻服务。
- **存储**优先以普通用户权限读取内置 SSD 的累计数据。设备限制读取时，可以尝试授权。无法读取的数值显示为「—」。
- **风扇控制**首次启用时会单独请求授权，安装本地服务。退出应用后，已应用的风扇设置仍会生效。更新应用不会替换已安装的服务，可在「风扇」页检查服务更新。
- **Wi-Fi** 名称可能需要定位权限才能显示。硬件读数留在本机，向 GitHub 检查更新时不会上传传感器数据。

## 构建与反馈

请使用带有 Swift 6.2 或更新版本的 Xcode。构建依赖和打包步骤见 [BUILDING.md](BUILDING.md)。

```sh
swift build -c release
swift test
scripts/build_app.sh
```

欢迎[提交问题或建议](https://github.com/NorbuZhang/Mac-Unseen/issues)。想支持开发，也可以在应用里点「请我喝杯奶茶」。

Copyright © 2026 [Xuanyu Zhang](https://github.com/NorbuZhang/Mac-Unseen)。原创代码采用 [MPL-2.0](LICENSE)。第三方组件保留各自许可，详见[致谢与来源](Resources/Attributions.txt)和[源码分发说明](OPEN_SOURCE_COMPLIANCE.md)。
