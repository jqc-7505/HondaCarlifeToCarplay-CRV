// Tests for the frame/byte/touch-latency counters, driven by a fake clock.

import Foundation
@testable import CarLifeKit

enum TelemetryTests {
    static func run() {
        Harness.test("telemetry counts frames and bytes") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.5
            telemetry.recordFrame(size: 1000)
            now = 1.0
            telemetry.recordFrame(size: 2000)
            let snapshot = telemetry.snapshot()
            Harness.equal(snapshot.frames, 2, "frame count")
            Harness.equal(snapshot.bytes, 3000, "byte count")
            Harness.close(snapshot.elapsedSeconds, 1.0)
            Harness.close(snapshot.bitrateKbps, 24.0)
        }

        Harness.test("telemetry reports the live frame rate inside one second") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            for index in 1...9 {
                now = Double(index) * 0.1
                telemetry.recordFrame(size: 100)
            }
            let snapshot = telemetry.snapshot()
            Harness.close(snapshot.fps, 9.0)
        }

        Harness.test("telemetry drops frames older than the window") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.1
            telemetry.recordFrame(size: 100)
            now = 0.2
            telemetry.recordFrame(size: 100)
            now = 3.0
            let snapshot = telemetry.snapshot()
            Harness.close(snapshot.fps, 0.0)
            Harness.equal(snapshot.frames, 2, "lifetime count survives")
        }

        Harness.test("telemetry measures touch to next frame") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.1
            telemetry.recordTouch()
            now = 0.15
            telemetry.recordFrame(size: 100)
            let snapshot = telemetry.snapshot()
            Harness.equal(snapshot.touchSamples, 1)
            Harness.close(snapshot.touchLatencyLastMs, 50.0)
            Harness.close(snapshot.touchLatencyAverageMs, 50.0)
            Harness.close(snapshot.touchLatencyMaxMs, 50.0)
        }

        Harness.test("telemetry averages and maxes several touches") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.10
            telemetry.recordTouch()
            now = 0.20
            telemetry.recordFrame(size: 100)
            now = 0.30
            telemetry.recordTouch()
            now = 0.35
            telemetry.recordFrame(size: 100)
            let snapshot = telemetry.snapshot()
            Harness.equal(snapshot.touchSamples, 2)
            Harness.close(snapshot.touchLatencyLastMs, 50.0)
            Harness.close(snapshot.touchLatencyAverageMs, 75.0)
            Harness.close(snapshot.touchLatencyMaxMs, 100.0)
        }

        Harness.test("telemetry keeps only one pending touch") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.10
            telemetry.recordTouch()
            now = 0.20
            telemetry.recordTouch()
            now = 0.30
            telemetry.recordFrame(size: 100)
            let snapshot = telemetry.snapshot()
            Harness.equal(snapshot.touchSamples, 1)
            Harness.close(snapshot.touchLatencyLastMs, 100.0)
        }

        Harness.test("telemetry counts keyframe requests") {
            let telemetry = CarLifeTelemetry(clock: { 0 })
            telemetry.start()
            telemetry.recordKeyframeRequest()
            telemetry.recordKeyframeRequest()
            Harness.equal(telemetry.snapshot().keyframeRequests, 2)
        }

        Harness.test("telemetry start clears previous counters") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.5
            telemetry.recordFrame(size: 900)
            telemetry.recordKeyframeRequest()
            telemetry.start()
            let snapshot = telemetry.snapshot()
            Harness.equal(snapshot.frames, 0)
            Harness.equal(snapshot.bytes, 0)
            Harness.equal(snapshot.keyframeRequests, 0)
            Harness.close(snapshot.elapsedSeconds, 0)
        }

        Harness.test("telemetry bitrate stays zero before half a second") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 0.2
            telemetry.recordFrame(size: 10_000)
            Harness.close(telemetry.snapshot().bitrateKbps, 0)
        }

        Harness.test("telemetry summary formats a readable line") {
            var now = 0.0
            let telemetry = CarLifeTelemetry(clock: { now })
            telemetry.start()
            now = 1.0
            telemetry.recordFrame(size: 125_000)
            let text = telemetry.snapshot().summary
            Harness.expect(text.contains("1 fps"), "summary fps: \(text)")
            Harness.expect(text.contains("1000 kbps"), "summary bitrate: \(text)")
        }
    }
}
