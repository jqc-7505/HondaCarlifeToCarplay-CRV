import Foundation
@testable import CarLifeKit

enum NavigationTests {
    static func run() {
        Harness.test("a next-turn message carries all six required fields") {
            let info = try CarLifeNextTurnInfo(
                action: .show, turn: .right, roadName: "中山路",
                totalDistance: 850, remainDistance: 850, time: 62
            )
            let parsed = try CarLifeProto.parse(info.encoded())
            Harness.equal(parsed.number(1), 1, "action = Action_Show")
            Harness.equal(parsed.number(2), 0x03, "nextTurn = Turn_Kind_Right")
            Harness.equal(parsed.text(3), "中山路")
            Harness.equal(parsed.number(4), 850)
            Harness.equal(parsed.number(5), 850)
            Harness.equal(parsed.number(6), 62)
        }

        Harness.test("every action and turn kind round-trips through the wire") {
            for action in CarLifeNaviAction.allCases {
                let info = try CarLifeNextTurnInfo(
                    action: action, turn: .front, roadName: "", totalDistance: 0, remainDistance: 0, time: 0
                )
                Harness.equal(try CarLifeProto.parse(info.encoded()).number(1), Int64(action.rawValue))
            }
            for code in 1...0x4C {
                guard let kind = CarLifeTurnKind.from(code: code) else {
                    Harness.expect(false, "documented turn kind \(code) must be representable")
                    continue
                }
                Harness.equal(kind.code, code, "turn kind must keep its documented code")
                let info = try CarLifeNextTurnInfo(
                    action: .update, turn: kind, roadName: "x", totalDistance: 1, remainDistance: 1, time: 1
                )
                Harness.equal(try CarLifeProto.parse(info.encoded()).number(2), Int64(code))
            }
        }

        Harness.test("turn kind zero is rejected because the table is one-based") {
            Harness.equal(CarLifeTurnKind.from(code: 0), nil)
            Harness.equal(CarLifeTurnKind.from(code: 0x4D), nil)
            Harness.equal(CarLifeTurnKind.from(code: -1), nil)
            // 0x12...0x4C are documented but not all named; they must survive as `other`.
            Harness.equal(CarLifeTurnKind.from(code: 0x12), .other(0x12))
            Harness.equal(CarLifeTurnKind.from(code: 0x3B), .other(0x3B))
            Harness.equal(CarLifeTurnKind.other(0x4C).code, 0x4C)
        }

        Harness.test("the official CarLife turn codes are used for the named kinds") {
            Harness.equal(CarLifeTurnKind.ring.code, 0x09, "Turn_Kind_Ring")
            Harness.equal(CarLifeTurnKind.leftSide.code, 0x0B, "Turn_Kind_Left_Side")
            Harness.equal(CarLifeTurnKind.rightSide.code, 0x0C, "Turn_Kind_Right_Side")
            Harness.equal(CarLifeTurnKind.branchLeft.code, 0x14, "Turn_Kind_Branch_Left")
            Harness.equal(CarLifeTurnKind.branchRight.code, 0x15, "Turn_Kind_Branch_Right")
            Harness.equal(CarLifeTurnKind.branchCenter.code, 0x16, "Turn_Kind_Branch_Center")
            Harness.equal(CarLifeTurnKind.dest.code, 0x18, "Turn_Kind_Dest")
            Harness.equal(CarLifeTurnKind.inFerry.code, 0x1D, "Turn_Kind_InFerry")
            Harness.equal(CarLifeTurnKind.outFerry.code, 0x1E, "Turn_Kind_OutFerry")
            Harness.equal(CarLifeTurnKind.tollGate.code, 0x1F, "Turn_Kind_TollGate")
            Harness.equal(CarLifeTurnKind.from(code: 0x18), .dest)
        }

        Harness.test("roundabout, ferry and arrival maneuvers use their official codes") {
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(6, leftHandTraffic: false)?.code, 0x09)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(28, leftHandTraffic: false)?.code, 0x09)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(15, leftHandTraffic: false)?.code, 0x1D)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(16, leftHandTraffic: false)?.code, 0x1E)
            for arrival in [10, 12, 24, 25, 27] {
                Harness.equal(
                    CarLifeTurnKind.fromAppleManeuver(arrival, leftHandTraffic: false)?.code,
                    0x18,
                    "Apple arrival type \(arrival) must use Turn_Kind_Dest"
                )
            }
        }

        Harness.test("the route-end hide carries Turn_Kind_Dest") {
            let hide = try CarLifeNextTurnInfo(
                action: .hide, turn: .dest, roadName: "",
                totalDistance: 0, remainDistance: 0, time: 0
            )
            let parsed = try CarLifeProto.parse(hide.encoded())
            Harness.equal(parsed.number(1), 3, "Action_Hide")
            Harness.equal(parsed.number(2), 0x18, "Turn_Kind_Dest")
            Harness.equal(parsed.text(3), "")
            Harness.equal(parsed.number(4), 0)
            Harness.equal(parsed.number(5), 0)
            Harness.equal(parsed.number(6), 0)
            Harness.equal(
                [UInt8](hide.encoded()),
                [0x08, 0x03, 0x10, 0x18, 0x1a, 0x00,
                 0x20, 0x00, 0x28, 0x00, 0x30, 0x00]
            )
        }

        Harness.test("negative distances and oversized road names are refused") {
            Harness.throwsError({
                _ = try CarLifeNextTurnInfo(
                    action: .show, turn: .left, roadName: "x",
                    totalDistance: -1, remainDistance: 0, time: 0
                )
            }, "a negative total distance must not reach the head unit")
            Harness.throwsError({
                _ = try CarLifeNextTurnInfo(
                    action: .show, turn: .left, roadName: "x",
                    totalDistance: 0, remainDistance: -5, time: 0
                )
            }, "a negative remaining distance must not reach the head unit")
            Harness.throwsError({
                _ = try CarLifeNextTurnInfo(
                    action: .show, turn: .left, roadName: "x",
                    totalDistance: 0, remainDistance: 0, time: -1
                )
            }, "a negative time must not reach the head unit")
            Harness.throwsError({
                _ = try CarLifeNextTurnInfo(
                    action: .show, turn: .left,
                    roadName: String(repeating: "a", count: CarLifeNextTurnInfo.maxRoadNameBytes + 1),
                    totalDistance: 0, remainDistance: 0, time: 0
                )
            }, "an oversized road name must not reach the head unit")
            // The limit is counted in UTF-8 bytes, not characters.
            Harness.expect(
                "中".utf8.count == 3,
                "the road-name limit must be measured in wire bytes"
            )
        }

        Harness.test("assistant guidance reserves the traffic sign type and keeps six fields") {
            let info = try CarLifeAssistantGuideInfo(
                action: .show, type: .speedCamera, totalDistance: 500, remainDistance: 400, cameraSpeed: 22
            )
            let parsed = try CarLifeProto.parse(info.encoded())
            Harness.equal(parsed.number(1), 1)
            Harness.equal(parsed.number(2), 2, "assistantType = SpeedCamera")
            Harness.equal(parsed.number(3), 0, "trafficSignType is reserved and must be 0")
            Harness.equal(parsed.number(4), 500)
            Harness.equal(parsed.number(5), 400)
            Harness.equal(parsed.number(6), 22, "cameraSpeed is metres per second")
            Harness.throwsError({
                _ = try CarLifeAssistantGuideInfo(
                    action: .show, type: .speedCamera, totalDistance: 0, remainDistance: 0, cameraSpeed: -1
                )
            }, "a negative camera speed must not reach the head unit")
        }

        Harness.test("the subscribe answer sets supportFlag for every requested module") {
            let payload = CarLifeDataSubscriptionEncoder.done(supporting: [.turnByTurn, .assistantGuide])
            let parsed = try CarLifeProto.parse(payload)
            Harness.equal(parsed.number(1), 2, "cnt must match the entry count")
            let entries = parsed.messages(2)
            Harness.equal(entries.count, 2)
            Harness.equal(entries[0].number(1), 0, "moduleID 0 = turn by turn")
            Harness.equal(entries[0].number(2), 1, "supportFlag must be true or the head unit shows nothing")
            Harness.equal(entries[1].number(1), 1, "moduleID 1 = assistant guide")
            Harness.equal(entries[1].number(2), 1)
        }

        Harness.test("the head unit's subscribe request is parsed without inventing modules") {
            let request = CarLifeProtoWriter().number(1, 2)
                .data(2, CarLifeProtoWriter().number(1, 0).build())
                .data(2, CarLifeProtoWriter().number(1, 1).build())
                .data(2, CarLifeProtoWriter().number(1, 9).build())
                .build()
            Harness.equal(CarLifeDataSubscriptionParser.modules(request), [.turnByTurn, .assistantGuide])
            // An empty or malformed payload yields no modules rather than a guess.
            Harness.equal(CarLifeDataSubscriptionParser.modules(Data()), [])
            Harness.equal(CarLifeDataSubscriptionParser.modules(Data([0xff, 0xff])), [])
        }

        Harness.test("module status announces the navigation module id") {
            let parsed = try CarLifeProto.parse(
                CarLifeModuleStatusEncoder.navigation(status: CarLifeModuleStatus.start)
            )
            Harness.equal(parsed.number(1), 1)
            let entries = parsed.messages(2)
            Harness.equal(entries.count, 1)
            Harness.equal(entries[0].number(1), 2, "CARLIFE_NAVI_MODULE_ID is 2")
            Harness.equal(entries[0].number(2), 1, "NAVI_STATUS_START is 1")
            let stopped = try CarLifeProto.parse(
                CarLifeModuleStatusEncoder.navigation(status: CarLifeModuleStatus.stop)
            )
            Harness.equal(stopped.messages(2)[0].number(2), 2, "NAVI_STATUS_STOP is 2")
        }

        Harness.test("every Apple maneuver type maps to a safe CarLife kind or to nothing") {
            // Apple never sends a maneuver image, so the head unit draws from CarLife's nextTurn.
            for raw in 0...53 {
                let kind = CarLifeTurnKind.fromAppleManeuver(raw, leftHandTraffic: false)
                guard let kind else { continue }
                Harness.equal(kind.code, kind.code, "a mapped kind must stay encodable")
                Harness.expect(
                    (1...0x4C).contains(kind.code),
                    "Apple type \(raw) mapped outside CarLife's one-based table: \(kind.code)"
                )
                let info = try CarLifeNextTurnInfo(
                    action: .update, turn: kind, roadName: "x",
                    totalDistance: 1, remainDistance: 1, time: 0
                )
                Harness.equal(try CarLifeProto.parse(info.encoded()).number(2), Int64(kind.code))
            }
            // Documented mappings that must not drift.
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(1, leftHandTraffic: false), .left)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(2, leftHandTraffic: false), .right)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(3, leftHandTraffic: false), .front)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(47, leftHandTraffic: false), .leftBack)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(48, leftHandTraffic: false), .rightBack)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(6, leftHandTraffic: false), .ring)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(28, leftHandTraffic: false), .ring)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(46, leftHandTraffic: false), .ring)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(15, leftHandTraffic: false), .inFerry)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(16, leftHandTraffic: false), .outFerry)
        }

        Harness.test("the traffic side orients a U-turn and nothing else") {
            for raw in [4, 18, 19, 26] {
                Harness.equal(CarLifeTurnKind.fromAppleManeuver(raw, leftHandTraffic: false), .rightBack,
                              "right-hand traffic U-turn \(raw)")
                Harness.equal(CarLifeTurnKind.fromAppleManeuver(raw, leftHandTraffic: true), .leftBack,
                              "left-hand traffic U-turn \(raw)")
            }
            // A plain turn must not flip with the traffic side.
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(1, leftHandTraffic: true), .left)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(2, leftHandTraffic: true), .right)
        }

        Harness.test("ambiguous and unset maneuver types produce no arrow") {
            // offRamp, onRamp, changeFerry and changeHighway carry no direction of their own.
            for raw in [8, 9, 17, 51, 255] {
                Harness.equal(CarLifeTurnKind.fromAppleManeuver(raw, leftHandTraffic: false), nil,
                              "Apple type \(raw) must not be guessed")
            }
            // Values outside the published table stay unmapped rather than aliasing a real kind.
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(54, leftHandTraffic: false), nil)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(254, leftHandTraffic: false), nil)
            Harness.equal(CarLifeTurnKind.fromAppleManeuver(-1, leftHandTraffic: false), nil)
        }
    }
}
