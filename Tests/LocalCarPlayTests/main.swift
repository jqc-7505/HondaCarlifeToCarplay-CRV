import Foundation
import XCTest

let suite = XCTestSuite(name: "LocalCarPlayCore")
let bonjourOnly = ProcessInfo.processInfo.arguments.contains("--bonjour-only")
let all = [AccessoryMessagesTests.defaultTestSuite, PairingTests.defaultTestSuite,
             PairSetupTests.defaultTestSuite, ScreenStreamTests.defaultTestSuite,
             AudioStreamTests.defaultTestSuite, ProtocolTests.defaultTestSuite,
             LocalIdentityResourceTests.defaultTestSuite, BonjourAdvertisementTests.defaultTestSuite,
             RouteGuidanceTests.defaultTestSuite, RouteGuidanceBridgeTests.defaultTestSuite,
             PreviewFrameGateTests.defaultTestSuite]
for test in bonjourOnly ? [BonjourAdvertisementTests.defaultTestSuite] : all { suite.addTest(test) }
suite.run()
guard let result = suite.testRun, result.executionCount > 0 else {
    print("LOCAL_CARPLAY_TESTS: NO TESTS EXECUTED"); exit(2)
}
// A suite that silently stopped discovering tests must not look like a pass.
let expected = bonjourOnly ? 3 : 44 + RouteGuidanceTests.defaultTestSuite.tests.count
    + RouteGuidanceBridgeTests.defaultTestSuite.tests.count + PreviewFrameGateTests.defaultTestSuite.tests.count
guard result.executionCount == expected else {
    print("LOCAL_CARPLAY_TESTS: EXPECTED \(expected) EXECUTED, GOT \(result.executionCount)"); exit(2)
}
print("LOCAL_CARPLAY_TESTS: \(result.executionCount) executed, \(result.totalFailureCount) failures")
exit(result.hasSucceeded ? 0 : 1)
