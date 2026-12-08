// A tiny self-contained assertion harness, so the suite runs without XCTest.

import Foundation

enum Harness {
    nonisolated(unsafe) static var passed = 0
    nonisolated(unsafe) static var failures: [String] = []
    nonisolated(unsafe) static var currentTest = ""

    static func test(_ name: String, _ body: () throws -> Void) {
        currentTest = name
        do {
            try body()
        } catch {
            failures.append("\(name): threw \(error)")
        }
    }

    static func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        if condition {
            passed += 1
        } else {
            failures.append("\(currentTest): \(message())")
        }
    }

    static func equal<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ message: @autoclosure () -> String = ""
    ) {
        let ok = actual == expected
        if !ok {
            failures.append(
                "\(currentTest): expected \(expected), got \(actual). \(message())"
            )
        } else {
            passed += 1
        }
    }

    static func close(_ actual: Double, _ expected: Double, _ tolerance: Double = 0.0001) {
        let ok = abs(actual - expected) <= tolerance
        if !ok {
            failures.append("\(currentTest): expected \(expected) ± \(tolerance), got \(actual)")
        } else {
            passed += 1
        }
    }

    static func throwsError(_ body: () throws -> Void, _ message: @autoclosure () -> String) {
        do {
            try body()
            failures.append("\(currentTest): expected an error. \(message())")
        } catch {
            passed += 1
        }
    }

    static func finish() -> Never {
        print("PASSED: \(passed)")
        if failures.isEmpty {
            print("RESULT: ALL TESTS PASSED")
            exit(0)
        }
        print("FAILURES: \(failures.count)")
        for failure in failures { print("  - \(failure)") }
        print("RESULT: FAILED")
        exit(1)
    }
}
