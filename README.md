# Pulse

macOS 菜单栏系统监控 + 内存治理，传感器只读。本地自用版本，不联网、不收集遥测。

当前版本 **0.2.0**（2026-11-29），已在 macOS 15.8.2 / Intel G83/HS 黑苹果上编译、运行，并通过 56 项单元测试。上一版本为 **0.1.0**（2026-11-27，28 项测试）。风扇部分只做只读展示与诊断，不安装 root helper、不写 SMC/ACPI/EC；本机结论见下方“风扇与 SMC”。

## 下载（直接安装，无需编译）

[Releases](https://github.com/Sokachora/Pulse/releases) 提供打包好的 `Pulse-0.2.0-macos-x86_64.zip`（Intel / x86_64，ad-hoc 签名，**未公证**），并附 `Pulse-0.2.0-SHA256SUMS` 校验文件。**下载后解压、把 `Pulse.app` 拖到 `/Applications` 即可，不需要安装 Xcode，也不需要编译。**

首次打开若被 Gatekeeper 拦截，右键 `Pulse.app` → 打开，或在“系统设置 → 隐私与安全性”中点“仍要打开”。这是未公证的 ad-hoc 签名包，每次从浏览器下载后只需确认一次。

本发布包只提供 Intel（x86_64）架构，与 Intel 机器直接匹配；Apple Silicon 机器可通过 Rosetta 2 运行（未安装时系统会提示安装），或用下面的脚本自行构建 arm64 版本。

## 从源码构建并安装

适合想自己编译（或在 Apple Silicon 上构建 arm64 版本）的用户。需要 macOS 14+、Xcode Command Line Tools（`xcode-select --install`）、Swift 5.9+。

双击 `Install.command`，或者在终端运行：

在项目根目录运行：

```bash
bash Install.command
```

它会做两件事：

1. 用 SwiftPM 构建 `Pulse.app`（只读监控版）；
2. 把它复制到 `/Applications` 并打开（需要一次管理员密码）。

不会再编译或安装风扇 helper；如果检测到早期开发版遗留的 helper，会顺手清理掉，并清理遗留的 `/Library/Application Support/Pulse` 数据目录。

卸载：

```bash
bash Uninstall.command
```

它会清理早期开发版遗留的 helper / LaunchDaemon / socket / 日志、登录项、`/Applications/Pulse.app`、`/Library/Application Support/Pulse`（历史数据库与状态）和本 App 的 UserDefaults。

## 截图

| 概览 | CPU | 内存 |
| --- | --- | --- |
| ![](Screenshots/overview.png) | ![](Screenshots/cpu.png) | ![](Screenshots/memory.png) |
| **网络** | **能耗** | **磁盘** |
| ![](Screenshots/network.png) | ![](Screenshots/energy.png) | ![](Screenshots/disk.png) |
| **设置** | **代理** | **右键菜单** |
| ![](Screenshots/settings.png) | ![](Screenshots/proxy.png) | ![](Screenshots/menu.png) |

截图来自本机（Intel G83/HS 黑苹果）。AppleSMC 没有暴露风扇，因此能耗页显示“SMC 未暴露 / 固件中有 ACPI 风扇设备”。

## 设计文档

- [技术方案](Docs/Pulse-技术方案.md)
- [UI 方案](Docs/Pulse-UI方案.html)


## 功能

### 菜单栏

- 显示内容可选：仅图标 / CPU / 内存 / 网络 / CPU + 内存。
- 30×14 自绘模板迷你曲线，显示最近 60 个采样点；亮暗色菜单栏都能自动着色。
- Tooltip 汇总 CPU、内存、网络、温度；右键菜单使用系统默认样式：打开 Pulse、代理设置、设置、退出。导出 CSV 与复制 SMC 结果收进设置页。
- 面板打开时按设置频率采样；收起后降频；睡眠/锁屏暂停；低电量模式自动降频。

### 面板

顶部是概览 + 五个资源页，设置收进右侧齿轮，不再占用标签位；图标签名固定为 概览 / CPU / 内存 / 网络 / 能耗 / 磁盘。

- **概览**：CPU 与内存并排大字、可切换 1 分钟 / 1 小时 / 24 小时 / 7 天的持久化趋势曲线；网络卡显示接口、本机 IPv4、VPN 标签，代理开启时显示一行代理地址，下面是网络缩略曲线、磁盘容量和电池摘要；点击卡片跳到对应页。
- **CPU**：总占用与曲线、每核柱状图（Apple Silicon 上 P/E 核分色）、负载均值、用户/系统/空闲时间、进程排行。
- **内存**：压力状态、已用/总量、App/有线/压缩/缓存分段条、明细、Swap、Top 进程与固定的“释放内存”操作栏。
- **网络**：下载/上传双曲线、峰值刻度、接口类型（Wi‑Fi / 以太网 / VPN）、本机 IPv4、累计流量；底部“代理”卡片可进入二级代理页，直接编辑所选服务的系统代理。
- **能耗**：电池百分比与健康/循环、功率（标注“充电 / 放电”方向）与适配器协商功率、风扇转速与范围（只读）、CPU 温度、可展开的温度传感器列表。
- 充电瓦数取自电池侧电流 × 电压，是进入电池的功率，不是充电器输入功率；电量高时涓流会降到十几瓦。适配器一栏是 macOS 协商到的 PD 档位，120W 充电器只协商到 60W 时会显示 60W。
- **磁盘**：容量、实时读写曲线、累计 IO（IOBlockStorageDriver 差分）。
- 内存压力持续偏高时显示横幅；首次采样前显示“正在采样…”，不会把空快照伪装成 0。
- 所有页面的滚动指示条已隐藏；内容仍可用触控板或滚轮滚动，下方还有内容时底部渐隐提示，滚到底或内容本身放得下时渐隐自动消失，不会遮挡最后一张卡片。

### 连接信息

- 概览网络卡：接口类型 · 本机 IPv4；VPN 启用时显示 `VPN` 标签；系统代理启用时显示“代理 host:port”，未启用时整行不占位。
- 网络页明细：本机地址、代理类型与地址（HTTP / HTTPS / SOCKS / PAC / 自动发现）、VPN 连接状态。
- 只读读取系统设置（`SystemConfiguration`），不修改代理、不联网；多协议同时开启时按 SOCKS → HTTPS → HTTP → PAC → 自动发现 的顺序展示。

### 代理管理

- 网络页底部的“代理”卡片显示当前状态；点击进入二级“代理”页，不新增顶层标签。左上角箭头返回网络页。
- 代理页是直接编辑器：选择网络服务，填写服务器地址与端口，点击“保存并启用”即可同时写入 HTTP 和 HTTPS；“关闭 HTTP / HTTPS 代理”只关开关，地址和端口保留，下次打开会带回。
- 可管理绕过域名：读取现有列表，按空格或逗号编辑，或一键填入推荐列表（`*.local`、`169.254/16`、`192.168.1.*`、`localhost`、`127.0.0.1`）。
- 网络服务下拉支持 Wi‑Fi、以太网、VPN 等全部服务；即使服务已停用也可以配置，只是不会生效。
- SOCKS / PAC / 自动发现只检测并提示，编辑仍在系统设置；不改 VPN、DNS 或代理软件配置。
- 写入通过 `osascript` 请求一次管理员授权，只作用于所选网络服务；取消授权或 `networksetup` 失败会显示原因，不会假装成功。读取不需要授权。

### 历史记录

- 采样写入本机 SQLite（`~/Library/Application Support/Pulse/history.sqlite3`，WAL 模式），重启后概览曲线与“历史点数”自动恢复；不联网、不上传。
- 概览曲线可切换 1 分钟 / 1 小时 / 24 小时 / 7 天；长区间按 30 秒 / 5 分钟 / 30 分钟聚合平均，内存压力取区间内最差值。
- 自动清理超过保留期（1 天或 7 天）的采样：启动时、修改保留期时以及运行期间每 10 分钟执行一次，数据库不会随运行时间无限增长。
- 设置里可查看已保存条数与磁盘占用、清空历史（二次确认），或导出当前保留期内的全部采样 CSV。
- 数据库无法打开时自动退回本次运行的内存历史，功能不中断。

![设置 → 数据](Screenshots/settings-history.png)

### 内存治理

- 明细：已用 / App / 有线 / 压缩 / 缓存 / 空闲 / Swap。
- Top 进程可按内存或 CPU 排序；显示当前用户可结束的进程，二次确认后发送 `SIGTERM`。
- 结束前重新读取 uid + 进程启动时间，防止 PID 复用时误杀其他进程。
- 标准释放：自动定位 `/usr/sbin/purge`（旧系统回退 `/usr/bin/purge`），经 `osascript` 请求管理员授权执行；前后各采一次快照，显示真实释放差值。
- 如果系统没有 `purge`、用户取消授权或 `purge` 被系统拒绝，会显示具体原因，不会假装成功。
- 内存压力持续 5 分钟（严重 1 分钟）可按设置发一次系统通知，30 分钟内不重复。

### 温度与风扇（只读，能耗页）

- 首次采样能耗页时枚举 `#KEY` 全表，并以候选表优先、叠加枚举到的 `T*` key，自动发现机型专属温度 key；读不到或恒为 0 的 key 自动隐藏。
- 温度显示中文标签（CPU 附近 / CPU 二极管 / CPU 核心 n / GPU / 电池 / 硬盘），同时保留原始 key。
- 如果 SMC 报告了风扇，按风扇列出 RPM / 范围 / 自动或手动状态。
- 如果 `FNum = 0`，会检查固件里的 ACPI 风扇设备（PNP0C0B）并在界面上解释原因。
- **不显示风扇调速 UI，不安装 helper，不写 SMC/ACPI/EC。**

### 设置

- 右上角齿轮进入，左上角箭头返回；打开设置时暂停进程扫描与 SMC 轮询。
- 菜单栏显示内容与迷你图表开关。
- 面板打开时采样间隔（1/2/3/5 秒）、仅菜单栏时采样间隔（5/10/15 秒）。
- 登录时启动（`SMAppService`；如系统要求批准，会给出“打开登录项设置”入口）。
- 内存压力通知开关，按需申请通知权限。
- 历史数据：保留 1 天或 7 天、已保存条数与磁盘占用、清空历史（二次确认）、导出当前保留期内的 CSV（时间、CPU、内存、压力、网络、磁盘、电池），复制 SMC 探测结果。
- 关于：版本、机型、芯片、系统、风扇读取状态、历史点数。

### 诊断

```bash
swift run Pulse --probe   # 只读 SMC 能力报告（含 purge 路径、FNum、F* key、ACPI 风扇）
swift run Pulse --dump    # 打印一次实时快照（CPU/内存/网络/磁盘/电池/SMC/进程）
swift run Pulse --version
swift run Pulse --unregister-login   # 移除登录项（卸载脚本也会调用）
```

开发钩子（仅用于截图/布局检查）：

```bash
PULSE_SHOW_POPOVER=1 PULSE_TAB=settings PULSE_SNAPSHOT=/tmp/pulse.png \
  build/Pulse.app/Contents/MacOS/Pulse
```

`PULSE_SCROLL_BOTTOM=1` 会让截图时先滚到底部（检查设置页底部的数据卡片）；`PULSE_SNAPSHOT_DELAY=70` 延后截图，让曲线填满；`PULSE_PROXY=1` 打开代理二级页；`PULSE_FAKE_PROXY=127.0.0.1:7890` 与 `PULSE_FAKE_VPN=1` 只影响概览/网络页显示，用来检查代理/VPN 布局；`PULSE_MENU=1` 在启动后自动弹出一次右键菜单（系统默认样式），用来截图检查菜单。

## 风扇与 SMC（只读）

- 主 App 只读；不安装 root helper，没有任何 SMC/ACPI/EC 写入路径。
- 如果 SMC 暴露 `FNum >= 1` 和 `F0Ac...`，只显示转速与状态，不提供调速。
- 本机（G83/HS 黑苹果）AppleSMC 报告 `FNum = 0`，但固件有 ACPI `FAN0–FAN4`（PNP0C0B）；VirtualSMC/SMCSuperIO 没有把风扇 key 暴露给 macOS，所以 Stats/iStat/Pulse 都读不到，也无法通过 AppleSMC 控制。风扇继续由 EC 固件自动管理。
- 上游 `xiananliu/g83-11gen-hackintosh-tahoe-efi` 与本机结论一致；没有现成的 Toshiba/Dynabook 风扇 kext，写一个需要 DSDT/EC 逆向和内核测试，风险高于收益，项目已明确不做。
- EFI 未修改并已卸载；EFI 备份属于本机敏感数据，不随仓库发布。

## 风扇检测不到怎么办

```bash
swift run Pulse --probe
```

- `FNum >= 1`：SMC 正常暴露风扇，Pulse 只读显示转速。
- `FNum = 0` 且 `ACPI fan devices (PNP0C0B): FAN0, ...`：固件有风扇，但 SMC 没暴露；这是黑苹果 SMC 映射问题，不是 Pulse 锁风扇，也不是 macOS 驱动坏了。
- 两项都没有：无风扇机型。

Pulse 不写 ACPI/EC，也不安装 helper；不存在“被 Pulse 锁死风扇”的路径。

## 从源码构建

```bash
bash Scripts/build-app.sh
open build/Pulse.app
```

## 打包发布

```bash
bash Scripts/package-release.sh 0.2.0
```

脚本会构建 release 版 `Pulse.app`，校验 `Resources/Info.plist` 中的版本号与参数一致，然后生成 `dist/Pulse-<版本>-macos-<架构>.zip` 和对应的 `SHA256SUMS`。发布资产应只从已提交的 tag 构建。

## 测试

```bash
swift test
```

当前 56 项测试使用 Swift Testing（Command Line Tools 自带 `Testing.framework`，但通常不带 XCTest），覆盖：

- 风扇曲线纯逻辑（代码保留，但 UI 不提供控制）；
- SMC `sp78` / `fpe2` / `ui8` / `ui16` / `ui32` / `flt ` 解码、非法温度、超大浮点不崩溃；
- 菜单栏迷你曲线渲染；
- 设置持久化与非法间隔回退；
- CSV 导出字段；
- 历史库写入顺序、区间聚合（含最差内存压力）、按保留期清理与清空；
- 系统代理读取（SOCKS/HTTPS/HTTP 优先级、缺失主机回退、PAC/自动发现）；
- 代理 `networksetup` 输出解析（服务列表、地址/端口、PAC、自动发现、绕过域名）、编辑器域名拆分、命令生成与 Shell/AppleScript 转义；
- 电池功率方向文案（充电 / 放电 / 空值）；
- 结束当前用户进程、拒绝其他用户进程、PID 身份校验。

## 目录

```
Pulse/
├── Package.swift
├── Install.command / Uninstall.command
├── Resources/Info.plist / AppIcon.png
├── Helper/                 # 早期开发版遗留，仅用于清理文档；不再安装
├── Scripts/                 # build-app.sh / package-release.sh
├── Tests/PulseTests/
└── Sources/Pulse/
    ├── main.swift / AppDelegate.swift / StatusItemController.swift
    ├── SamplingEngine.swift / MetricsStore.swift
    ├── Models.swift / Formatters.swift / SystemInfo.swift
    ├── Settings/           # AppSettings、登录启动、通知
    ├── History/            # SQLite 采样历史、区间聚合与 CSV
    ├── Network/            # 系统代理读取、服务列表与管理员授权写入
    ├── Providers/          # CPU / 内存 / 网络 / 电池 / 磁盘 / 传感器
    ├── Process/            # Top 进程、CPU%、结束进程
    ├── SMC/                # AppleSMC 只读、key 枚举
    ├── Fan/                # 早期开发版遗留曲线/helper 代码，不再暴露 UI
    ├── Memory/             # purge 提权与效果回执
    ├── Probe/              # --probe 报告
    ├── Diagnostics/        # --dump 快照
    └── UI/                 # SwiftUI 实现、无滚动条滚动容器
```

## 已知限制

- 风扇只读：SMC 暴露风扇时只能看转速；不提供任何调速。本机 `FNum = 0`，只能看 ACPI 风扇诊断和 CPU 温度。
- `purge` 需要管理员密码；如果系统未来移除/限制 `/usr/sbin/purge`，App 会显示“当前系统没有可用的 purge 工具”，不会伪报释放。
- 磁盘只显示根卷容量，网络只显示聚合速率（已区分接口类型）；逐卷、逐接口明细未做。
- 代理页直接编辑 HTTP / HTTPS 的地址、端口和绕过域名；SOCKS / PAC / 自动发现只提示不改，也不管理 Clash/Surge 订阅。清空绕过列表需用系统设置（`networksetup` 要求至少一个域名），Pulse 可覆盖为推荐列表或自定义列表。
- 登录启动使用 `SMAppService.mainApp`，当前是 ad-hoc 签名；系统可能要求人工批准，分发需要 Developer ID。
- 通知需要以 `Pulse.app` 形式运行；直接 `swift run` 时静默失败。
- 主窗口仪表盘、HUD、Widget、Shortcuts 未实现。
- 发布包为 ad-hoc 签名且未公证，首次打开需要在 Gatekeeper 中确认一次；如需正式分发，应使用 Developer ID 签名并公证。

## 隐私

不联网、不收集遥测，也不会在后台修改系统文件。只有用户主动点击“释放内存”，或代理页的“保存并启用 / 关闭代理 / 保存绕过域名”按钮时，才会通过 `osascript` 请求一次管理员授权并执行对应命令；取消授权不会做任何修改。不会安装后台 helper，也不会在后台写风扇。

## 许可证

[MIT](LICENSE)。可以自由使用、修改和分发，请保留版权与许可声明。

## 版本记录

- **0.2.0**（2026-11-29）：提供 Release 安装包。六页结构（概览 + CPU / 内存 / 网络 / 能耗 / 磁盘）、设置收进齿轮、本地 SQLite 历史持久化（1/7 天保留、概览趋势区间切换、清空与 CSV 导出）、概览与网络页的本机地址 / 代理 / VPN 连接信息、网络页代理编辑器（服务切换、HTTP/HTTPS 地址端口、启用/关闭、绕过域名，管理员授权）、系统默认样式的右键菜单、更柔和且适配深浅色的数据色板、电池功率标注充电/放电方向，56 项测试。
- **0.1.0**（2026-11-27）：首个公开发布。只读监控版：菜单栏多指标与迷你曲线、概览/内存/传感器/设置四页、磁盘读写、电池功率、传感器全量枚举与中文标签、Top 进程 CPU/内存排序与安全结束、`purge` 真实差值回执（自动定位 `/usr/sbin/purge`）、CSV 导出、登录启动与内存压力通知、睡眠/低电量降频、全局无滚动条 UI、28 项测试。
