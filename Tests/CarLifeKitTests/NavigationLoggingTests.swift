import Foundation
#if canImport(CarLifeKit)
@testable import CarLifeKit
#endif

enum NavigationLoggingTests {
    static func run() {
        Harness.test("navigation source, mapping, enqueue and written evidence are never sampled") {
            var policy = CarLifeDiagnosticPolicy()
            let navigation = ["收到 iAP2 消息 0x5201", "路线更新 state=1 toManeuver=100m", "路线机动 index=0", "车道引导 index=1",
                "navigation_pipeline source_active=true", "navi_enqueued accepted=true", "navi_forwarded count=2",
                "wired_tx_written channel=1 id=65584 payload_bytes=21", "wired_tx_written id=65607 payload_bytes=8",
                "navi_written id=65584 body_hex=0801", "maneuver_unmapped reason=unknown"]
            for second in 0..<30 {
                for line in navigation { Harness.expect(policy.accepts(line, at: Double(second)), "navigation must be complete even with detailed=false: \(line)") }
            }
            Harness.expect(policy.accepts("carplay_rtsp POST /feedback", at: 0), "first unrelated feedback retained")
            Harness.expect(!policy.accepts("carplay_rtsp POST /feedback", at: 1), "unrelated repetition still sampled")
            Harness.expect(policy.accepts("wired_error write_failed", at: 1), "errors preserved")
        }
    }
}
