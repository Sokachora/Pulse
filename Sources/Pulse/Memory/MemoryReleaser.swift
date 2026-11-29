import Foundation

struct PurgeOutcome: Sendable {
    let success: Bool
    let message: String
    let beforeUsed: UInt64
    let afterUsed: UInt64
}

enum MemoryReleaser {
    /// `purge` moved to /usr/sbin on recent macOS; the old /usr/bin path is
    /// kept as a fallback for older systems.
    static var purgeExecutablePath: String? {
        for path in ["/usr/sbin/purge", "/usr/bin/purge"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func purge() async -> PurgeOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let before = MemoryProvider().sample()

                guard let purgePath = purgeExecutablePath else {
                    continuation.resume(
                        returning: PurgeOutcome(
                            success: false,
                            message: "当前系统没有可用的 purge 工具（/usr/sbin/purge 不存在），无法执行标准释放。可以结束高占用进程，或等待系统自行回收缓存。",
                            beforeUsed: before.used,
                            afterUsed: before.used
                        )
                    )
                    return
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = [
                    "-e",
                    "do shell script \"\(purgePath)\" with administrator privileges"
                ]

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        returning: PurgeOutcome(
                            success: false,
                            message: "无法启动管理员授权流程：\(error.localizedDescription)",
                            beforeUsed: before.used,
                            afterUsed: before.used
                        )
                    )
                    return
                }

                // Drain the pipe before waiting: waiting first can deadlock
                // once the child fills the 64 KB pipe buffer.
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                guard process.terminationStatus == 0 else {
                    let message: String
                    if output.isEmpty {
                        message = "已取消，或没有获得管理员权限，purge 未执行。"
                    } else if output.contains("-128") || output.localizedCaseInsensitiveContains("cancel") {
                        message = "已取消管理员授权，purge 未执行。"
                    } else if output.localizedCaseInsensitiveContains("operation not permitted") {
                        message = "系统拒绝了 purge（Operation not permitted）。需要管理员权限，且不能用 sandbox 限制它。"
                    } else {
                        message = "执行失败：\(output)"
                    }
                    continuation.resume(
                        returning: PurgeOutcome(
                            success: false,
                            message: message,
                            beforeUsed: before.used,
                            afterUsed: before.used
                        )
                    )
                    return
                }

                // Give the kernel a moment to update the counters before sampling.
                Thread.sleep(forTimeInterval: 1.0)
                let after = MemoryProvider().sample()

                // `used` deliberately excludes cached files, so a successful
                // purge shows up as free memory going up / cache going down.
                let freeDelta = Int64(after.free) - Int64(before.free)
                let cacheDelta = Int64(before.cached) - Int64(after.cached)
                let freed = max(0, max(freeDelta, cacheDelta))

                let message: String
                if freed >= 200 * 1024 * 1024 {
                    message = "已释放约 \(Format.bytes(Double(freed))) 文件缓存。缓存会在后续使用中重新建立。"
                } else if freed > 0 {
                    message = "这次释放了 \(Format.bytes(Double(freed)))。效果有限，压力主要来自活跃进程或有线内存。"
                } else {
                    message = "这次没有明显释放。purge 只能清文件缓存，活跃进程占用的内存不会被强制收回。"
                }

                continuation.resume(
                    returning: PurgeOutcome(
                        success: true,
                        message: message,
                        beforeUsed: before.used,
                        afterUsed: after.used
                    )
                )
            }
        }
    }
}
