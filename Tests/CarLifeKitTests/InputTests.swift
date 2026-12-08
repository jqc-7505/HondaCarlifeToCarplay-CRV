import Foundation
@testable import CarLifeKit

enum InputTests {
    private static func rawTouch(action: Int32, points: [(Int, Int, Int)]) -> Data {
        var bytes = [UInt8]()
        let value = UInt32(bitPattern: action)
        bytes += [UInt8(value >> 24), UInt8(value >> 16 & 0xff),
                  UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
        for (id, x, y) in points {
            bytes.append(UInt8(id))
            bytes += [UInt8(x >> 8 & 0xff), UInt8(x & 0xff)]
            bytes += [UInt8(y >> 8 & 0xff), UInt8(y & 0xff)]
        }
        return Data(bytes)
    }

    static func run() {
        Harness.test("raw touch normalises coordinates") {
            let payload = rawTouch(action: 0, points: [(0, 480, 270)])
            let event = try CarLifeInput.touch(payload: payload, raw: true, width: 960, height: 540)
            Harness.equal(event.contacts.count, 1)
            Harness.equal(event.contacts[0].id, 0)
            Harness.close(event.contacts[0].x, 0.5)
            Harness.close(event.contacts[0].y, 0.5)
            Harness.equal(event.contacts[0].pressed, true)
        }

        Harness.test("raw touch clamps out-of-range coordinates") {
            let payload = rawTouch(action: 0, points: [(0, 5000, 9000)])
            let event = try CarLifeInput.touch(payload: payload, raw: true, width: 960, height: 540)
            Harness.equal(event.contacts[0].x, 1)
            Harness.equal(event.contacts[0].y, 1)
        }

        Harness.test("action one releases every contact") {
            let payload = rawTouch(action: 1, points: [(0, 100, 100), (1, 200, 200)])
            let event = try CarLifeInput.touch(payload: payload, raw: true, width: 400, height: 400)
            Harness.equal(event.contacts.count, 2)
            Harness.equal(event.contacts.allSatisfy { !$0.pressed }, true)
        }

        Harness.test("action six releases only the indexed contact") {
            let payload = rawTouch(action: 6 | (1 << 8), points: [(0, 100, 100), (1, 200, 200)])
            let event = try CarLifeInput.touch(payload: payload, raw: true, width: 400, height: 400)
            let pressed = event.contacts.filter(\.pressed)
            Harness.equal(pressed.count, 1)
            Harness.equal(pressed[0].id, 0)
        }

        Harness.test("action six keeps the previous position of a released contact") {
            let previous = [
                CarLifeTouchContact(id: 0, x: 0.25, y: 0.25, pressed: true),
                CarLifeTouchContact(id: 1, x: 0.75, y: 0.75, pressed: true),
            ]
            let payload = rawTouch(action: 6 | (0 << 8), points: [(0, 400, 400)])
            let event = try CarLifeInput.touch(
                payload: payload, raw: true, width: 400, height: 400, previous: previous
            )
            guard let released = event.contacts.first(where: { $0.id == 0 }) else {
                Harness.expect(false, "the released contact must still be reported")
                return
            }
            Harness.equal(released.pressed, false)
            Harness.close(released.x, 1)
        }

        Harness.test("protobuf touch uses a single contact") {
            let payload = CarLifeProtoWriter().number(1, 0).number(2, 480).number(3, 270).build()
            let event = try CarLifeInput.touch(payload: payload, raw: false, width: 960, height: 540)
            Harness.equal(event.contacts.count, 1)
            Harness.close(event.contacts[0].x, 0.5)
        }

        Harness.test("protobuf touch adds the pointer contact") {
            let payload = CarLifeProtoWriter()
                .number(1, 0).number(2, 100).number(3, 100)
                .number(4, 200).number(5, 200)
                .build()
            let event = try CarLifeInput.touch(payload: payload, raw: false, width: 400, height: 400)
            Harness.equal(event.contacts.count, 2)
            Harness.equal(Set(event.contacts.map(\.id)), Set([0, 1]))
        }

        Harness.test("unsupported action throws") {
            let payload = rawTouch(action: 9, points: [(0, 1, 1)])
            Harness.throwsError(
                { _ = try CarLifeInput.touch(payload: payload, raw: true, width: 100, height: 100) },
                "action 9 is not a CarLife touch action"
            )
        }

        Harness.test("malformed raw payload throws") {
            Harness.throwsError(
                { _ = try CarLifeInput.touch(payload: Data([1, 2, 3]), raw: true, width: 100, height: 100) },
                "a three byte raw touch is malformed"
            )
        }

        Harness.test("key mapping matches the reference table") {
            Harness.equal(CarLifeKey.from(androidCode: 3), .home)
            Harness.equal(CarLifeKey.from(androidCode: 4), .back)
            Harness.equal(CarLifeKey.from(androidCode: 66), .select)
            Harness.equal(CarLifeKey.from(androidCode: 85), .playPause)
            Harness.equal(CarLifeKey.from(androidCode: 231), .voice)
            Harness.equal(CarLifeKey.from(androidCode: 999), nil)
            Harness.equal(CarLifeKey.from(androidCode: nil), nil)
        }

        Harness.test("key from a protobuf payload") {
            let payload = CarLifeProtoWriter().number(1, 19).build()
            Harness.equal(CarLifeInput.key(payload: payload), .knobUp)
            Harness.equal(CarLifeInput.key(payload: Data([0xff, 0xff])), nil)
        }
    }
}
