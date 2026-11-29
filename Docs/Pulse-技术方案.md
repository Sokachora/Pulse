# Pulse（暂名）— macOS 系统监控与内存治理

**技术方案 v0.1 · 2026-11-27（自检修订）**

> **状态说明（2026-11-29）**：本文是最初 v0.1 的设计方案，其中风扇控制、常驻 root helper、LaunchDaemon/Unix socket 等内容**未实现，也不在当前发布版中**。当前 App 对传感器只读，不安装 helper、不写 SMC/ACPI/EC；实际功能、命令与界面以仓库根目录的 [README](../README.md) 为准。

> 定位：一个原生、低功耗的菜单栏系统监控工具，把 Stats 的免费能力做扎实，把 iStat Menus 付费版里真正有用的传感器 / 风扇曲线做出来，再补一个**不骗人**的内存治理模块。不做“一键清理 20GB”的清理大师。

---

## 1. 产品边界

三句话概括这个产品：

1. **监控要准、要轻。** 常驻菜单栏，空闲 CPU 占用低于 0.5%，内存低于 80MB，不因为监控本身拖慢机器。
2. **控制要安全、可逆。** 风扇写入有上下限、有看门狗、退出即恢复自动；任何可能影响系统的操作都要二次确认。
3. **优化要诚实、可解释。** 内存释放只做真实存在的机制（`purge`、结束进程、压力建议），UI 上明确告诉用户“释放的是哪部分内存、代价是什么”。

明确不做的事：不删系统缓存和日志、不碰 `/System`、不做注册表式的“深度扫描”、不联网、不收集遥测。第一版也不做卸载器和大文件清理——这两件事风险高、和“内存治理”不是一个问题域，放 P2。

---

## 2. 和 Stats / iStat Menus 的差异

| 能力 | Stats | iStat Menus（付费） | 本产品 |
| --- | --- | --- | --- |
| CPU / 内存 / 磁盘 / 网络 / 电池 | ✅ | ✅ | ✅ P0 |
| 菜单栏迷你图表、主题 | 部分 | ✅ | ✅ P0，做成核心卖点 |
| 温度 / 风扇转速 | ✅ | ✅ | ✅ P0 |
| 风扇手动控制 / 曲线 | ⚠️ legacy 支持，官方不再维护 | ✅ 自动 / 曲线 / 手动 | ✅ P0（硬件支持时，带看门狗） |
| 内存释放 | ❌（无内置 purge） | ❌（只读监控） | ✅ P0，做成“可解释的治理” |
| 天气 / 时区 / 蓝牙 | 部分（蓝牙、时区） | 天气 / 时区 ✅（天气需订阅；v7 文档未列蓝牙） | ❌ 第一版不做 |
| 应用卸载器 / 大文件 / 启动项 | ❌ | ❌（只有自身卸载） | ⏳ P2，谨慎评估 |
| 联网 / 遥测 | 无 | 天气与更新检查 | 无 |

差异化的点不在“功能更多”，而在**信息的组织方式**：大多数监控工具把所有指标平铺给用户看，Pulse 想做的是“先告诉你现在是否正常，再让你下钻”。这一点会直接体现在 UI 方案里（见第 9 节）。

补充两个容易混淆的事实：Stats 的风扇控制属于 legacy 功能，官方不再维护；iStat Menus 是纯监控工具，不带内存清理，也不提供第三方应用卸载。也就是说，“风扇曲线 + 内存治理”这个组合在现有产品里并没有被认真做过，这是 Pulse 可以补位的地方。

---

## 3. 功能清单

### P0 — 第一版必须完成

**系统监控**

| 模块 | 具体内容 | 数据源 |
| --- | --- | --- |
| CPU | 总占用、用户/系统/空闲、每核占用、P/E 核分组、负载均值、Top 进程 | `host_processor_info` + `getloadavg` + `proc_pid_rusage` |
| 内存 | 已用/有线/压缩/缓存/空闲、内存压力、Swap、Top 进程、压力历史 | `host_statistics64(HOST_VM_INFO64)` + `sysctl` |
| 磁盘 | 各卷容量、读写速率、Top I/O 进程（可选） | `statfs` + IOKit `IOBlockStorageDriver` |
| 网络 | 各接口上下行速率、累计流量、连接类型 | `sysctl(NET_RT_IFLIST2)` |
| 电池 | 电量、充电状态、剩余时间、健康度、循环次数、功率 | `IOPSCopyPowerSourcesInfo` + `AppleSmartBattery` |
| 菜单栏 | 图标、可选数值、迷你折线/柱状图、双行模式、主题色 | 自绘 `NSImage` |

**传感器与风扇**

| 能力 | 说明 |
| --- | --- |
| 温度 | CPU / GPU / SSD / 电池等分区温度，按机型做 key 映射与平滑 |
| 风扇转速 | 当前 RPM、最小/最大 RPM、风扇数量 |
| 手动控制 | 固定转速滑杆，范围钳制在 `[F0Mn, F0Mx]` |
| 风扇曲线 | 最多 5 个温度—转速控制点，线性插值 + 滞回（默认 3°C） |
| 安全机制 | 看门狗、退出恢复、睡眠/唤醒恢复、速率限制、写入审计 |

**内存治理**

| 能力 | 说明 |
| --- | --- |
| 内存压力 | 正常 / 警告 / 严重三级，来自 `kern.memorystatus_vm_pressure_level` |
| 高占用排行 | 按 `ri_phys_footprint` 排序，显示进程归属与是否可结束 |
| 温和释放 | 结束用户确认的进程；清理自身缓存；不触碰其他 App 数据 |
| 标准释放 | 经管理员授权调用 `purge`，清掉 inactive 文件缓存 |
| 自动建议 | 压力持续 ≥ 5 分钟时提示，默认不自动执行 |
| 效果回执 | 释放前后各采一次快照，显示真实变化，而不是写死的“已释放 2.1GB” |

### P1 — 第一版之后

- 菜单栏多套皮肤（迷你图 / 双行 / 极简图标）
- 通知中心小组件（WidgetKit）
- 快捷键与 Shortcuts 动作
- 历史数据导出 CSV
- 风扇曲线的配置导入导出

### P2 — 谨慎评估

- 启动项管理（`SMAppService` + `launchctl`，只读优先）
- 大文件查找（只索引用户目录，删除走废纸篓）
- 应用卸载器（先展示残留，再逐项确认）
- GPU 占用、蓝牙设备、天气

---

## 4. 技术架构

### 4.1 进程模型

```
┌─────────────────────────────┐
│ Pulse.app                   │
│  ├─ NSStatusItem（常驻）     │
│  ├─ NSPopover / 主窗口       │
│  ├─ SamplingEngine          │
│  └─ HelperClient（socket）   │
└──────────────┬──────────────┘
               │ Unix socket（仅写操作）
┌──────────────▼──────────────┐
│ PulseHelper（root daemon）    │
│  ├─ SMC 写入（风扇）          │
│  ├─ Unix socket 协议          │
│  ├─ 看门狗                   │
│  └─ 审计日志                 │
└─────────────────────────────┘
```

主 App 设置 `LSUIElement = true`，不占 Dock。监控读取全部在主 App 内完成，**不需要 root**；只有风扇写入走常驻 helper，`purge` 通过一次 `osascript` 管理员授权执行。这样即使用户拒绝安装 helper，监控和内存释放仍然可用。

### 4.2 模块分层

| 层 | 目标 | 关键类型 |
| --- | --- | --- |
| App | 生命周期、菜单栏、窗口管理 | `AppDelegate`、`StatusItemController`、`WindowManager` |
| UI | SwiftUI 视图与设计系统 | `OverviewView`、`MemoryView`、`FanCurveEditor`、`PulseTheme` |
| Core | 采样调度、环形缓冲、格式化 | `SamplingEngine`、`RingBuffer`、`MetricFormatter` |
| Providers | 每类指标一个独立实现 | `CPUProvider`、`MemoryProvider`、`SensorProvider` … |
| SMC | AppleSMC 低层封装 | `SMCConnection`、`SMCKey`、`SMCValue` |
| HelperClient | Unix socket 调用与超时 | `FanHelperClient`、`HelperFanStatus` |
| Helper | 特权操作与看门狗 | `HelperListener`、`FanController`、`Watchdog` |
| Shared | 跨进程 DTO | `FanState`、`MemoryPurgeResult` |

所有 Provider 实现同一个协议，返回 `Sendable` 的快照结构：

```swift
protocol MetricProvider {
    associatedtype Snapshot: Sendable
    var identifier: MetricID { get }
    func sample() async throws -> Snapshot
}
```

采样结果进入 `@MainActor` 的 `MetricsStore`（`@Observable`），SwiftUI 只订阅自己需要的切片，避免整棵视图树每秒重算。

### 4.3 采样引擎与能耗预算

采样不能“所有指标一个定时器全量跑”。设计成三级频率：

| 状态 | 频率 | 采样内容 |
| --- | --- | --- |
| 面板/窗口可见 | 1s | 当前页面可见指标 + 图表点 |
| 仅菜单栏 | 5s | 菜单栏上展示的那几项 |
| 屏幕休眠 / 低电量模式 | 15s 或暂停 | 只保留必要项 |

实现要点：

- 用 `DispatchSourceTimer` 并设置 `leeway`（100–300ms），让系统合并唤醒。
- 图表固定容量（默认 300 点），写入走环形缓冲，避免数组无限增长。
- 视图不可见时立刻降频；用 `NSWorkspace.screensDidSleepNotification` / `didWakeNotification` 和 `NSApplication.didResignActiveNotification` 驱动。
- 所有格式化结果缓存，菜单栏图标只在数值变化超过阈值时重绘（例如 CPU 变化 < 1% 不重绘）。
- 目标：空闲 CPU < 0.5%，常驻内存 < 80MB，每分钟唤醒 < 30 次。

### 4.4 各指标实现细节

**CPU。** `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` 拿到每核 tick，做差分得到占用；`host_processor_info` 返回的数组要用 `vm_deallocate` 释放。Apple Silicon 通过 `sysctl hw.perflevel0/1.logicalcpu` 识别性能核/能效核数量，UI 上可分组显示。进程级 CPU 用 `proc_pid_rusage` 的 `ri_user_time` / `ri_system_time`，这两个值是 Mach absolute time，不是纳秒；必须用 `mach_timebase_info` 的 `numer/denom` 换算成秒，再除以采样间隔（Apple Silicon 的 timebase 不是 1:1，直接当纳秒会算错约 40 倍）。

**内存。** `host_statistics64` 的 `vm_statistics64` 是唯一可靠来源：

- 已用 = App 内存 + 有线 + 压缩
- App 内存 = `internal_page_count - purgeable_count`（purgeable 已被 internal 统计，必须减掉，否则会和缓存重复计数）
- 缓存文件 ≈ `external_page_count + purgeable_count`（活动监视器口径的常用近似，需在真机校准）
- 空闲 ≈ `free_count + speculative_count`

注意 `free` 很少是正常的，macOS 会把空闲内存拿去做缓存。UI 上必须把“缓存文件”单独列出来，否则用户永远觉得内存不够。Swap 用 `sysctl(vm.swapusage)`，压力用 `kern.memorystatus_vm_pressure_level`（1 正常 / 2 警告 / 4 严重）。

**磁盘。** 容量用 `statfs`（APFS 多卷共享容器，要按卷展示并标注）。吞吐用 IOKit 遍历 `IOBlockStorageDriver`，读 `Statistics` 字典里的 `BytesRead` / `BytesWritten` 做差分；这是累计值，注意首次采样只建立基线。

**网络。** 用 `sysctl(NET_RT_IFLIST2)` 解析 `if_msghdr2`，取 64 位计数器 `ifi_ibytes` / `ifi_obytes`，避免 `getifaddrs` 的 32 位回绕问题。默认排除 `lo0`，聚合时区分 Wi-Fi / 有线 / 虚拟网卡（`utun` 单独折叠）。

**电池。** `IOPSCopyPowerSourcesInfo` 拿电量、充电状态、剩余时间；循环次数和设计容量从 IORegistry 的 `AppleSmartBattery` 读。健康度 = 最大容量 / 设计容量，低于 80% 给提示。Apple Silicon 的瞬时功率字段各机型不同，拿不到就不显示，不猜。

**进程。** `proc_listallpids` 枚举，`proc_pid_rusage` 取 `ri_phys_footprint`（比 `resident_size` 更接近活动监视器的“内存”）。其他用户进程可能返回 `EPERM`，静默跳过并在 UI 标注“部分进程不可见”。结束进程只允许当前用户自己的进程，系统进程直接禁用按钮。

### 4.5 传感器与风扇（SMC）

通过 IOKit 打开 `AppleSMC` 服务，用 `IOConnectCallStructMethod` 走 `KERNEL_INDEX_SMC`。读 keyinfo、读 bytes、写 bytes 不是三个不同的 selector，而是由 `SMCKeyData_t` 里的命令字段区分，调用方要按 SMC 的协议填结构体。需要处理的值类型：

| 类型 | 含义 | 解码 |
| --- | --- | --- |
| `flt ` | 32 位浮点 | 直接按 Float 解析 |
| `sp78` | 有符号定点，8 位小数 | `Int16(bitPattern:) / 256.0` |
| `fpe2` | 无符号定点，2 位小数 | `UInt16 / 4.0`（RPM 展示时取整） |
| `ui8 ` / `ui16` | 整数 | 直接读取 |

风扇相关 key（第 n 个风扇）：

- `FNum`：风扇数量
- `F{n}Ac`：当前转速
- `F{n}Mn` / `F{n}Mx`：最小 / 最大转速
- `F{n}Tg`：目标转速（`fpe2`）
- `F{n}Md`：模式，`0` 自动、`1` 手动

温度 key 因机型差异极大（Intel 的 `TC0P`、`TG0D`，Apple Silicon 的 `Tp0*`、`Tg0*` 等），不能硬编码一套。做法是：启动时枚举 `#KEY` 下的全部 key，按数据类型和命名规则筛出候选，再叠加一份按机型标识（`hw.model`）维护的映射表；读不到或恒为 0 的 key 从 UI 隐藏。第一版支持“能读到就显示”，不追求全机型温度命名统一。

**风扇控制的安全设计**（这部分比功能本身重要）：

1. 写入前读取 `F0Mn` / `F0Mx`，目标值强制钳制在区间内，并留 5% 余量。
2. 手动模式只在用户明确开启后进入；退出 App、关闭开关、helper 心跳超时（默认 45 秒）都恢复 `F0Md = 0`。
3. 曲线采用“温度→转速”分段线性插值 + 3°C 滞回，避免在阈值附近来回跳。
4. 写入频率限制为最快 1 次/秒；连续失败 3 次自动回退自动模式并提示。
5. 每次写入记录时间、key、旧值、新值到本地日志（不含任何个人信息）。
6. 睡眠/唤醒后重新探测状态，不假设 SMC 保持了手动模式。

**Apple Silicon 的现实。** 部分 M 系列机型可以写 SMC，部分机型（以及无风扇的 MacBook Air）会拒绝或没有对应 key。第一版必须做能力探测：能读 `FNum > 0` 且能成功写入一次再恢复，才在 UI 显示风扇控制；否则只展示转速和温度，并明确说明“此机型不支持风扇控制”。不要在检测失败时假装成功。

### 4.6 特权 helper 与权限模型

> 本节的常驻 helper 与风扇写入属于最初设计，**当前发布版没有实现**：App 只读，不安装任何 helper，也不写 SMC/ACPI/EC。

本地自用阶段，分两段：

- **第一阶段（监控 + 内存释放）**：不做常驻 helper。`purge` 通过 `osascript ... with administrator privileges` 弹窗执行，用户看得见、可拒绝。实现最少、审计最简单。
- **第二阶段（风扇控制）**：曲线和手动模式需要持续写入，必须装常驻 helper。当前实现用 **C 语言 root daemon + LaunchDaemon + Unix domain socket**：二进制放 `/Library/PrivilegedHelperTools/`，plist 放 `/Library/LaunchDaemons/`，安装时弹一次管理员密码。App 通过 `/var/run/com.sokach.pulse.helper.sock` 发送白名单命令，helper 用 `getpeereid` 校验安装时记录的用户 UID，45 秒没有心跳就恢复自动模式。

如果后续要分发给别人，建议把 socket 换成 `SMAppService` + XPC/Mach service；安全要求不变：

- 只暴露白名单方法：`setFanMode`、`setFanTarget`、`restoreAuto`、`purgeMemory`、`heartbeat`。
- 参数校验：风扇索引范围、RPM 范围、调用频率。
- 客户端校验：从 `NSXPCConnection` 取 `audit_token_t`，用 `SecCodeCopyGuestWithAttributes` + `kSecGuestAttributeAudit` 构造 `SecCode`，再用 `SecCodeCheckValidity` 校验签名标识。不要用 PID 校验（存在 PID 复用竞态）；旧系统上 `NSXPCConnection.auditToken` 可能需要 SPI/分类，拿到 token 后要在收到第一条消息时再校验。本地自用若使用自签名证书，至少固定 identifier 与安装时记录的 cdhash。
- helper 以最小权限运行，不加载任何第三方框架。
- 卸载时恢复自动模式并删除 plist / 二进制。

不要求关闭 SIP，也不建议用户关闭。SMC 读写走 IOKit 用户客户端，不需要动系统完整性保护。

### 4.7 内存释放：真实机制与安全边界

这是最容易被做成“安慰剂”的功能，先把事实写清楚：

macOS 的内存管理策略是“能用的都用上”。`free` 少不等于卡，`purge` 清掉的是 inactive 文件缓存，释放后短时间内打开 App 反而更慢。所以产品必须：

| 操作 | 实际发生什么 | 代价 | 是否默认 |
| --- | --- | --- | --- |
| 结束进程 | 释放该进程占用的内存 | 丢失未保存状态 | 用户逐个确认 |
| 标准释放（`purge`） | 经 `osascript` 管理员授权清空 inactive 文件缓存 | 短期 I/O 变慢，可能几秒卡顿 | 手动，需管理员密码 |
| 温和释放 | 清理本 App 缓存、建议关闭高占用 App | 几乎无 | 默认 |
| 自动释放 | 压力持续 ≥ 5 分钟且距上次 ≥ 30 分钟 | 可能打断工作 | 关闭，用户显式开启 |

UI 文案要避免“深度清理”“极速加速”这类词，改用“释放文件缓存”“当前内存压力正常”。每次释放后：

1. 记录释放前快照；
2. 执行操作；
3. 1 秒后重新采样；
4. 展示“可用内存 +1.8GB，缓存 -1.8GB”这样的真实差值。

如果差值小于 200MB，直接告诉用户“这次释放效果有限，可能是内存压力主要来自有线内存或 App 活跃占用”，而不是硬凑一个数字。

---

## 5. 项目结构

> 设计阶段的分层草案如下；实际落地结构以仓库根目录的 `README.md` 和工程目录为准（新增了 `PulseProc` C shim；`Helper/` 为早期遗留源码，不再安装；`Fan/` 只保留曲线逻辑，不改风扇）。

```
Pulse/
├── Pulse.xcodeproj
├── App/
│   ├── PulseApp.swift
│   ├── AppDelegate.swift
│   ├── StatusItemController.swift
│   └── WindowManager.swift
├── UI/
│   ├── Overview/
│   ├── Memory/
│   ├── Sensors/
│   ├── Fans/
│   ├── Settings/
│   └── DesignSystem/          # 颜色、字体、间距、卡片
├── Core/
│   ├── SamplingEngine.swift
│   ├── MetricsStore.swift
│   ├── RingBuffer.swift
│   └── Formatters.swift
├── Providers/
│   ├── CPUProvider.swift
│   ├── MemoryProvider.swift
│   ├── DiskProvider.swift
│   ├── NetworkProvider.swift
│   ├── BatteryProvider.swift
│   ├── SensorProvider.swift
│   └── ProcessProvider.swift
├── SMC/
│   ├── SMCConnection.swift
│   ├── SMCKey.swift
│   └── SMCKeyMap.swift
├── Fan/                       # Unix socket helper 客户端
├── Helper/                    # C root daemon + LaunchDaemon
├── Shared/                    # 共享 DTO（当前同 target）
└── Tests/
    ├── ProviderTests/
    └── FormatterTests/
```

- 最低系统：macOS 14 Sonoma（`@Observable` 与 Swift Charts 都可用），在 macOS 15 上开发。
- 语言：Swift 6，严格并发；Provider 之间不共享可变状态。
- 依赖：零第三方库。图表用 Swift Charts，状态用 Observation，无 Sparkle（本地自用不需要自动更新）。
- 签名：本地 App 用 ad-hoc 签名；helper 是 installer 安装到 `/Library/PrivilegedHelperTools/` 的 root 可执行文件。要分发给别人时，再给 App/helper 统一签名并走 `SMAppService` + XPC。

---

## 6. 关键数据结构（草案）

```swift
struct MemorySnapshot: Sendable {
    let total: UInt64
    let app: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64
    let free: UInt64
    let swapUsed: UInt64
    let pressure: MemoryPressure   // .normal / .warning / .critical
    let timestamp: Date
}

struct FanState: Sendable {
    let index: Int
    let actualRPM: Int
    let minRPM: Int
    let maxRPM: Int
    let mode: FanMode              // .auto / .manual
    let targetRPM: Int?
}

enum HelperError: Error, Sendable {
    case notInstalled
    case unauthorized
    case smcUnavailable
    case outOfRange
    case watchdogTriggered
}
```

当前 socket 协议保持“窄接口”（`STATUS` / `SETMODE` / `SETRPM` / `AUTO` / `HEARTBEAT`），helper 只接受这几个命令；DTO 全部 `Sendable`，便于未来切换到 XPC 或做日志回放。

---

## 7. 里程碑

| 阶段 | 内容 | 预估 |
| --- | --- | --- |
| M0 能力探测 | 在你机器上跑一个 SMC dump 小工具，确认机型、风扇 key、温度 key、是否可写 | 0.5–1 天 |
| M1 监控 MVP | 菜单栏 + Popover，CPU / 内存 / 网络 / 磁盘 / 电池跑通 | 3–4 天 |
| M2 菜单栏图表 | 迷你折线、主题、双行模式、采样降频 | 2–3 天 |
| M3 传感器与风扇 | SMC 封装、温度列表、手动控制、helper、看门狗 | 4–5 天 |
| M4 内存治理 | 压力监控、进程排行、`purge` 接入、效果回执 | 2–3 天 |
| M5 打磨 | 设置页、开机启动、权限引导、能耗测试 | 2 天 |

合计约 14–18 个开发日。M0 的探测结果会直接决定 M3 的可用范围，建议第一件事就做。

---

## 8. 风险与待验证

| 风险 | 影响 | 应对 |
| --- | --- | --- |
| 你的机型不支持 SMC 写入 | 风扇控制不可用 | M0 先探测；不支持则只做只读展示，不硬做 |
| 温度 key 各机型不同 | 部分温度显示缺失 | key 枚举 + 机型映射 + 读不到就隐藏 |
| `purge` 效果被高估 | 用户觉得“没用” | 用真实差值回执，文案解释缓存机制 |
| 常驻功耗超标 | 笔记本续航下降 | 三级采样频率 + 能耗测试门槛 |
| 菜单栏在刘海屏被挤压 | 图标显示异常 | 限制 `NSStatusItem` 长度，提供“仅图标”模式 |
| helper 安全 | 提权风险 | 白名单、参数校验、看门狗、安装/卸载可审计 |
| 清理功能越界 | 误删用户数据 | 第一版不做文件删除；P2 也只走废纸篓 |

---

## 9. UI 方案

配套高保真静态稿见 **`Pulse-UI方案.html`**，包含四套完整布局：

- **方案 A｜菜单栏 Popover 卡片流**：点击菜单栏图标弹出，最适合日常 glance，信息密度中等。
- **方案 B｜控制中心式磁贴面板**：悬浮面板 + 2×2 磁贴，视觉最轻，适合“看一眼就走”。
- **方案 C｜主窗口仪表盘**：侧边栏 + 大图表 + 右侧进程栏，功能最完整，适合排障。
- **方案 D｜悬浮 HUD**：常驻置顶的极客小窗，等宽数字 + 迷你图，适合外接显示器/开发场景。

我的建议是 **A 作为主入口，C 作为详情窗口，D 作为可选的 HUD 模式**；B 的磁贴语言可以吸收进 A 的“概览”页，而不单独做一套壳。这样既保留菜单栏工具的轻，又有完整窗口的深。

---

## 10. 还需要你确认的两件事

1. **你的 Mac 型号和芯片**（例如 MacBook Pro 14" M3 Pro / Mac mini M4）。这决定风扇控制是否可行、温度 key 怎么映射。
2. **产品名叫什么**。暂时用 Pulse 占位，也可以叫 Meter、Pulsebar、哨兵之类；名字会影响图标和文案气质。

分发方式已经按“本地自用”定：ad-hoc 签名 + 管理员密码，先不做公证。如果之后要发给朋友安装，再升级到 Developer ID + 公证 + helper 安装流程，这部分会额外增加工作量。

---

## 11. 自检记录（2026-11-27）

已核对并修正的地方：

- **竞品对比表**：Stats 的风扇控制是 legacy 功能（官方不再维护），不是“不支持”；iStat Menus 没有内存 purge，也没有第三方应用卸载 / 大文件 / 启动项管理。原表已改，避免把“清理大师”的能力错记到 iStat 头上。
- **进程 CPU**：`proc_pid_rusage` 的 `ri_user_time` / `ri_system_time` 是 Mach absolute time，不是纳秒；Apple Silicon 必须过 `mach_timebase_info`，文档已写明。
- **内存口径**：缓存文件改为 `external_page_count + purgeable_count` 的常用近似，并标注需要在真机校准；`purgeable` 同时被 internal 统计，App 内存必须减掉它。
- **SMC**：读 / 写命令由 `SMCKeyData_t` 的命令字段区分，不是不同的 selector；`sp78` / `fpe2` 的解码公式已修正。
- **XPC 校验**：改为 `SecCodeCopyGuestWithAttributes` + `kSecGuestAttributeAudit`，并注明不要用 PID 校验（PID 复用竞态）。
- **UI 稿**：HTML 标签闭合、CSS 括号配对、ID 唯一性检查通过；无外链、无脚本；449px 视口和桌面断点都已检查。

仍需真机确认的地方：

- 你的机型是否允许 SMC 写入、温度 key 的实际可用性（M0 能力探测）。
- `purge` 前后的真实差值（不同机型、不同负载差异很大）。
- 菜单栏在刘海屏下的长度策略，以及 HUD 在多显示器 / 全屏应用下的行为。

---

## 12. 当前实现状态（0.1.0 · 2026-11-29 开发中）

已在 macOS 15.8.2 / Intel G83/HS 黑苹果上编译、运行，并通过 56 项 Swift Testing 测试。VirtualSMC/SMCSuperIO 已加载但 `FNum = 0`，固件里有 ACPI `FAN0–FAN4`（PNP0C0B）却没有暴露给 AppleSMC。上游 `xiananliu/g83-11gen-hackintosh-tahoe-efi` 同样没有风扇 SSDT/kext；公开 G83/HU DSDT 虽有 EC 风扇读写方法，但没有现成的 Toshiba 桥接 kext。综合测试成本与启动风险，**本项目不做风扇读写/控制**：Pulse 只读，不写 ACPI/EC；root helper 已卸载；EFI 未修改并已卸载。

已完成：

- SwiftPM App：菜单栏（CPU/内存/网络/CPU+内存/仅图标 + 30×14 迷你曲线）、六页 Popover（概览 + CPU/内存/网络/能耗/磁盘，设置收进齿轮）。
- 监控：CPU 每核 + 负载、内存压力与分段、网络上下行（按接口差分，排除 VPN/AirDrop 重复计数）、磁盘容量 + 读写速率、电池百分比/健康/循环/功率（电池侧，标注充电或放电）与适配器 PD 协商功率、Top 进程（内存/CPU 排序）。
- 传感器：SMC `#KEY` 全量枚举 + 候选表、中文标签、只读风扇 RPM/温度；`FNum = 0` 时显示 ACPI 风扇诊断。不提供调速 UI，不安装 helper，不写 SMC/ACPI/EC。
- 内存治理：自动定位 `/usr/sbin/purge`（回退 `/usr/bin/purge`）、`osascript` 管理员授权、前后真实差值、失败原因回显；Top 进程结束（二次确认 + PID 复用校验）、压力持续 5 分钟通知。
- 设置与数据：UserDefaults 持久化、登录启动（`SMAppService`，含待批准状态）、采样频率、开机启动/通知开关。
- 连接信息：概览网络卡显示接口 · 本机 IPv4、VPN 标签和代理地址；网络页明细显示本机地址与 VPN 状态。代理通过 `SCDynamicStoreCopyProxies` 读取（SOCKS → HTTPS → HTTP → PAC → 自动发现），VPN 以带可路由 IPv4 的 `utun`/`ipsec` 接口判定。
- 代理管理：网络页底部“代理”卡片进入二级页（不新增顶层标签），直接编辑所选网络服务的 HTTP/HTTPS 服务器、端口，支持启用/关闭与绕过域名列表（读取、编辑、填入推荐列表）。地址和端口在代理关闭时也保留，重新打开时回填；服务下拉覆盖 `networksetup -listallnetworkservices` 全部服务。SOCKS/PAC/自动发现只检测提示。写入通过 `osascript ... with administrator privileges` + `networksetup`，只作用于所选服务，取消授权或失败会显示原因。读取不需要授权。`PULSE_FAKE_PROXY` 仅影响概览/网络页显示。
- 历史持久化：采样写入 `~/Library/Application Support/Pulse/history.sqlite3`（SQLite + WAL，私有串行队列，异步读写）；保留期 1/7 天并定时清理；启动时恢复最近一小时；概览可按 1 分钟/1 小时/24 小时/7 天查询（SQL 分桶平均，压力取最差）；设置页显示条数/占用、清空（二次确认）、导出保留期 CSV。数据库不可用时退回内存历史。
- UI：六页 Popover；自定义无滚动条 `NSScrollView` 全局隐藏滚动指示条；并排卡片等高、设置行控件右对齐、进程/传感器固定列宽、磁盘/电池/内存分段对齐。右键菜单通过 `statusItem.menu` + `performClick` 使用系统默认样式，仅保留打开面板、代理设置、设置与退出。
- 安装：`Install.command` 构建 App 并复制到 `/Applications`，不编译/安装 helper；若发现 早期开发版遗留 helper 会清理。`Uninstall.command` 清理 helper、登录项、UserDefaults 和 App。
- 诊断与测试：`--probe`、`--dump`、`--version`、`--unregister-login`；56 项测试覆盖曲线纯逻辑、SMC 解码、CSV、设置持久化、菜单栏绘制、进程结束、历史库写入/分桶/清理/清空、系统代理读取、`networksetup` 输出解析（服务列表/地址端口/PAC/自动发现/绕过域名）、命令生成与 Shell/AppleScript 转义、电池功率方向。

尚未实现：主窗口仪表盘/HUD、Widget/Shortcuts、逐卷磁盘与逐接口网络明细、SOCKS/PAC 的编辑与 Clash/Surge 订阅管理、曲线拖拽/5 控制点/导入导出、Developer ID 公证。风扇读写已明确不做；本机 root helper 已卸载，仅保留只读监控。`Sources/Pulse/Fan` 中的 helper 客户端/曲线代码为 早期开发版遗留，只读版不调用；分发前如恢复控制需改为 `SMAppService` + XPC + `SecCode` 校验。
