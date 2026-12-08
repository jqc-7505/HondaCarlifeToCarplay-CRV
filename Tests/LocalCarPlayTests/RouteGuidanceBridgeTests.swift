import XCTest
@testable import LocalCarPlayCore
@testable import CarLifeNavi

/// The bridge is the only code that turns iAP2 route guidance into CarLife messages, so every
/// path that can silently drop guidance is covered here.
final class RouteGuidanceBridgeTests: XCTestCase {
    private func tlv(_ id: UInt16, _ value: Data) -> Data {
        var data = Data()
        data.putBE16(UInt16(value.count + 4)); data.putBE16(id); data.append(value)
        return data
    }
    private func u8(_ id: UInt16, _ value: UInt8) -> Data { tlv(id, Data([value])) }
    private func u16(_ id: UInt16, _ value: UInt16) -> Data { tlv(id, Data([UInt8(value >> 8), UInt8(value & 0xff)])) }
    private func u32(_ id: UInt16, _ value: UInt32) -> Data {
        var bytes = Data()
        for shift in stride(from: 24, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
        return tlv(id, bytes)
    }
    private func text(_ id: UInt16, _ value: String) -> Data { tlv(id, Data(value.utf8) + Data([0])) }
    private func u16List(_ id: UInt16, _ values: [UInt16]) -> Data {
        var bytes = Data()
        for value in values { bytes.putBE16(value) }
        return tlv(id, bytes)
    }

    /// A mutable clock the state can read without capturing an `inout` parameter.
    final class Clock {
        var now = 0.0
    }

    /// A state holding one right-turn maneuver at index 1 and a route that names it.
    private func liveRoute(
        clock: Clock,
        maneuver: Data? = nil,
        route: Data? = nil
    ) throws -> IAP2RouteState {
        let state = IAP2RouteState(clock: { clock.now })
        var maneuverBody = maneuver ?? Data()
        if maneuver == nil {
            maneuverBody += u16(0x01, 1)
            maneuverBody += u8(0x03, 2)                       // rightTurn
            maneuverBody += text(0x04, "中山路")
            maneuverBody += u32(0x05, 850)                    // distanceBetween
        }
        state.apply(try IAP2RouteGuidanceParser.parseManeuver(maneuverBody))
        var routeBody = route ?? Data()
        if route == nil {
            routeBody += u8(0x01, 1)                          // routeSet
            routeBody += text(0x03, "当前路")
            routeBody += u32(0x0A, 850)                       // distanceToNextManeuver
            routeBody += u32(0x07, 5000)                      // distanceRemaining
            routeBody += u16List(0x0D, [1])
            routeBody += u8(0x14, 1)                          // sourceSupportsRouteGuidance
        }
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(routeBody))
        return state
    }

    // MARK: - The happy path

    func testActualRouteActivityDoesNotWaitForManeuverOrHUDataStart() throws {
        let clock = Clock(), state = IAP2RouteState(clock: { 0 })
        XCTAssertFalse(RouteGuidanceBridge.navigationIsActive(from: state))
        var route = u8(0x01, 1); route += u8(0x14, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(route))
        XCTAssertTrue(RouteGuidanceBridge.navigationIsActive(from: state))
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
        let live = try liveRoute(clock: clock)
        XCTAssertTrue(RouteGuidanceBridge.navigationIsActive(from: live))
        clock.now = 16
        XCTAssertFalse(RouteGuidanceBridge.navigationIsActive(from: live))
    }

    func testBlankAfterRoadFallsBackToCurrentRoad() throws {
        let clock = Clock()
        var maneuver = u16(0x01, 1); maneuver += u8(0x03, 2)
        maneuver += text(0x04, ""); maneuver += u32(0x05, 300)
        let state = try liveRoute(clock: clock, maneuver: maneuver)
        let next = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(next.roadName, "当前路")
        XCTAssertEqual(next.totalDistance, 850, "total cannot be smaller than distance remaining")
    }

    func testALiveRouteProducesAGuidancePoint() throws {
        let clock = Clock()
        let state = try liveRoute(clock: clock)
        let info = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(info.action, .update)
        XCTAssertEqual(info.turn, .right)
        XCTAssertEqual(info.roadName, "中山路")
        XCTAssertEqual(info.remainDistance, 850)
        XCTAssertEqual(info.totalDistance, 850, "next maneuver, not destination distance")
        XCTAssertEqual(info.time, 0, "iOS publishes no time to the maneuver, so nothing is invented")
        XCTAssertNil(RouteGuidanceBridge.refusal(for: state))
    }

    func testTheHideMessageIsValid() throws {
        let hide = try XCTUnwrap(RouteGuidanceBridge.hide())
        XCTAssertEqual(hide.action, .hide)
        XCTAssertEqual(hide.turn, .dest)
        XCTAssertEqual(hide.roadName, "")
        XCTAssertEqual(hide.remainDistance, 0)
        XCTAssertTrue(
            hide.encoded().map { String(format: "%02x", $0) }.joined().contains("1018"),
            "the hide body must carry Turn_Kind_Dest (0x18)"
        )
    }

    // MARK: - Distance and road name fallbacks

    func testDistanceFallsBackToTheManeuverWhenTheRouteOmitsIt() throws {
        let clock = Clock()
        var maneuver = Data()
        maneuver += u16(0x01, 1); maneuver += u8(0x03, 2)
        maneuver += u32(0x05, 320)                            // distanceBetween only
        var route = Data()
        route += u8(0x01, 1); route += u16List(0x0D, [1]); route += u8(0x14, 1)
        let state = try liveRoute(clock: clock, maneuver: maneuver, route: route)
        let info = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(info.remainDistance, 320, "the maneuver's own distance is the fallback")
        XCTAssertEqual(info.totalDistance, 320, "with no route distance the total matches the remainder")
    }

    func testAZeroDistanceToTheManeuverIsUsedRatherThanIgnored() throws {
        let clock = Clock()
        var route = Data()
        route += u8(0x01, 1); route += u32(0x0A, 0); route += u16List(0x0D, [1]); route += u8(0x14, 1)
        let state = try liveRoute(clock: clock, route: route)
        let info = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(info.remainDistance, 0, "an explicit zero is a real value, not a missing one")
    }

    func testRoadNameFallsBackToTheCurrentRoad() throws {
        let clock = Clock()
        var maneuver = Data()
        maneuver += u16(0x01, 1); maneuver += u8(0x03, 2)     // no afterRoadName
        var route = Data()
        route += u8(0x01, 1); route += text(0x03, "人民路")
        route += u16List(0x0D, [1]); route += u8(0x14, 1)
        let state = try liveRoute(clock: clock, maneuver: maneuver, route: route)
        let info = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(info.roadName, "人民路")
    }

    func testAnEmptyRoadNameIsAllowedRatherThanRejected() throws {
        let clock = Clock()
        var maneuver = Data()
        maneuver += u16(0x01, 1); maneuver += u8(0x03, 2)
        var route = Data()
        route += u8(0x01, 1); route += u16List(0x0D, [1]); route += u8(0x14, 1)
        let state = try liveRoute(clock: clock, maneuver: maneuver, route: route)
        let info = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(info.roadName, "", "a missing road name must not drop the arrow")
    }

    // MARK: - Every reason nothing is forwarded

    func testNoRouteYetIsReported() throws {
        let state = IAP2RouteState()
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .noRouteYet)
    }

    func testAStaleRouteClearsTheCluster() throws {
        let clock = Clock()
        let state = try liveRoute(clock: clock)
        XCTAssertNotNil(RouteGuidanceBridge.nextTurn(from: state))
        clock.now = IAP2RouteState.staleRouteSeconds + 1
        // Pinned at the state level as well as through the bridge: the state is what every
        // caller reads, so a stale route must not be forwardable there either.
        XCTAssertNil(state.activeManeuver, "a stale route has no current maneuver")
        XCTAssertNil(state.forwardableManeuver, "a stale route is not forwardable")
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state),
                     "a route that stopped updating must not leave an arrow on the cluster")
        XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .staleRoute)
    }

    func testAStaleRouteIsRefusedEvenWhenTheManeuverCacheIsWarm() throws {
        // The cache still holds a valid maneuver and the route still names it; only the silence
        // makes it stale. This is the case that used to leave an arrow on the cluster forever.
        let clock = Clock()
        let state = try liveRoute(clock: clock)
        XCTAssertEqual(state.cachedManeuverCount, 1)
        XCTAssertNotNil(state.forwardableManeuver)
        clock.now = IAP2RouteState.staleRouteSeconds + 1
        XCTAssertEqual(state.cachedManeuverCount, 1, "the cache is still populated")
        XCTAssertNil(state.forwardableManeuver, "but nothing may be forwarded")
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
    }

    func testAnAppWithoutGuidanceSupportIsNotAFault() throws {
        let clock = Clock()
        var route = Data()
        route += u8(0x01, 1); route += u16List(0x0D, [1]); route += u8(0x14, 0)
        let state = try liveRoute(clock: clock, route: route)
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .sourceProvidesNoGuidance)
    }

    func testAnEndedRouteClearsTheCluster() throws {
        for ended in [IAP2RouteGuidanceState.noRouteSet, .arrived] {
            let clock = Clock()
            var route = Data()
            route += u8(0x01, UInt8(ended.rawValue)); route += u16List(0x0D, [1]); route += u8(0x14, 1)
            let state = try liveRoute(clock: clock, route: route)
            XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state), "\(ended) must clear the cluster")
            XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .routeEnded)
        }
    }

    func testAnUnmappedManeuverTypeIsRefusedAndNamed() throws {
        // offRamp carries no direction; drawing an arrow for it would be a guess.
        for raw: UInt8 in [8, 9, 17, 51, 255] {
            let clock = Clock()
            var maneuver = Data()
            maneuver += u16(0x01, 1); maneuver += u8(0x03, raw)
            let state = try liveRoute(clock: clock, maneuver: maneuver)
            XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state), "type \(raw) has no safe mapping")
            XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .unmappedManeuverType(Int(raw)))
        }
    }

    func testAMissingManeuverTypeIsRefused() throws {
        let clock = Clock()
        var maneuver = Data()
        maneuver += u16(0x01, 1)                              // index but no type
        let state = try liveRoute(clock: clock, maneuver: maneuver)
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .unmappedManeuverType(255))
    }

    func testAManeuverWithoutAnIndexIsNeverCached() throws {
        let clock = Clock()
        var maneuver = Data()
        maneuver += u8(0x03, 2)                               // type but no index
        let state = try liveRoute(clock: clock, maneuver: maneuver)
        XCTAssertEqual(state.cachedManeuverCount, 0)
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .noManeuverYet)
    }

    // MARK: - The empty-list grace period

    func testAnEmptyListKeepsTheArrowUntilTheGracePeriodExpires() throws {
        let clock = Clock()
        let state = try liveRoute(clock: clock)
        XCTAssertNotNil(RouteGuidanceBridge.nextTurn(from: state))

        // iOS republishes an empty maneuver list while rerouting.
        var empty = Data()
        empty += u8(0x01, 1); empty += u16List(0x0D, []); empty += u8(0x14, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(empty))
        clock.now = IAP2RouteState.emptyListGraceSeconds - 0.1
        let kept = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state),
                                 "a reroute must not blank the cluster immediately")
        XCTAssertEqual(kept.turn, .right)

        clock.now = IAP2RouteState.emptyListGraceSeconds + 0.1
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state), "past the grace period the cluster clears")
        XCTAssertEqual(RouteGuidanceBridge.refusal(for: state), .emptyListPastGrace)
    }

    // MARK: - The maneuver cache

    func testTheCacheIsBoundedAndKeepsTheLiveIndices() throws {
        let state = IAP2RouteState()
        for index in 1...20 {
            var body = Data()
            body += u16(0x01, UInt16(index)); body += u8(0x03, 2)
            state.apply(try IAP2RouteGuidanceParser.parseManeuver(body))
        }
        XCTAssertLessThanOrEqual(state.cachedManeuverCount, IAP2RouteState.maxCachedManeuvers,
                                 "iOS indices grow along a route, so the cache must be bounded")

        var route = Data()
        route += u8(0x01, 1); route += u16List(0x0D, [19, 20]); route += u8(0x14, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(route))
        XCTAssertEqual(state.activeManeuver?.index, 19, "the current maneuver must survive eviction")
    }

    func testARouteThatEndsDropsItsManeuversSoTheNextRouteCannotInheritThem() throws {
        let clock = Clock()
        let state = try liveRoute(clock: clock)
        XCTAssertEqual(state.cachedManeuverCount, 1)

        state.reset()
        XCTAssertEqual(state.cachedManeuverCount, 0)
        XCTAssertNil(state.lastKnownManeuver)
        XCTAssertNil(RouteGuidanceBridge.nextTurn(from: state))
    }

    func testASecondRouteCannotShowTheFirstRoutesArrow() throws {
        let clock = Clock()
        let state = try liveRoute(clock: clock)                   // route one: right turn at index 1
        XCTAssertEqual(RouteGuidanceBridge.nextTurn(from: state)?.turn, .right)

        // The next route reuses index 1 for a left turn; a stale cache would show the old arrow.
        state.reset()
        var maneuver = Data()
        maneuver += u16(0x01, 1); maneuver += u8(0x03, 1); maneuver += text(0x04, "解放路")
        state.apply(try IAP2RouteGuidanceParser.parseManeuver(maneuver))
        var route = Data()
        route += u8(0x01, 1); route += u16List(0x0D, [1]); route += u8(0x14, 1)
        state.apply(try IAP2RouteGuidanceParser.parseRouteUpdate(route))

        let info = try XCTUnwrap(RouteGuidanceBridge.nextTurn(from: state))
        XCTAssertEqual(info.turn, .left, "the new route's arrow must win")
        XCTAssertEqual(info.roadName, "解放路")
    }

    // MARK: - The mapping table

    func testTheDrivingSideOrientsAUtTurn() throws {
        XCTAssertEqual(RouteGuidanceBridge.turnKind(for: .uTurn, drivingSide: .right), .rightBack)
        XCTAssertEqual(RouteGuidanceBridge.turnKind(for: .uTurn, drivingSide: .left), .leftBack)
        XCTAssertEqual(RouteGuidanceBridge.turnKind(for: .uTurn, drivingSide: nil), .rightBack,
                       "an unknown driving side defaults to right-hand traffic")
    }

    func testTheRoundaboutFamilyMapsToOneKind() throws {
        for raw in [6, 7] + Array(28...46) {
            XCTAssertEqual(RouteGuidanceBridge.turnKind(for: IAP2ManeuverType.from(raw), drivingSide: .right),
                           .ring, "type \(raw) is a roundabout")
        }
    }

    func testAnUnknownManeuverValueIsNeverGuessed() throws {
        for raw in [54, 60, 100, 200] {
            XCTAssertNil(RouteGuidanceBridge.turnKind(for: IAP2ManeuverType.from(raw), drivingSide: .right),
                         "a value outside the published table must not be mapped")
        }
    }
}
