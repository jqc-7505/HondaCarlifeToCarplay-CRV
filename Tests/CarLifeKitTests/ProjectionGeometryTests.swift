import Foundation
@testable import CarLifeKit

enum ProjectionGeometryTests {
    static func run() {
        Harness.test("aspect fit video and reverse touch mapping share geometry") {
            let g = CarLifeProjectionGeometry(sourceWidth: 1280, sourceHeight: 720, outputWidth: 640, outputHeight: 480)
            Harness.close(g.scale, 0.5); Harness.close(g.x, 0); Harness.close(g.y, 60)
            Harness.close(g.sourcePoint(x: 0.5, y: 0.5)!.x, 0.5)
            Harness.close(g.sourcePoint(x: 0.5, y: 0.5)!.y, 0.5)
            Harness.expect(g.sourcePoint(x: 0.5, y: 0.1) == nil, "top black bar must not tap CarPlay")
            Harness.expect(g.sourcePoint(x: 0.5, y: 0.9) == nil, "bottom black bar must not tap CarPlay")
            Harness.close(g.sourcePoint(x: 0, y: 0.125)!.y, 0)
            Harness.close(g.sourcePoint(x: 1, y: 0.875)!.y, 1)
            Harness.expect(g.sourcePoint(x: .nan, y: 0.5) == nil, "reject non-finite coordinates")
            Harness.expect(g.sourcePoint(x: .infinity, y: 0.5) == nil, "reject infinite coordinates")
            let same = CarLifeProjectionGeometry(sourceWidth: 1280, sourceHeight: 720, outputWidth: 1280, outputHeight: 720)
            for x in [0.0, 0.2, 0.5, 1.0] {
                for y in [0.0, 0.2, 0.5, 1.0] {
                    Harness.close(same.sourcePoint(x: x, y: y)!.x, x)
                    Harness.close(same.sourcePoint(x: x, y: y)!.y, y)
                }
            }
            let invalid = CarLifeProjectionGeometry(sourceWidth: 0, sourceHeight: 720, outputWidth: 640, outputHeight: 480)
            Harness.expect(invalid.sourcePoint(x: 0.5, y: 0.5) == nil, "invalid source size")
        }
    }
}
