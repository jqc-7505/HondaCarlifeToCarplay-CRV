import Foundation
@testable import CarLifeKit

enum LogFileTests {
    private static func scratch() -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("xingge-logfile-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func date(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int, _ minute: Int, _ second: Int
    ) -> Date {
        Calendar.current.date(from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second
        ))!
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func write(_ text: String, to directory: URL, name: String, modified: Date) throws {
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    static func run() {
        Harness.test("a relaunch reads the previous run back from the file") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let first = CarLifeLogFile(name: "xingge.log", directory: directory)
            first.append("[10:00:00] handshake failed phase=awaiting_version")
            first.append("[10:00:01] wired_scan count=0")
            first.flush()
            // A second instance models the relaunch: the file, not memory, holds the history.
            let second = CarLifeLogFile(name: "xingge.log", directory: directory)
            let tail = second.tail(limit: 300)
            Harness.equal(tail.count, 2)
            Harness.expect(tail.first?.contains("handshake failed") == true, "oldest line survives")
            Harness.expect(tail.last?.contains("wired_scan") == true, "newest line survives")
        }

        Harness.test("the tail limit keeps the newest lines only") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = CarLifeLogFile(name: "xingge.log", directory: directory)
            for index in 1...10 { log.append("line \(index)") }
            log.flush()
            let tail = log.tail(limit: 3)
            Harness.equal(tail.count, 3)
            Harness.equal(tail.first, "line 8")
            Harness.equal(tail.last, "line 10")
        }

        Harness.test("an empty or missing file restores nothing") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = CarLifeLogFile(name: "absent.log", directory: directory)
            Harness.equal(log.tail(), [])
        }

        Harness.test("a clear empties the file so a relaunch cannot restore it") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = CarLifeLogFile(name: "xingge.log", directory: directory)
            log.append("old handshake failed phase=awaiting_version")
            log.flush()
            Harness.equal(log.tail().count, 1, "the old run is on disk before clearing")

            log.reset()
            // The clear must complete before the marker is written, otherwise an append queued
            // before the clear could land afterwards and resurrect the old run.
            log.append("log_cleared_by_user")
            log.flush()

            let reopened = CarLifeLogFile(name: "xingge.log", directory: directory)
            let tail = reopened.tail()
            Harness.equal(tail.count, 1, "only the marker survives a clear")
            Harness.equal(tail.first, "log_cleared_by_user")
            Harness.expect(!tail.contains { $0.contains("old handshake") }, "the old run is gone")
        }

        Harness.test("clearing an empty or missing log is safe") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = CarLifeLogFile(name: "absent.log", directory: directory)
            log.reset()
            log.reset()
            Harness.equal(log.tail(), [])
            log.append("after two resets")
            log.flush()
            Harness.equal(log.tail(), ["after two resets"])
        }

        Harness.test("a clear is not undone by appends queued before it") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = CarLifeLogFile(name: "xingge.log", directory: directory)
            for index in 1...20 { log.append("queued \(index)") }
            log.reset()
            log.append("marker")
            log.flush()
            Harness.equal(log.tail(), ["marker"], "nothing queued before the clear may reappear")
        }

        Harness.test("dated lines older than two days are removed and the boundary survives") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let now = date(2026, 12, 8, 12, 0, 0)
            let log = CarLifeLogFile(
                name: "xingge.log", directory: directory,
                retention: 2 * 24 * 60 * 60, now: { now }
            )
            log.append("[\(stamp(date(2026, 12, 5, 11, 59, 59)))] too-old")
            log.append("[\(stamp(date(2026, 12, 6, 12, 0, 0)))] boundary")
            log.append("[\(stamp(date(2026, 12, 8, 10, 0, 0)))] current")
            log.flush()
            let tail = log.tail()
            Harness.expect(!tail.contains { $0.contains("too-old") }, "a three-day-old line is removed")
            Harness.expect(tail.contains { $0.contains("boundary") }, "a line exactly at the cutoff survives")
            Harness.expect(tail.contains { $0.contains("current") }, "a recent line survives")
        }

        Harness.test("the default retention is two days") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let now = date(2026, 12, 8, 12, 0, 0)
            let log = CarLifeLogFile(name: "xingge.log", directory: directory, now: { now })
            log.append("[\(stamp(date(2026, 12, 5, 12, 0, 0)))] three-days-old")
            log.append("[\(stamp(date(2026, 12, 7, 12, 0, 0)))] one-day-old")
            log.flush()
            let tail = log.tail()
            Harness.expect(!tail.contains { $0.contains("three-days-old") }, "the default is not longer than two days")
            Harness.expect(tail.contains { $0.contains("one-day-old") }, "recent lines survive the default")
        }

        Harness.test("legacy time-only lines are dated and cross midnight correctly") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let now = date(2026, 12, 8, 12, 0, 0)
            try? write(
                "[23:50:00] before-midnight\n[00:05:00] after-midnight\n[00:10:00] latest\n",
                to: directory, name: "xingge.log",
                modified: date(2026, 12, 8, 0, 10, 0)
            )
            let log = CarLifeLogFile(
                name: "xingge.log", directory: directory,
                retention: 2 * 24 * 60 * 60, now: { now }
            )
            let tail = log.tail()
            Harness.equal(tail.count, 3)
            Harness.expect(tail[0].hasPrefix("[2026-12-07 23:50:00]"), "the pre-midnight line gets the previous day")
            Harness.expect(tail[1].hasPrefix("[2026-12-08 00:05:00]"), "the post-midnight line gets the anchor day")
            Harness.expect(tail[2].hasPrefix("[2026-12-08 00:10:00]"), "the last line keeps the anchor time")
        }

        Harness.test("legacy migration runs before the first new append") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let now = date(2026, 12, 8, 12, 0, 0)
            try? write(
                "[23:50:00] before-midnight\n[00:10:00] latest\n",
                to: directory, name: "xingge.log",
                modified: date(2026, 12, 8, 0, 10, 0)
            )
            let log = CarLifeLogFile(
                name: "xingge.log", directory: directory,
                retention: 2 * 24 * 60 * 60, now: { now }
            )
            // Initialization must rewrite the legacy prefixes before ProbeModel appends a
            // dated launch line, otherwise the old records inherit the new line's date.
            let migrated = try? String(contentsOf: log.fileURL, encoding: .utf8)
            Harness.expect(migrated?.contains("[2026-12-08 00:10:00] latest") == true,
                           "the legacy file is dated during initialization")
            log.append("[2026-12-08 12:00:00] launch")
            log.flush()
            let tail = log.tail()
            Harness.expect(tail.contains { $0.contains("before-midnight") },
                           "a recent legacy record survives the first append")
            Harness.expect(tail.contains { $0.contains("launch") }, "the new line is present")
        }

        Harness.test("an undecodable log is never rewritten or truncated") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("xingge.log")
            let original = Data([0x5b, 0x31, 0x30, 0x3a, 0x30, 0x30, 0x3a, 0x30, 0x30, 0x5d, 0x20, 0xff, 0x0a])
            try? original.write(to: url)
            let log = CarLifeLogFile(
                name: "xingge.log", directory: directory,
                now: { date(2026, 12, 8, 12, 0, 0) }
            )
            log.flush()
            Harness.equal(try? Data(contentsOf: url), original,
                          "invalid UTF-8 must leave the original bytes untouched")
        }

        Harness.test("legacy time-only lines older than two days are removed") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let now = date(2026, 12, 8, 12, 0, 0)
            try? write(
                "[23:50:00] old-a\n[00:05:00] old-b\n[00:10:00] old-c\n",
                to: directory, name: "xingge.log",
                modified: date(2026, 12, 4, 0, 10, 0)
            )
            let log = CarLifeLogFile(
                name: "xingge.log", directory: directory,
                retention: 2 * 24 * 60 * 60, now: { now }
            )
            Harness.equal(log.tail(), [], "a four-day-old legacy file is cleared")
        }

        Harness.test("a legacy line without a parseable time is kept with its neighbour") {
            let directory = scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            let now = date(2026, 12, 8, 12, 0, 0)
            try? write(
                "[23:50:00] dated\ncontinuation\n[00:10:00] latest\n",
                to: directory, name: "xingge.log",
                modified: date(2026, 12, 8, 0, 10, 0)
            )
            let log = CarLifeLogFile(
                name: "xingge.log", directory: directory,
                retention: 2 * 24 * 60 * 60, now: { now }
            )
            let tail = log.tail()
            Harness.equal(tail.count, 3)
            Harness.expect(tail[1] == "continuation", "a continuation line is not rewritten")
        }
    }
}
