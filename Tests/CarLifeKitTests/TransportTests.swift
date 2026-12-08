import Foundation
@testable import CarLifeKit

private final class FakeByteOutput: CarLifeByteOutput {
    var hasSpaceAvailable = true
    var maxWrite = Int.max
    var resultOverride: Int?
    var bytes = Data()
    var calls = 0
    func write(_ buffer: UnsafePointer<UInt8>, maxLength: Int) -> Int {
        calls += 1
        if let resultOverride { return resultOverride }
        let count = min(maxWrite, maxLength)
        bytes.append(buffer, count: count)
        return count
    }
}

enum TransportTests {
    static func run() {
        Harness.test("video submissions are bounded and resume only with an IDR after overflow") {
            let gate = CarLifeVideoGate()
            Harness.expect(gate.submit(keyframe: true).accepted, "first IDR admitted")
            Harness.expect(gate.submit(keyframe: false).accepted, "second frame admitted")
            let overflow = gate.submit(keyframe: false)
            Harness.expect(!overflow.accepted, "third frame dropped")
            Harness.expect(overflow.requestKeyframe, "one recovery requested")
            Harness.expect(!gate.submit(keyframe: false).requestKeyframe, "recovery requests coalesced")
            gate.complete(); gate.complete()
            Harness.expect(!gate.submit(keyframe: false).accepted, "dependent frame held until IDR")
            Harness.expect(gate.submit(keyframe: true).accepted, "new IDR repairs the chain")
            gate.complete()
            Harness.expect(gate.submit(keyframe: false).accepted, "normal frames resume")
            gate.reset()
            Harness.expect(gate.submit(keyframe: false).accepted, "fresh run does not inherit recovery")
        }

        Harness.test("connection mode is exclusive and invalidates old callbacks") {
            var selection = CarLifeConnectionSelection()
            Harness.equal(selection.selectedMode, .wired)
            Harness.equal(selection.activeMode, nil)
            let wired = selection.start()
            Harness.equal(selection.activeMode, .wired)
            Harness.expect(selection.accepts(mode: .wired, generation: wired), "current wired observer accepted")
            selection.select(.wireless)
            Harness.equal(selection.activeMode, nil)
            Harness.expect(!selection.accepts(mode: .wired, generation: wired), "old wired observer rejected")
            let wireless = selection.start()
            Harness.equal(selection.activeMode, .wireless)
            Harness.expect(!selection.accepts(mode: .wired, generation: wireless), "wireless never routes to USB")
            Harness.expect(selection.accepts(mode: .wireless, generation: wireless), "wireless observer accepted")
            selection.stop()
            Harness.expect(!selection.accepts(mode: .wireless, generation: wireless), "stopped connection rejects late frame")
            let second = selection.start()
            Harness.expect(second != wireless, "reconnect has a different generation")
        }
        Harness.test("selecting the same mode does not tear down the connection") {
            var selection = CarLifeConnectionSelection(mode: .wireless)
            let id = selection.start()
            selection.select(.wireless)
            Harness.expect(selection.accepts(mode: .wireless, generation: id), "same selection is idempotent")
        }
        Harness.test("accessory protocol names must match exactly") {
            Harness.equal(CarLifeAccessoryProtocols.matching(
                declared: ["proto.b", "proto.a", "proto.b"], reported: ["proto.a", "proto.b"]
            ), ["proto.b", "proto.a"])
            Harness.equal(CarLifeAccessoryProtocols.matching(declared: ["com.baidu.lbs.CarLife"], reported: ["com.baidu.carlife"]), [])
            Harness.equal(CarLifeAccessoryProtocols.matching(declared: ["proto.a"], reported: []), [])
        }
        Harness.test("Honda protocols are attempted before the generic Baidu ones") {
            // Retain exact-match fallback order. This does not control which app iOS launches.
            let declared = [
                "com.baidu.carlife", "com.baidu.carlife.iphone", "com.baidu.carlife.ios",
                "com.baidu.carlife.protocol", "com.baidu.carlife.vehicle",
                "com.honda.carlife", "com.honda.displayaudio.carlife", "com.baidu.lbs.CarLife",
            ]
            let reported = [
                "com.baidu.carlife", "com.baidu.carlife.iphone",
                "com.honda.carlife", "com.honda.displayaudio.carlife",
            ]
            Harness.equal(CarLifeAccessoryProtocols.matching(declared: declared, reported: reported), [
                "com.honda.carlife", "com.honda.displayaudio.carlife",
                "com.baidu.carlife.iphone", "com.baidu.carlife",
            ], "Honda first, then the iPhone-flavoured Baidu protocol, then the rest")
        }
        Harness.test("priority keeps the declared order within a rank and drops duplicates") {
            Harness.equal(CarLifeAccessoryProtocols.prioritised([
                "com.baidu.carlife", "com.honda.displayaudio.carlife",
                "com.honda.carlife", "com.baidu.carlife",
            ]), ["com.honda.displayaudio.carlife", "com.honda.carlife", "com.baidu.carlife"])
            Harness.equal(CarLifeAccessoryProtocols.prioritised(["proto.a", "proto.b"]), ["proto.a", "proto.b"],
                          "unknown protocols keep their declared order")
            Harness.equal(CarLifeAccessoryProtocols.prioritised([]), [])
        }
        Harness.test("a head unit reporting only generic protocols still gets an attempt") {
            // If Honda reports no Honda-specific protocol, the generic ones are all that is
            // left; returning nothing would silently disable wired mode.
            Harness.equal(CarLifeAccessoryProtocols.matching(
                declared: ["com.honda.carlife", "com.baidu.carlife"], reported: ["com.baidu.carlife"]
            ), ["com.baidu.carlife"])
        }
        Harness.test("phase parser reads the last phase field without splitting on characters") {
            let text = "session phase=awaiting_version phase_changed phase=device_sent"
            Harness.equal(CarLifeHandshakePhase.parse(text), "device_sent")
            Harness.equal(CarLifeHandshakePhase.title("device_sent"), "已报设备信息")
            Harness.equal(CarLifeHandshakePhase.parse("normal message phase=device_sent"), nil)
        }
        Harness.test("USB decoder accepts every single-byte boundary on all seven channels") {
            for channel in 1...7 {
                let message = CarLifeMessage(channel: channel, id: 98305, payload: Data([8, 3, 16, 0]))
                let chunks = try CarLifeFraming.usbChunks(message)
                Harness.equal(chunks.first?.count, 8)
                let decoder = CarLifeUSBDecoder()
                var received: [CarLifeMessage] = []
                for byte in chunks.reduce(Data(), +) { received += try decoder.append(Data([byte])) }
                Harness.equal(received.count, 1)
                Harness.equal(received.first?.channel, channel)
                Harness.equal(received.first?.id, 98305)
                Harness.equal(received.first?.payload, message.payload)
            }
        }
        Harness.test("USB decoder handles coalesced packets and non-zero Data slice indices") {
            let message = CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 0x55, count: 33_000))
            let packet = try CarLifeFraming.usbChunks(message).reduce(Data(), +)
            let decoder = CarLifeUSBDecoder()
            let sliced = (Data([0, 0]) + packet).dropFirst(2)
            Harness.equal(try decoder.append(sliced).count, 1)
            let two = try decoder.append(packet + packet)
            Harness.equal(two.count, 2)
            Harness.equal(two.last?.payload, message.payload)
            Harness.expect(try decoder.append(Data()).isEmpty, "consumed bytes discarded")
        }
        Harness.test("USB parser rejects mismatched lengths before waiting for the entire body") {
            let decoder = CarLifeUSBDecoder()
            let malformed = Data([0,0,0,1, 0,0,0,10, 0,4,0,0, 0,1,128,1])
            Harness.throwsError({ _ = try decoder.append(malformed) }, "outer length says 10, inner length says 12")
            Harness.throwsError({ _ = try CarLifeUSBDecoder().append(Data([0,0,0,8, 0,0,0,8])) }, "invalid channel")
            Harness.throwsError({ _ = try CarLifeUSBDecoder(maxFrameBytes: 20).append(Data([0,0,0,1, 0,0,0,21])) }, "bounded frame size")
        }
        Harness.test("USB output yields immediately when no space is available") {
            // This case measures one drain finishing a whole packet, which is the contract only
            // when the transfer-boundary hold is off; the hold has its own test below.
            CarLifeOutputQueue.holdChunkBoundary = false
            defer { CarLifeOutputQueue.holdChunkBoundary = true }
            let queue = CarLifeOutputQueue()
            let output = FakeByteOutput()
            output.hasSpaceAvailable = false
            var completed = 0
            Harness.expect(try queue.enqueue(CarLifeMessage(channel: 1, id: 65538, payload: Data())) { completed += 1 }, "queued")
            let pending = queue.pendingBytes
            Harness.equal(try queue.drain(to: output), 0)
            Harness.equal(output.calls, 0)
            Harness.equal(completed, 0)
            Harness.equal(queue.pendingBytes, pending)
            Harness.equal(queue.writtenPackets, 0, "enqueue is not a completed stream write")
            Harness.equal(queue.writtenBytes, 0)
            output.hasSpaceAvailable = true
            Harness.equal(try queue.drain(to: output), pending)
            Harness.equal(completed, 1)
            Harness.equal(queue.writtenPackets, 1)
            Harness.equal(queue.writtenBytes, Int64(pending))
            Harness.expect(queue.isEmpty, "drained after hasSpaceAvailable")
        }
        Harness.test("USB partial writes preserve headers order and payload") {
            let queue = CarLifeOutputQueue()
            let output = FakeByteOutput()
            output.maxWrite = 3
            let first = CarLifeMessage(channel: 2, id: 131073, payload: Data(repeating: 0x65, count: 40_000))
            let second = CarLifeMessage(channel: 1, id: 65611, payload: Data([8,1]))
            var completed: [Int] = []
            _ = try queue.enqueue(first) { completed.append(1) }
            _ = try queue.enqueue(second) { completed.append(2) }
            Harness.equal(try queue.drain(to: output, maxChunks: 1), 8,
                          "one drain finishes the whole 8-byte outer header")
            Harness.equal(completed, [])
            Harness.equal(queue.writtenPackets, 0, "a header alone is not a written message")
            Harness.equal(queue.writtenBytes, 8)
            while !queue.isEmpty { _ = try queue.drain(to: output) }
            let expected = try (CarLifeFraming.usbChunks(first) + CarLifeFraming.usbChunks(second)).reduce(Data(), +)
            Harness.equal(output.bytes, expected)
            Harness.equal(completed, [1,2])
            Harness.equal(queue.pendingBytes, 0)
            Harness.equal(queue.writtenPackets, 2)
            Harness.equal(queue.writtenBytes, Int64(expected.count))
            queue.reset()
            Harness.equal(queue.writtenPackets, 0)
            Harness.equal(queue.writtenBytes, 0)
        }
        Harness.test("a chunk is never split across writes even when the stream is slow") {
            // AOAHostSetup.java:352-356 treats a short outer-header read as fatal and
            // AOAConnectManager.java:266-290 then breaks its read thread without a reconnect,
            // so a header delivered as several transfers kills the receiver for good.
            let queue = CarLifeOutputQueue()
            let output = FakeByteOutput()
            output.maxWrite = 3
            _ = try queue.enqueue(CarLifeMessage(channel: 1, id: 65538, payload: Data([8, 1])))
            while !queue.isEmpty { _ = try queue.drain(to: output, maxChunks: 1) }
            Harness.expect(queue.isEmpty, "queue drains")
            Harness.equal(output.bytes.count, 18, "complete outer header plus inner frame")
            Harness.equal(Array(output.bytes.prefix(8)),
                          [0, 0, 0, 1, 0, 0, 0, 10], "outer header bytes are intact")
            Harness.equal(Array(output.bytes.suffix(10)),
                          [0, 2, 0, 0, 0, 1, 0, 2, 8, 1], "inner frame bytes are intact")
        }
        Harness.test("the outer header is held open as its own transfer boundary") {
            // AOAConnectManager.java:271-289 reads the 8-byte outer header with one
            // bulkTransferIn and the body with a second. iOS does not promise that two
            // OutputStream writes stay two USB transfers, so drain stops after the header
            // chunk and lets the next event finish the body.
            CarLifeOutputQueue.holdChunkBoundary = true
            defer { CarLifeOutputQueue.holdChunkBoundary = false }
            let queue = CarLifeOutputQueue()
            let output = FakeByteOutput()
            _ = try queue.enqueue(CarLifeMessage(channel: 1, id: 65538, payload: Data([8, 1])))
            Harness.equal(try queue.drain(to: output), 8, "the header chunk alone is written")
            Harness.equal(output.bytes.count, 8, "the body has not followed yet")
            Harness.equal(queue.writtenPackets, 0, "a header alone is not a written message")
            Harness.expect(!queue.isEmpty, "the body is still queued")
            Harness.equal(try queue.drain(to: output), 10, "the next event writes the body")
            Harness.expect(queue.isEmpty, "queue drains")
            Harness.equal(queue.writtenPackets, 1)
            Harness.equal(Array(output.bytes.prefix(8)), [0, 0, 0, 1, 0, 0, 0, 10],
                          "outer header bytes are intact")
            Harness.equal(Array(output.bytes.suffix(10)), [0, 2, 0, 0, 0, 1, 0, 2, 8, 1],
                          "inner frame bytes are intact")
        }
        Harness.test("one drain never advances past a chunk it could not finish") {
            let queue = CarLifeOutputQueue()
            let output = FakeByteOutput()
            output.resultOverride = 0
            _ = try queue.enqueue(CarLifeMessage(channel: 1, id: 65538, payload: Data([8, 1])))
            _ = try queue.enqueue(CarLifeMessage(channel: 1, id: 65560, payload: Data()))
            Harness.equal(try queue.drain(to: output), 0)
            Harness.equal(output.calls, 1, "a blocked chunk stops the drain immediately")
            Harness.equal(queue.pendingBytes, 34, "both packets remain queued in order")
            Harness.equal(queue.writtenPackets, 0)
        }
        Harness.test("USB zero-byte and error writes never spin") {
            let queue = CarLifeOutputQueue()
            let output = FakeByteOutput()
            _ = try queue.enqueue(CarLifeMessage(channel: 1, id: 65538, payload: Data()))
            output.resultOverride = 0
            Harness.equal(try queue.drain(to: output), 0)
            Harness.equal(output.calls, 1)
            output.resultOverride = -1
            Harness.throwsError({ _ = try queue.drain(to: output) }, "write failed")
            output.resultOverride = 9999
            Harness.throwsError({ _ = try queue.drain(to: output) }, "invalid write count")
        }
        Harness.test("USB queue is bounded and reset discards old completions") {
            let queue = CarLifeOutputQueue(limitBytes: 32)
            let packet = CarLifeMessage(channel: 1, id: 65538, payload: Data())
            var stale = false
            Harness.expect(try queue.enqueue(packet) { stale = true }, "first packet")
            Harness.expect(try queue.enqueue(packet), "second packet")
            Harness.expect(try !queue.enqueue(packet), "third packet rejected without losing queued bytes")
            Harness.equal(queue.pendingBytes, 32)
            queue.reset()
            Harness.equal(queue.pendingBytes, 0)
            _ = try queue.drain(to: FakeByteOutput())
            Harness.expect(!stale, "stopped connection has no old completion")
        }
        Harness.test("USB attach replacements do not accumulate historical transport counts") {
            let host = RecordingHost()
            let session = CarLifeSession(peer: "usb", config: CarLifeConfig(), info: CarLifeDeviceInfo(),
                                         host: host, status: { _ in }, diagnostic: { _ in })
            let old = RecordingChannel(channel: 1, isUsb: true)
            session.attach(old)
            session.attach(RecordingChannel(channel: 1, isUsb: true))
            Harness.equal(session.channelsWithUsb, 1)
            Harness.expect(old.closed, "replaced transport closes")
            session.close()
            Harness.equal(session.channelsWithUsb, 0)
        }
    }
}
