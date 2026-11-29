import Foundation
import SQLite3

/// Local, bounded sample history in SQLite.
///
/// All database work runs on a private serial queue; async accessors suspend
/// and resume with the result. The store is intentionally optional: if the
/// database cannot be opened the app keeps running with its in-memory history.
final class HistoryStore: @unchecked Sendable {
    private static let sampleColumns =
        "ts, cpu, mem_used, mem_total, pressure, net_down, net_up, disk_read, disk_write, battery"

    private let queue = DispatchQueue(
        label: "com.sokach.pulse.history-store",
        qos: .utility
    )
    private var db: OpaquePointer?
    let fileURL: URL?
    private(set) var openError: String?

    init(path: String, fileURL: URL? = nil) {
        self.fileURL = fileURL

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            openError = handle.map { String(cString: sqlite3_errmsg($0)) }
                ?? "无法打开历史数据库"
            sqlite3_close(handle)
            return
        }
        db = handle
        sqlite3_busy_timeout(handle, 2_000)

        guard execute("PRAGMA journal_mode=WAL;"), execute("PRAGMA synchronous=NORMAL;") else {
            openError = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle)
            db = nil
            return
        }

        let schema = """
        CREATE TABLE IF NOT EXISTS samples (
            ts REAL PRIMARY KEY,
            cpu REAL NOT NULL,
            mem_used INTEGER NOT NULL,
            mem_total INTEGER NOT NULL,
            pressure TEXT NOT NULL,
            net_down REAL NOT NULL,
            net_up REAL NOT NULL,
            disk_read REAL NOT NULL,
            disk_write REAL NOT NULL,
            battery INTEGER
        );
        """
        guard execute(schema) else {
            openError = String(cString: sqlite3_errmsg(handle))
            sqlite3_close(handle)
            db = nil
            return
        }
        execute("PRAGMA user_version=1;")
    }

    // No deinit close: a queue block that releases the last reference runs on
    // this store's own serial queue, where `queue.sync` would deadlock and
    // trap. The app creates one store for its lifetime; the file and socket
    // are closed by the process.

    /// Opens the database in Application Support. Returns nil (and the app
    /// falls back to in-memory history) when the folder or file is unusable.
    static func defaultStore() -> HistoryStore? {
        guard let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }

        let directory = support.appendingPathComponent("Pulse", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        } catch {
            return nil
        }

        let url = directory.appendingPathComponent("history.sqlite3")
        let store = HistoryStore(path: url.path, fileURL: url)
        return store.openError == nil ? store : nil
    }

    // MARK: - Writes

    func insert(_ sample: HistorySample) {
        queue.async {
            self.insertSync(sample)
        }
    }

    func prune(olderThan date: Date) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.pruneSync(olderThan: date.timeIntervalSince1970)
                continuation.resume()
            }
        }
    }

    func clear() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.execute("DELETE FROM samples;")
                self.execute("VACUUM;")
                continuation.resume()
            }
        }
    }

    // MARK: - Reads

    func recent(since date: Date, limit: Int) async -> [HistorySample] {
        await withCheckedContinuation { continuation in
            queue.async {
                let rows = self.querySamples(
                    """
                    SELECT \(Self.sampleColumns) FROM samples
                    WHERE ts >= ? ORDER BY ts DESC LIMIT ?;
                    """
                ) { statement in
                    sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
                    sqlite3_bind_int(statement, 2, Int32(limit))
                }
                continuation.resume(returning: rows.reversed())
            }
        }
    }

    func allSamples() async -> [HistorySample] {
        await withCheckedContinuation { continuation in
            queue.async {
                let rows = self.querySamples(
                    "SELECT \(Self.sampleColumns) FROM samples ORDER BY ts ASC;"
                ) { _ in }
                continuation.resume(returning: rows)
            }
        }
    }

    /// Averages raw samples into buckets so a 7-day range still renders as a
    /// few hundred points. Memory total is the max in the bucket; pressure is
    /// the worst value seen, so a short spike is not averaged away.
    func bucketed(range: HistoryRange, now: Date = Date()) async -> [HistorySample] {
        let start = range.startDate(now: now).timeIntervalSince1970
        let bucketSize = range.bucketSeconds
        return await withCheckedContinuation { continuation in
            queue.async {
                var samples: [HistorySample] = []
                guard let statement = self.prepare(
                    """
                    SELECT
                        CAST((ts - ?1) / ?2 AS INTEGER) AS bucket,
                        AVG(cpu), AVG(mem_used), MAX(mem_total),
                        MAX(CASE pressure
                            WHEN 'critical' THEN 2
                            WHEN 'warning' THEN 1
                            ELSE 0 END),
                        AVG(net_down), AVG(net_up), AVG(disk_read), AVG(disk_write),
                        AVG(battery)
                    FROM samples
                    WHERE ts >= ?1
                    GROUP BY bucket
                    ORDER BY bucket ASC;
                    """
                ) else {
                    continuation.resume(returning: [])
                    return
                }
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_double(statement, 1, start)
                sqlite3_bind_double(statement, 2, bucketSize)

                while sqlite3_step(statement) == SQLITE_ROW {
                    let index = sqlite3_column_int64(statement, 0)
                    let severity = sqlite3_column_int(statement, 4)
                    let pressure: MemoryPressure = severity >= 2
                        ? .critical
                        : (severity == 1 ? .warning : .normal)
                    let battery: Int? = sqlite3_column_type(statement, 9) == SQLITE_NULL
                        ? nil
                        : Int(sqlite3_column_double(statement, 9).rounded())
                    samples.append(
                        HistorySample(
                            timestamp: Date(
                                timeIntervalSince1970:
                                    start + (Double(index) + 0.5) * bucketSize
                            ),
                            cpuUsage: sqlite3_column_double(statement, 1),
                            memoryUsed: UInt64(
                                max(0, sqlite3_column_double(statement, 2).rounded())
                            ),
                            memoryTotal: UInt64(
                                max(0, sqlite3_column_int64(statement, 3))
                            ),
                            pressure: pressure,
                            networkDown: sqlite3_column_double(statement, 5),
                            networkUp: sqlite3_column_double(statement, 6),
                            diskRead: sqlite3_column_double(statement, 7),
                            diskWrite: sqlite3_column_double(statement, 8),
                            batteryPercent: battery
                        )
                    )
                }
                continuation.resume(returning: samples)
            }
        }
    }

    func count() async -> Int {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let statement = self.prepare("SELECT COUNT(*) FROM samples;") else {
                    continuation.resume(returning: 0)
                    return
                }
                defer { sqlite3_finalize(statement) }
                let count = sqlite3_step(statement) == SQLITE_ROW
                    ? Int(sqlite3_column_int64(statement, 0))
                    : 0
                continuation.resume(returning: count)
            }
        }
    }

    /// Database file size including WAL, in bytes.
    var fileSize: Int64 {
        guard let fileURL else { return 0 }
        let manager = FileManager.default
        let paths = [
            fileURL.path,
            fileURL.path + "-wal",
            fileURL.path + "-shm"
        ]
        return paths.reduce(0) { total, path in
            guard let attributes = try? manager.attributesOfItem(atPath: path),
                  let size = attributes[.size] as? NSNumber else { return total }
            return total + size.int64Value
        }
    }

    // MARK: - SQLite helpers

    private func insertSync(_ sample: HistorySample) {
        guard let statement = prepare(
            """
            INSERT OR REPLACE INTO samples
                (\(Self.sampleColumns))
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        ) else { return }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_double(statement, 1, sample.timestamp.timeIntervalSince1970)
        sqlite3_bind_double(statement, 2, sample.cpuUsage)
        sqlite3_bind_int64(statement, 3, Int64(sample.memoryUsed))
        sqlite3_bind_int64(statement, 4, Int64(sample.memoryTotal))
        sqlite3_bind_text(statement, 5, sample.pressure.rawValue, -1, SQLITE_TRANSIENT)
        sqlite3_bind_double(statement, 6, sample.networkDown)
        sqlite3_bind_double(statement, 7, sample.networkUp)
        sqlite3_bind_double(statement, 8, sample.diskRead)
        sqlite3_bind_double(statement, 9, sample.diskWrite)
        if let battery = sample.batteryPercent {
            sqlite3_bind_int(statement, 10, Int32(battery))
        } else {
            sqlite3_bind_null(statement, 10)
        }

        // A failed insert (for example a locked database) is ignored: the
        // in-memory history keeps the UI working.
        _ = sqlite3_step(statement)
    }

    private func pruneSync(olderThan timestamp: TimeInterval) {
        guard let statement = prepare("DELETE FROM samples WHERE ts < ?;") else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, timestamp)
        _ = sqlite3_step(statement)
    }

    private func querySamples(
        _ sql: String,
        bind: (OpaquePointer) -> Void
    ) -> [HistorySample] {
        guard let statement = prepare(sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        bind(statement)

        var samples: [HistorySample] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let pressure = sqlite3_column_text(statement, 4).map {
                MemoryPressure(rawValue: String(cString: $0)) ?? .normal
            } ?? .normal
            let battery: Int? = sqlite3_column_type(statement, 9) == SQLITE_NULL
                ? nil
                : Int(sqlite3_column_int(statement, 9))
            samples.append(
                HistorySample(
                    timestamp: Date(
                        timeIntervalSince1970: sqlite3_column_double(statement, 0)
                    ),
                    cpuUsage: sqlite3_column_double(statement, 1),
                    memoryUsed: UInt64(max(0, sqlite3_column_int64(statement, 2))),
                    memoryTotal: UInt64(max(0, sqlite3_column_int64(statement, 3))),
                    pressure: pressure,
                    networkDown: sqlite3_column_double(statement, 5),
                    networkUp: sqlite3_column_double(statement, 6),
                    diskRead: sqlite3_column_double(statement, 7),
                    diskWrite: sqlite3_column_double(statement, 8),
                    batteryPercent: battery
                )
            )
        }
        return samples
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        return statement
    }

    @discardableResult
    private func execute(_ sql: String) -> Bool {
        guard let db else { return false }
        var error: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &error)
        if let error { sqlite3_free(error) }
        return result == SQLITE_OK
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
