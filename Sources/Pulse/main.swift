import AppKit
import Darwin
import Foundation
import ServiceManagement

if CommandLine.arguments.contains("--version") {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "dev"
    print("Pulse \(version) (\(build))")
    exit(0)
}

if CommandLine.arguments.contains("--unregister-login") {
    try? SMAppService.mainApp.unregister()
    exit(0)
}

if CommandLine.arguments.contains("--probe") {
    ProbeCommand.runCLI()
    exit(0)
}

if CommandLine.arguments.contains("--dump") {
    SnapshotCommand.runCLI()
    exit(0)
}

// Top-level code runs on the main thread but is not MainActor-isolated in
// Swift 5 language mode, so hop through assumeIsolated explicitly.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
