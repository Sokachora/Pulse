import Foundation
import Testing
@testable import Pulse

@Suite("History store")
struct HistoryStoreTests {
    private func makeSample(
        at date: Date,
        cpu: Double = 10,
        memoryUsed: UInt64 = 4_000_000_000
    ) -> HistorySample {
        HistorySample(
            timestamp: date,
            cpuUsage: cpu,
            memoryUsed: memoryUsed,
            memoryTotal: 8_000_000_000,
            pressure: .normal,
            networkDown: 1_024,
            networkUp: 512,
            diskRead: 2_048,
            diskWrite: 1_024,
            batteryPercent: 80
        )
    }

    @Test func storesAndReadsSamplesInOrder() async throws {
        let store = HistoryStore(path: ":memory:")
        #expect(store.openError == nil)

        let now = Date()
        let samples = (0..<5).map { offset in
            makeSample(at: now.addingTimeInterval(Double(offset) - 4), cpu: Double(offset))
        }
        for sample in samples {
            store.insert(sample)
        }

        let recent = await store.recent(since: now.addingTimeInterval(-30), limit: 10)
        #expect(recent.count == 5)
        #expect(recent.map(\.cpuUsage) == [0, 1, 2, 3, 4])
        #expect(await store.count() == 5)
    }

    @Test func bucketsSamplesAndKeepsWorstPressure() async throws {
        let store = HistoryStore(path: ":memory:")
        #expect(store.openError == nil)

        let now = Date()
        for offset in 0..<6 {
            var sample = makeSample(at: now.addingTimeInterval(Double(offset) - 5))
            sample.cpuUsage = Double(offset * 10)
            if offset == 3 {
                sample.pressure = .critical
            }
            store.insert(sample)
        }

        let buckets = await store.bucketed(range: .minute, now: now.addingTimeInterval(1))
        #expect(!buckets.isEmpty)
        #expect(buckets.contains { $0.pressure == .critical })
        #expect(buckets.allSatisfy { $0.memoryTotal == 8_000_000_000 })
    }

    @Test func pruneRemovesOldSamples() async throws {
        let store = HistoryStore(path: ":memory:")
        #expect(store.openError == nil)

        let now = Date()
        store.insert(makeSample(at: now.addingTimeInterval(-3 * 86_400)))
        store.insert(makeSample(at: now))

        await store.prune(olderThan: now.addingTimeInterval(-86_400))
        #expect(await store.count() == 1)
    }

    @Test func clearRemovesEverything() async throws {
        let store = HistoryStore(path: ":memory:")
        #expect(store.openError == nil)

        store.insert(makeSample(at: Date()))
        #expect(await store.count() == 1)

        await store.clear()
        #expect(await store.count() == 0)
        #expect(await store.allSamples().isEmpty)
    }
}
