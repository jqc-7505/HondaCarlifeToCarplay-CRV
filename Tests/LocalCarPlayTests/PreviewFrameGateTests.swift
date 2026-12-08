import Foundation
import XCTest
@testable import LocalCarPlayCore

final class PreviewFrameGateTests: XCTestCase {
    private let idr = Data([0,0,0,1,0x65,0x88])
    private let predicted = Data([0,0,0,1,0x41,0x88])

    func testForwardingReadinessRequiresBothParametersAndAnIDRNotAVisiblePreview() throws {
        var source = CarPlaySourceFrameReadiness()
        let gate = PreviewFrameGate(); gate.setEnabled(false)
        let parameters = Data([0,0,0,1,0x67,66,0,30,0,0,0,1,0x68,0xce,0x3c,0x80])
        XCTAssertNil(try source.configurationForRandomAccess(idr, codec: .h264))
        XCTAssertNil(try source.configurationForRandomAccess(parameters, codec: .h264))
        XCTAssertNil(try source.configurationForRandomAccess(predicted, codec: .h264))
        XCTAssertNil(gate.admit(idr, codec: .h264), "preview remains suspended")
        XCTAssertNotNil(try source.configurationForRandomAccess(idr, codec: .h264), "car forwarding can recover independently")
    }

    func testForwardingReadinessDoesNotReuseParametersAcrossANewSourceRun() throws {
        var source = CarPlaySourceFrameReadiness()
        XCTAssertNil(try source.configurationForRandomAccess(predicted, codec: .h264))
        XCTAssertThrowsError(try source.configurationForRandomAccess(Data([0,1,2]), codec: .h264))
        XCTAssertNil(try source.configurationForRandomAccess(idr, codec: .h265))
    }

    func testOnlyAnActualEnableTransitionMeansFramesWereSkipped() {
        let gate = PreviewFrameGate()
        XCTAssertFalse(gate.setEnabled(true))
        XCTAssertTrue(gate.setEnabled(false))
        XCTAssertFalse(gate.setEnabled(false))
        XCTAssertTrue(gate.setEnabled(true))
        XCTAssertFalse(gate.setEnabled(true))
    }
    func testRepeatedForegroundCallbacksPreserveBackpressure() {
        let gate = PreviewFrameGate()
        for _ in 0..<8 { XCTAssertNotNil(gate.admit(idr, codec: .h264)) }
        for _ in 0..<20 { XCTAssertFalse(gate.setEnabled(true)) }
        XCTAssertNil(gate.admit(idr, codec: .h264))
    }
    func testTicketRemainsValidAcrossAnIdempotentEnable() throws {
        let gate = PreviewFrameGate()
        let ticket = try XCTUnwrap(gate.admit(idr, codec: .h264))
        for _ in 0..<7 { XCTAssertNotNil(gate.admit(idr, codec: .h264)) }
        XCTAssertFalse(gate.setEnabled(true))
        gate.finish(ticket)
        XCTAssertNotNil(gate.admit(idr, codec: .h264))
        XCTAssertNil(gate.admit(idr, codec: .h264))
    }
    func testDisabledPreviewRejectsFramesAndReenablesWithANewEpoch() throws {
        let gate = PreviewFrameGate()
        let old = try XCTUnwrap(gate.admit(idr, codec: .h264))
        gate.setEnabled(false)
        XCTAssertNil(gate.admit(idr, codec: .h264))
        gate.setEnabled(true)
        let current = try XCTUnwrap(gate.admit(idr, codec: .h264))
        XCTAssertNotEqual(old, current)
        for _ in 0..<7 { XCTAssertNotNil(gate.admit(idr, codec: .h264)) }
        gate.finish(old)
        XCTAssertNil(gate.admit(idr, codec: .h264))
        gate.finish(current)
        XCTAssertNil(gate.admit(idr, codec: .h264), "overload recovery still requires fewer than four pending frames")
        for _ in 0..<4 { gate.finish(current) }
        XCTAssertNotNil(gate.admit(idr, codec: .h264))
    }
    func testResetStartsEnabledWithoutInventingABackgroundGap() {
        let gate = PreviewFrameGate()
        gate.setEnabled(false); gate.reset()
        XCTAssertFalse(gate.setEnabled(true))
        XCTAssertNotNil(gate.admit(idr, codec: .h264))
    }
    func testOverloadStillWaitsForAnIDR() throws {
        let gate = PreviewFrameGate()
        var tickets: [UUID] = []
        for _ in 0..<8 { tickets.append(try XCTUnwrap(gate.admit(predicted, codec: .h264))) }
        XCTAssertNil(gate.admit(predicted, codec: .h264))
        for ticket in tickets.prefix(5) { gate.finish(ticket) }
        XCTAssertNil(gate.admit(predicted, codec: .h264))
        XCTAssertNotNil(gate.admit(idr, codec: .h264))
    }
}
