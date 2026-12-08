import Foundation
@testable import CarLifeKit

#if ORIGINAL_V093
// The baseline scheduled EA on the calling/main run loop. These shims model that ownership
// and the absence of filtering/pruning without changing a single baseline source file.
final class CarLifeIOWorker {
    init(name: String = "baseline.main") {}
    var isCurrent: Bool { Thread.isMainThread }
    @discardableResult func perform(_ body: @escaping () -> Void) -> Bool { body(); return true }
    func value<T>(_ body: @escaping () -> T) -> T? { body() }
    func shutdown() {}
}
struct CarLifeDiagnosticPolicy {
    var detailed = false
    mutating func accepts(_ line: String, at time: Double) -> Bool { true }
}
extension CarLifeOutputQueue { func discardUnstartedVideo() -> Int { 0 } }
#endif

enum PerformanceRegressionTests {
    private final class Output: CarLifeByteOutput {
        var hasSpaceAvailable = true
        var bytes = Data()
        func write(_ buffer: UnsafePointer<UInt8>, maxLength: Int) -> Int {
            bytes.append(buffer, count: maxLength); return maxLength
        }
    }
    private static func video(_ value: UInt8, count: Int) -> CarLifeMessage {
        CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: value, count: count))
    }
    private static func drain(_ q: CarLifeOutputQueue, _ out: Output) throws -> [CarLifeMessage] {
        var turns = 0
        while !q.isEmpty, turns < 100 { _ = try q.drain(to: out, maxChunks: 1); turns += 1 }
        Harness.expect(q.isEmpty, "bounded queue drains")
        return try CarLifeUSBDecoder(format: .externalAccessory).append(out.bytes)
    }
    static func run() {
        Harness.test("USB worker timer continues while the UI caller is blocked") {
            let worker = CarLifeIOWorker()
            var count = 0; var timer: Timer?
            worker.value {
                timer = Timer(timeInterval: 0.02, repeats: true) { _ in count += 1 }
                RunLoop.current.add(timer!, forMode: .common)
            }
            Thread.sleep(forTimeInterval: 0.16)
            let ticks = worker.value { count } ?? 0
            Harness.expect(ticks >= 3, "I/O ticks cannot depend on main-thread rendering")
            Harness.expect(!worker.isCurrent, "caller is not the USB owner")
            worker.value { timer?.invalidate() }; worker.shutdown()
        }
        Harness.test("worker operations remain serial and support calls from their owner") {
            let worker = CarLifeIOWorker(); var values: [Int] = []
            for n in 0..<100 { worker.perform { values.append(n) } }
            let actual = worker.value { values }
            Harness.equal(actual, Array(0..<100))
            Harness.equal(worker.value { worker.value { 7 } }, 7)
            worker.shutdown()
        }
        Harness.test("navigation control is prioritised before unstarted video") {
            let q = CarLifeOutputQueue(format: .externalAccessory), out = Output()
            _ = try q.enqueue(video(0x41, count: 100))
            _ = try q.enqueue(CarLifeMessage(channel: 1, id: 65584, payload: Data([8,1])))
            let messages = try drain(q, out)
            Harness.equal(messages.map(\.id), [65584,131073])
        }
        Harness.test("control priority never splices a partially written video packet") {
            let q = CarLifeOutputQueue(format: .externalAccessory), out = Output()
            _ = try q.enqueue(video(0x65, count: 20_000))
            _ = try q.enqueue(video(0x41, count: 100))
            _ = try q.drain(to: out, maxChunks: 1)
            _ = try q.enqueue(CarLifeMessage(channel: 1, id: 65584, payload: Data([8,1])))
            let messages = try drain(q, out)
            Harness.equal(messages.map(\.id), [131073,65584,131073])
            Harness.equal(messages.first?.payload, Data(repeating: 0x65, count: 20_000))
        }
        Harness.test("fresh IDR prunes stale unstarted video but keeps partial video and controls") {
            let q = CarLifeOutputQueue(format: .externalAccessory), out = Output()
            _ = try q.enqueue(video(0x65, count: 20_000))
            _ = try q.drain(to: out, maxChunks: 1)
            _ = try q.enqueue(video(0x41, count: 500)); _ = try q.enqueue(video(0x41, count: 500))
            _ = try q.enqueue(CarLifeMessage(channel: 1, id: 65584, payload: Data([8,1])))
            Harness.equal(q.discardUnstartedVideo(), 2)
            _ = try q.enqueue(video(0x65, count: 100))
            let messages = try drain(q, out)
            Harness.equal(messages.map(\.id), [131073,65584,131073])
            Harness.equal(messages.last?.payload, Data(repeating: 0x65, count: 100))
        }
        Harness.test("essential diagnostics are retained while repetitive traffic is sampled") {
            var p = CarLifeDiagnosticPolicy()
            Harness.expect(p.accepts("carplay_rtsp POST /feedback", at: 0), "first sample retained")
            Harness.expect(!p.accepts("carplay_rtsp POST /feedback", at: 1), "repetition filtered")
            Harness.expect(p.accepts("carplay_rtsp POST /feedback", at: 60), "periodic sample retained")
            Harness.expect(p.accepts("wired_error write_failed", at: 61), "errors always retained")
            Harness.expect(p.accepts("navi_forwarded id=65584 tx_refused", at: 61), "refused navigation is never sampled out")
            Harness.expect(p.accepts("carplay_bridge_input_error", at: 61), "video errors are never sampled out")
            p.detailed = true
            Harness.expect(p.accepts("carplay_rtsp POST /feedback", at: 61), "opt-in detailed recording works")
        }
    }
}
