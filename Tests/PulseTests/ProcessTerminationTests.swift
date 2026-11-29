import Darwin
import Foundation
import Testing
@testable import Pulse

@Suite("Process termination")
struct ProcessTerminationTests {
    @Test @MainActor func terminatesOwnedProcess() async throws {
        let suiteName = "PulseTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer {
            if kill(child.processIdentifier, 0) == 0 {
                kill(child.processIdentifier, SIGKILL)
            }
        }

        let store = MetricsStore(settings: AppSettings(defaults: defaults))
        let identity = try #require(ProcessInspector.identity(of: child.processIdentifier))
        let target = TopProcess(
            pid: child.processIdentifier,
            uid: identity.uid,
            startTime: identity.startTime,
            name: "sleep",
            footprint: 1,
            cpuPercent: 0
        )
        #expect(target.isTerminable)

        store.terminate(target)

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if kill(child.processIdentifier, 0) != 0 && errno == ESRCH {
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        #expect(kill(child.processIdentifier, 0) != 0 && errno == ESRCH)
    }

    @Test @MainActor func refusesProcessOwnedByAnotherUser() throws {
        let suiteName = "PulseTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MetricsStore(settings: AppSettings(defaults: defaults))
        let rootProcess = TopProcess(
            pid: 1,
            uid: 0,
            startTime: ProcessInspector.identity(of: 1)?.startTime ?? 0,
            name: "launchd",
            footprint: 1,
            cpuPercent: 0
        )

        #expect(!rootProcess.isTerminable)
        store.terminate(rootProcess)
        #expect(store.processMessage?.contains("当前用户") == true)

        errno = 0
        let existenceCheck = kill(1, 0)
        #expect(existenceCheck == -1 && errno == EPERM)
    }
}
