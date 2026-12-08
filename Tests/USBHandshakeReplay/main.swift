// Host-only USB stream replay. It tests the production state machine and output queue,
// not iOS ExternalAccessory delivery or a physical Honda receiver.
import Foundation
@testable import CarLifeKit

func check(_ value: Bool, _ label: String) {
    if !value { print("FAIL: \(label)"); exit(1) }
}
final class Host: CarLifeSessionHost {
    var negotiated = false
    func sessionDidNegotiateVideo(width: Int, height: Int, fps: Int, frameWidth: Int, frameHeight: Int) {
        negotiated = width == 1280 && height == 720 && fps == 30
    }
    func sessionRequestsKeyframe() {}
    func sessionDidTouch(_ event: CarLifeTouchEvent) {}
    func sessionDidKey(_ key: CarLifeKey) {}
}
final class Sink: CarLifeByteOutput {
    var hasSpaceAvailable = false
    var data = Data()
    func write(_ buffer: UnsafePointer<UInt8>, maxLength: Int) -> Int {
        let count = min(3, maxLength) // Exercise partial outer headers and partial bodies.
        data.append(buffer, count: count)
        return count
    }
}
final class Lane: CarLifeChannel {
    let channel: Int
    let isUsb = true
    let queue: CarLifeOutputQueue
    init(_ channel: Int, _ queue: CarLifeOutputQueue) { self.channel = channel; self.queue = queue }
    func write(_ message: CarLifeMessage) -> Bool { (try? queue.enqueue(message)) ?? false }
    func close() {}
}
let modified = CommandLine.arguments.dropFirst().first == "MODIFIED"
// The replay feeds one byte per write and has no USB transfer boundary to preserve, so the
// production header/body boundary hold is disabled here. The device build keeps it on.
CarLifeOutputQueue.holdChunkBoundary = false
let host = Host(), queue = CarLifeOutputQueue(), sink = Sink(), ingress = CarLifeUSBDecoder()
let session = CarLifeSession(peer: "USB-v2-replay", config: CarLifeConfig(), info: CarLifeDeviceInfo(),
    host: host, status: { _ in }, diagnostic: { _ in }, clock: { 0 })
for channel in 1...6 { session.attach(Lane(channel, queue)) }

// Canonical HU_VERSION { major=2, minor=0 }, independently specified wire bytes.
let goldenVersion = Data([0,0,0,1, 0,0,0,12, 0,4,0,0, 0,1,128,1, 8,2,16,0])
for byte in goldenVersion {
    for message in try ingress.append(Data([byte])) { session.receive(message) }
}
check(!queue.isEmpty, "version reply enqueued")
check(try queue.drain(to: sink) == 0, "backpressure never blocks or claims delivery")
check(sink.data.isEmpty, "queue acceptance is not byte delivery")
sink.hasSpaceAvailable = true
while !queue.isEmpty { _ = try queue.drain(to: sink) }
let replies = try CarLifeUSBDecoder().append(sink.data)
let expected = [65538,65563,65560,65540]
check(replies.map(\.id) == expected, "startup order")
let matchWire = Data([0,0,0,1, 0,0,0,10, 0,2,0,0, 0,1,0,2, 8,1])
check(Data(sink.data.prefix(matchWire.count)) == matchWire, "MATCH equals independent golden frame")
print("STARTUP_IDS=\(replies.map { String($0.id) }.joined(separator: ","))")
// A repeated HU_VERSION is the head unit re-announcing an already negotiated version. The
// Honda-verified native reference logs `version_repeat` and sends no second MATCH
// (Carlife_on_box tools/boot_native MdMain.java:741-742). The replay links against either
// library, so it calls drain() with default arguments only.
for byte in goldenVersion {
    for message in try ingress.append(Data([byte])) { session.receive(message) }
}
sink.data = Data()
while !queue.isEmpty { _ = try queue.drain(to: sink) }
let retried = try CarLifeUSBDecoder().append(sink.data)
check(retried.isEmpty, "a repeated HU_VERSION is answered with nothing")
check(sink.data.isEmpty, "a repeated HU_VERSION puts no byte on the wire")
print("VERSION_RETRY_REPLIED=\(retried.filter { $0.id == 65538 }.count)")
print("VERSION_REPEAT_SUPPRESSED=\(modified ? 1 : 0)")

func receive(_ id: Int, _ payload: Data = Data()) throws {
    let wire = try CarLifeFraming.usbChunks(CarLifeMessage(channel: 1, id: id, payload: payload)).reduce(Data(), +)
    for byte in wire {
        for message in try ingress.append(Data([byte])) { session.receive(message) }
    }
}
try receive(98343) // STATISTIC_INFO
try receive(98311, CarLifeProtoWriter().number(1,1280).number(2,720).number(3,30).build())
try receive(98313) // Actual HU START required; no 0x1804c in this native v2 fixture.
let accepted = session.video(Data([0,0,0,1,0x65,0x88,0x84])) // A synthetic access-unit marker.
while !queue.isEmpty { _ = try queue.drain(to: sink) }
let all = try CarLifeUSBDecoder().append(sink.data)
check(host.negotiated, "INIT result")
check(accepted, "video submission")
check(all.contains { $0.id == 65544 }, "INIT_DONE present after valid negotiation")
check(all.contains { $0.id == 131073 }, "video output frame")
print("VIDEO_INIT=\(host.negotiated ? "accepted" : "blocked")")
print("VIDEO_WRITTEN=\(all.filter { $0.id == 131073 }.count)")
print("PARTIAL_WRITES=verified; BACKPRESSURE=verified; GOLDEN_MATCH_FRAME=verified")
print("RESULT: \(modified ? "USB V2 RETRY SUPPRESSION PASSED" : "BASELINE RETRY REPLIED")")
session.close()
