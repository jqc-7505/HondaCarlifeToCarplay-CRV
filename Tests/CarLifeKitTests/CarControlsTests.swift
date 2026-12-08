import Foundation
@testable import CarLifeKit

enum CarControlsTests {
    static func run() {
        Harness.test("physical lateral keys route to media without changing vertical focus") {
            Harness.equal(CarLifeKeyRouter.mapped(.knobLeft, lateral: .tracks), .previous)
            Harness.equal(CarLifeKeyRouter.mapped(.knobRight, lateral: .tracks), .next)
            Harness.equal(CarLifeKeyRouter.mapped(.knobUp, lateral: .tracks), .knobPrevious)
            Harness.equal(CarLifeKeyRouter.mapped(.knobDown, lateral: .tracks), .knobNext)
            Harness.equal(CarLifeKeyRouter.mapped(.knobLeft, lateral: .focus), .knobPrevious)
            Harness.equal(CarLifeKeyRouter.mapped(.knobRight, lateral: .focus), .knobNext)
            for key in CarLifeKey.allCases {
                if key != .knobLeft && key != .knobRight {
                    Harness.equal(CarLifeKeyRouter.mapped(key, lateral: .tracks), CarLifeKeyRouter.mapped(key, lateral: .focus))
                }
            }
        }
        Harness.test("single physical action does not skip two tracks on duplicate events") {
            var router = CarLifeKeyRouter()
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: 1), .next)
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: 1.01), nil)
            Harness.equal(router.route(.next, lateral: .tracks, at: 1.02), nil)
            Harness.equal(router.route(.knobLeft, lateral: .tracks, at: 1.03), .previous)
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: 1.04), .next)
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: 1.3), .next)
            router.reset()
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: 1.31), .next)
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: .nan), nil)
            Harness.equal(router.route(.knobRight, lateral: .tracks, at: 0.1), .next)
        }
        Harness.test("menu autorepeat is not suppressed") {
            var router = CarLifeKeyRouter()
            Harness.equal(router.route(.knobLeft, lateral: .focus, at: 1), .knobPrevious)
            Harness.equal(router.route(.knobLeft, lateral: .focus, at: 1.01), .knobPrevious)
        }
        Harness.test("Android media keys and directions retain reference meanings") {
            Harness.equal(CarLifeKey.from(androidCode: 21), .knobLeft)
            Harness.equal(CarLifeKey.from(androidCode: 22), .knobRight)
            Harness.equal(CarLifeKey.from(androidCode: 87), .next)
            Harness.equal(CarLifeKey.from(androidCode: 88), .previous)
            Harness.equal(CarLifeKey.from(androidCode: 77777), nil)
        }
    }
}
