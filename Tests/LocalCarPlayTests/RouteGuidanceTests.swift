import XCTest
@testable import LocalCarPlayCore

final class RouteGuidanceTests: XCTestCase {
    // MARK: - Wire helpers

    private func tlv(_ id: UInt16, _ value: Data) -> Data {
        var data = Data()
        data.putBE16(UInt16(value.count + 4)); data.putBE16(id); data.append(value)
        return data
    }
    private func u8(_ id: UInt16, _ value: UInt8) -> Data { tlv(id, Data([value])) }
    private func u16(_ id: UInt16, _ value: UInt16) -> Data { tlv(id, Data([UInt8(value >> 8), UInt8(value & 0xff)])) }
    private func i16(_ id: UInt16, _ value: Int16) -> Data {
        tlv(id, Data([UInt8(UInt16(bitPattern: value) >> 8), UInt8(UInt16(bitPattern: value) & 0xff)]))
    }
    private func u32(_ id: UInt16, _ value: UInt32) -> Data {
        var bytes = Data()
        for shift in stride(from: 24, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
        return tlv(id, bytes)
    }
    private func u64(_ id: UInt16, _ value: UInt64) -> Data {
        var bytes = Data()
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
        return tlv(id, bytes)
    }
    private func text(_ id: UInt16, _ value: String) -> Data { tlv(id, Data(value.utf8) + Data([0])) }
    private func u16List(_ id: UInt16, _ values: [UInt16]) -> Data {
        var bytes = Data()
        for value in values { bytes.putBE16(value) }
        return tlv(id, bytes)
    }

    // MARK: - Identification

    func testIdentificationDeclaresTheRouteGuidanceComponent() throws {
        let message = try AccessoryMessages.identification(name: "Test", deviceID: "02:03:04:05:06:07")
        let component = try XCTUnwrap(message.parameters.first { $0.id == 30 },
                                       "parameter 30 is what makes the iPhone stream route guidance")
        let inner = try IAP2Parameter.parse(component.value)
        XCTAssertEqual(inner.first { $0.id == 0 }?.value, Data([0x00, 0x10]), "identifier must match 0x5200")
        XCTAssertEqual(inner.first { $0.id == 1 }?.value, Data("RouteGuidanceDisplayComponent\0".utf8))
        // The lane capacity TLVs must be at 7 and 8; a shorter form makes iOS refuse 0x5204.
        XCTAssertEqual(inner.first { $0.id == 6 }?.value, Data([0x00, 0x06]))
        XCTAssertEqual(inner.first { $0.id == 7 }?.value, Data([0x01, 0x00]))
        XCTAssertEqual(inner.first { $0.id == 8 }?.value, Data([0x00, 0x06]))
        XCTAssertEqual(inner.count, 9)
    }

    func testMessageCapabilityListsIncludeRouteGuidance() throws {
        let message = try AccessoryMessages.identification(name: "Test", deviceID: "02:03:04:05:06:07")
        let sent = try XCTUnwrap(message.parameters.first { $0.id == 6 }).value
        let received = try XCTUnwrap(message.parameters.first { $0.id == 7 }).value
        func ids(_ data: Data) -> [UInt16] { (0..<(data.count / 2)).map { data.be16($0 * 2) } }
        XCTAssertTrue(ids(sent).contains(0x4301), "CarPlay start must stay declared")
        XCTAssertTrue(ids(sent).contains(0x5200))
        XCTAssertTrue(ids(sent).contains(0x5203))
        XCTAssertTrue(ids(received).contains(0x4300), "CarPlay availability must stay declared")
        XCTAssertTrue(ids(received).contains(0x5201))
        XCTAssertTrue(ids(received).contains(0x5202))
        XCTAssertTrue(ids(received).contains(0x5204), "lane guidance needs an explicit declaration")
        XCTAssertEqual(sent.count % 2, 0, "a u16 list must be an even number of bytes")
        XCTAssertEqual(received.count % 2, 0)
    }

    func testStartUpdatesUsesTheSameComponentIdentifier() throws {
        let message = try IAP2RouteGuidance.startUpdatesMessage()
        XCTAssertEqual(message.id, 0x5200)
        XCTAssertEqual(message.parameters.first { $0.id == 0 }?.value, Data([0x00, 0x10]))
        XCTAssertEqual(message.parameters.first { $0.id == 1 }?.value, Data(), "presence-only request")
        XCTAssertEqual(message.parameters.first { $0.id == 2 }?.value, Data())
        XCTAssertEqual(message.parameters.first { $0.id == 3 }?.value, Data())
        XCTAssertEqual(message.parameters.count, 4)
        // The frame must survive a full encode/parse round trip.
        let decoded = try IAP2Message.parse(message.encoded())
        XCTAssertEqual(decoded.id, 0x5200)
        XCTAssertEqual(decoded.parameters.count, 4)
    }

    func testStopUpdatesCarriesOnlyTheComponentIdentifier() throws {
        let message = try IAP2RouteGuidance.stopUpdatesMessage()
        XCTAssertEqual(message.id, 0x5203)
        XCTAssertEqual(message.parameters.count, 1)
        XCTAssertEqual(message.parameters.first?.value, Data([0x00, 0x10]))
    }

    // MARK: - 0x5201 route update

    func testRouteUpdateParsesEveryDocumentedField() throws {
        var body = Data()
        body += u16List(0x00, [0x0010])
        body += u8(0x01, 1)                       // RouteGuidanceState.routeSet
        body += u8(0x02, 2)                       // ManeuverState
        body += text(0x03, "中山路")
        body += text(0x04, "市政府")
        body += u64(0x05, 1_800_000_000)
        body += u64(0x06, 900)
        body += u32(0x07, 12_000)
        body += text(0x08, "12 公里")
        body += u8(0x09, 0)                       // kilometres
        body += u32(0x0A, 850)
        body += text(0x0B, "850 米")
        body += u8(0x0C, 2)                       // metres
        body += u16List(0x0D, [7, 8, 9])
        body += u16(0x0E, 3)
        body += u8(0x0F, 1)
        body += u16(0x10, 0)
        body += u16(0x11, 2)
        body += u8(0x12, 1)
        body += text(0x13, "Apple 地图")
        body += u8(0x14, 1)
        body += u16(0x1A, 42)                     // unpublished type, must be preserved

        let route = try IAP2RouteGuidanceParser.parseRouteUpdate(body)
        XCTAssertEqual(route.componentIDs, [0x0010])
        XCTAssertEqual(route.state, .routeSet)
        XCTAssertEqual(route.maneuverState, 2)
        XCTAssertEqual(route.currentRoadName, "中山路")
        XCTAssertEqual(route.destinationName, "市政府")
        XCTAssertEqual(route.estimatedTimeOfArrival, 1_800_000_000)
        XCTAssertEqual(route.timeRemaining, 900)
        XCTAssertEqual(route.distanceRemaining, 12_000)
        XCTAssertEqual(route.distanceRemainingDisplayString, "12 公里")
        XCTAssertEqual(route.distanceRemainingUnit, .kilometers)
        XCTAssertEqual(route.distanceToNextManeuver, 850)
        XCTAssertEqual(route.distanceToNextManeuverDisplayString, "850 米")
        XCTAssertEqual(route.distanceToNextManeuverUnit, .meters)
        XCTAssertEqual(route.maneuverList, [7, 8, 9])
        XCTAssertEqual(route.maneuverCount, 3)
        XCTAssertEqual(route.beingShownInApp, true)
        XCTAssertEqual(route.laneGuidanceIndex, 0)
        XCTAssertEqual(route.laneGuidanceTotal, 2)
        XCTAssertEqual(route.laneGuidanceShowing, true)
        XCTAssertEqual(route.sourceName, "Apple 地图")
        XCTAssertEqual(route.sourceSupportsRouteGuidance, true)
        XCTAssertEqual(route.unrecognised.map(\.id), [0x1A], "an unknown parameter must be preserved, not dropped")
    }

    func testRouteStatesThatEndTheRoute() {
        XCTAssertTrue(IAP2RouteGuidanceState.noRouteSet.endsRoute)
        XCTAssertTrue(IAP2RouteGuidanceState.arrived.endsRoute)
        for state in [IAP2RouteGuidanceState.routeSet, .loading, .locating, .rerouting, .proceedToRoute] {
            XCTAssertFalse(state.endsRoute, "\(state) must keep the route alive")
        }
        XCTAssertEqual(IAP2RouteGuidanceState(rawValue: 9), nil, "an unpublished state must not be invented")
    }

    // MARK: - 0x5202 maneuver update

    func testManeuverParsesRepeatedAnglesAndExitInfo() throws {
        var body = Data()
        body += u16List(0x00, [0x0010])
        body += u16(0x01, 7)
        body += text(0x02, "右转进入中山路")
        body += u8(0x03, 2)                       // rightTurn
        body += text(0x04, "中山路")
        body += u32(0x05, 300)
        body += text(0x06, "300 米")
        body += u8(0x07, 2)
        body += u8(0x08, 0)                       // right-hand traffic
        body += u8(0x09, 0)                       // intersection
        body += i16(0x0A, -45)
        body += i16(0x0A, 90)                     // repeated parameter, order matters
        body += i16(0x0B, 1000)                   // omitted-angle sentinel
        body += u16(0x0C, 1)
        body += text(0x0D, "出口 12")

        let maneuver = try IAP2RouteGuidanceParser.parseManeuver(body)
        XCTAssertEqual(maneuver.index, 7)
        XCTAssertEqual(maneuver.description, "右转进入中山路")
        XCTAssertEqual(maneuver.type, .rightTurn)
        XCTAssertEqual(maneuver.afterRoadName, "中山路")
        XCTAssertEqual(maneuver.distanceBetween, 300)
        XCTAssertEqual(maneuver.distanceBetweenUnit, .meters)
        XCTAssertEqual(maneuver.drivingSide, .right)
        XCTAssertEqual(maneuver.junctionType, 0)
        XCTAssertEqual(maneuver.junctionElementAngles, [-45, 90], "repeated angles must keep wire order")
        XCTAssertEqual(maneuver.junctionExitAngle, 1000)
        XCTAssertEqual(maneuver.linkedLaneGuidanceIndex, 1)
        XCTAssertEqual(maneuver.exitInfo, "出口 12")
    }

    func testEveryDocumentedManeuverTypeRoundTrips() {
        for raw in 0...53 {
            let type = IAP2ManeuverType.from(raw)
            XCTAssertEqual(type.rawValue, raw, "type \(raw) must keep its published value")
        }
        XCTAssertEqual(IAP2ManeuverType.from(255), .notSet)
        XCTAssertEqual(IAP2ManeuverType.from(255).rawValue, 255)
        XCTAssertEqual(IAP2ManeuverType.from(28), .roundaboutExit(1))
        XCTAssertEqual(IAP2ManeuverType.from(46), .roundaboutExit(19))
        XCTAssertEqual(IAP2ManeuverType.from(99), .unknown(99), "an unpublished value must stay verbatim")
        XCTAssertEqual(IAP2ManeuverType.from(99).rawValue, 99)
    }

    // MARK: - 0x5204 lane guidance

    func testLaneGuidanceSplitsRecordsOnEachIndex() throws {
        var lanes = Data()
        lanes += u16(0x00, 0)
        lanes += u8(0x01, 0)                      // not good
        lanes += u16(0x02, 1000)                  // unknown sentinel
        lanes += u16(0x00, 1)
        lanes += u8(0x01, 2)                      // preferred
        lanes += u16(0x02, 270)
        lanes += u16(0x03, 270)                   // highlight is authoritative
        var body = Data()
        body += u16List(0x00, [0x0010])
        body += u16(0x01, 0)
        body += tlv(0x02, lanes)
        body += text(0x03, "靠左两条车道")

        let guidance = try IAP2RouteGuidanceParser.parseLaneGuidance(body)
        XCTAssertEqual(guidance.laneGuidanceIndex, 0)
        XCTAssertEqual(guidance.description, "靠左两条车道")
        XCTAssertEqual(guidance.lanes.count, 2)
        XCTAssertEqual(guidance.lanes[0].index, 0)
        XCTAssertEqual(guidance.lanes[0].status, 0)
        XCTAssertEqual(guidance.lanes[0].angles, [1000])
        XCTAssertNil(guidance.lanes[0].angleHighlight)
        XCTAssertEqual(guidance.lanes[1].index, 1)
        XCTAssertEqual(guidance.lanes[1].status, 2)
        XCTAssertEqual(guidance.lanes[1].angleHighlight, 270)
    }

    // MARK: - State cache

    func testActiveManeuverJoinsTheRouteListWithTheManeuverCache() throws {
        let state = IAP2RouteState()
        // A 0x5202 may arrive before the 0x5201 that makes it current.
        var maneuverBody = Data()
        maneuverBody += u16(0x01, 7)
        maneuverBody += u8(0x03, 2)
        maneuverBody += text(0x04, "中山路")
        state.apply(try IAP2RouteGuidanceParser.parseManeuver(maneuverBody))
        XCTAssertNil(state.activeManeuver, "no route update means nothing is current yet")

        var routeBody = Data()
        routeBody += u8(0x01, 1)
        routeBody += u16List(0x0D, [7, 8])
        routeBody += u32(0x0A, 850)
        routeBody += u8(0x14, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(routeBody))
        XCTAssertEqual(state.activeManeuver?.index, 7)
        XCTAssertEqual(state.activeManeuver?.type, .rightTurn)
    }

    func testAnAppWithoutRouteGuidanceSupportShowsNothing() throws {
        let state = IAP2RouteState()
        var maneuverBody = Data()
        maneuverBody += u16(0x01, 1)
        maneuverBody += u8(0x03, 1)
        state.apply(try IAP2RouteGuidanceParser.parseManeuver(maneuverBody))
        var routeBody = Data()
        routeBody += u8(0x01, 1)
        routeBody += u16List(0x0D, [1])
        routeBody += u8(0x14, 0)                  // sourceSupportsRouteGuidance = false
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(routeBody))
        XCTAssertNil(state.activeManeuver,
                     "an app that does not opt in must not produce an arrow")
    }

    func testAnEndedRouteClearsTheActiveManeuver() throws {
        let state = IAP2RouteState()
        var maneuverBody = Data()
        maneuverBody += u16(0x01, 1)
        maneuverBody += u8(0x03, 1)
        state.apply(try IAP2RouteGuidanceParser.parseManeuver(maneuverBody))
        for ended in [IAP2RouteGuidanceState.noRouteSet, .arrived] {
            var routeBody = Data()
            routeBody += u8(0x01, UInt8(ended.rawValue))
            routeBody += u16List(0x0D, [1])
            state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(routeBody))
            XCTAssertNil(state.activeManeuver, "\(ended) must clear the cluster card")
        }
    }

    func testAnEmptyManeuverListIsTransientAndThenExpires() throws {
        var now = 0.0
        let state = IAP2RouteState(clock: { now })
        var body = Data()
        body += u8(0x01, 1)
        body += u16List(0x0D, [])
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(body))
        XCTAssertFalse(state.emptyListExpired)
        now = IAP2RouteState.emptyListGraceSeconds - 0.1
        XCTAssertFalse(state.emptyListExpired, "an empty list is normal while rerouting")
        now = IAP2RouteState.emptyListGraceSeconds + 0.1
        XCTAssertTrue(state.emptyListExpired)
    }

    func testStaleRouteIsReported() throws {
        var now = 0.0
        let state = IAP2RouteState(clock: { now })
        XCTAssertTrue(state.isStale, "a state with no update is stale")
        var body = Data()
        body += u8(0x01, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(body))
        XCTAssertFalse(state.isStale)
        now = IAP2RouteState.staleRouteSeconds + 1
        XCTAssertTrue(state.isStale)
    }

    func testResetClearsEveryCache() throws {
        let state = IAP2RouteState()
        var maneuverBody = Data()
        maneuverBody += u16(0x01, 1)
        state.apply(try IAP2RouteGuidanceParser.parseManeuver(maneuverBody))
        var routeBody = Data()
        routeBody += u8(0x01, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(routeBody))
        XCTAssertEqual(state.cachedManeuverCount, 1)
        state.reset()
        XCTAssertEqual(state.cachedManeuverCount, 0)
        XCTAssertNil(state.update)
        XCTAssertNil(state.activeManeuver)
        XCTAssertTrue(state.isStale)
    }

    // MARK: - Parser robustness

    func testTruncatedScalarsAreIgnoredRatherThanMisread() throws {
        var body = Data()
        body += tlv(0x07, Data([0x01, 0x02]))     // u32 with only two bytes
        body += tlv(0x05, Data([0x01]))           // u64 with one byte
        body += tlv(0x0D, Data([0x00]))           // u16 list with one byte
        let route = try IAP2RouteGuidanceParser.parseRouteUpdate(body)
        XCTAssertNil(route.distanceRemaining)
        XCTAssertNil(route.estimatedTimeOfArrival)
        XCTAssertEqual(route.maneuverList, [])
    }

    func testAnEmptyBodyParsesToAnEmptyRoute() throws {
        let route = try IAP2RouteGuidanceParser.parseRouteUpdate(Data())
        XCTAssertNil(route.state)
        XCTAssertNil(route.sourceSupportsRouteGuidance)
        XCTAssertEqual(route.maneuverList, [])
        XCTAssertNil(IAP2RouteState().activeManeuver)
    }

    func testNegativeAnglesSurviveTheSignedRead() throws {
        var body = Data()
        body += i16(0x0B, -90)
        let maneuver = try IAP2RouteGuidanceParser.parseManeuver(body)
        XCTAssertEqual(maneuver.junctionExitAngle, -90)
    }
}
