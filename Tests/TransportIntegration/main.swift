// Real loopback head-unit fixture. The control socket stays open while all seven lanes,
// delayed ticks, video writes, Stop and restart are exercised. No UIKit or car is required.
import Foundation
import Darwin
@testable import CarLifeKit

func require(_ ok: Bool, _ label: String) {
    if ok { print("PASS: \(label)") }
    else { print("FAIL: \(label)"); exit(1) }
}
func listener() -> (Int32, Int) {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    require(result == 0, "fixture can bind loopback")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(fd, $0, &length) }
    }
    return (fd, Int(UInt16(bigEndian: addr.sin_port)))
}
func connect(_ port: Int) -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var yes: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_port = UInt16(port).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    require(result == 0, "client connected")
    return fd
}
func write(_ fd: Int32, id: Int, payload: Data = Data()) throws {
    let data = try CarLifeFraming.encode(CarLifeMessage(channel: 1, id: id, payload: payload))
    let count = data.withUnsafeBytes { send(fd, $0.baseAddress!, $0.count, 0) }
    require(count == data.count, "head-unit command sent")
}
func reply(_ fd: Int32, channel: Int, expected: Int) throws {
    let stream = CarLifeSocketReader(handle: fd)
    for _ in 0..<8 {
        guard let message = try CarLifeFraming.read(stream, channel: channel) else { break }
        if message.id == expected { print("PASS: reply id=\(expected) channel=\(channel)"); return }
    }
    require(false, "reply id=\(expected) channel=\(channel) before read timeout")
}
let reserved = (0..<7).map { _ in listener() }
var config = CarLifeConfig()
config.bindAddress = "127.0.0.1"
config.discovery = false
config.ports = reserved.map(\.1)
for item in reserved { Darwin.close(item.0) }
let server = try CarLifeServer(config: config)
try server.start()
let sockets = config.ports.map(connect)
try write(sockets[0], id: 98305, payload: CarLifeProtoWriter().number(1, 1).number(2, 0).build())
try reply(sockets[0], channel: 1, expected: 65538)
try write(sockets[0], id: 98343)
try reply(sockets[0], channel: 1, expected: 65540)
try write(sockets[0], id: 98311, payload: CarLifeProtoWriter().number(1, 832).number(2, 480).number(3, 30).build())
try reply(sockets[0], channel: 1, expected: 65544)
try write(sockets[0], id: 98313)
Thread.sleep(forTimeInterval: 0.05)
server.sendVideo(accessUnit: Data([0,0,0,1,0x65,0x01]))
try reply(sockets[1], channel: 2, expected: 131073)
require(server.isStreaming, "server streams while control socket remains open")
try reply(sockets[1], channel: 2, expected: 131074)
let stopped = DispatchSemaphore(value: 0)
DispatchQueue.global().async { server.stop(); stopped.signal() }
require(stopped.wait(timeout: .now() + 1) == .success, "Stop finishes while reader is blocked")
for fd in sockets { Darwin.close(fd) }
try server.start()
let restarted = connect(config.ports[0])
try write(restarted, id: 98305, payload: CarLifeProtoWriter().number(1, 1).build())
try reply(restarted, channel: 1, expected: 65538)
server.stop()
Darwin.close(restarted)
print("PASS: restart reuses listeners after Stop")
// An occupied third port must not leak listeners opened before that bind failed.
let blocker = listener()
var bad = config
bad.ports[2] = blocker.1
let partial = try CarLifeServer(config: bad)
var rejected = false
 do { try partial.start() } catch { rejected = true }
require(rejected, "occupied port produces a clean error")
Darwin.close(blocker.0)
try server.start()
server.stop()
print("PASS: failed start releases partially opened listeners")

// Real UDP round-trip: a receiver asks at 8999 (ephemeral in this fixture); the phone
// replies to its source port. This verifies more than sendto returning success.
let discoveryResponder = try CarLifeQueryResponder(port: 0)
defer { discoveryResponder.close() }
let udp = socket(AF_INET, SOCK_DGRAM, 0)
require(udp >= 0, "UDP discovery client opens")
defer { Darwin.close(udp) }
var udpTimeout = timeval(tv_sec: 2, tv_usec: 0)
setsockopt(udp, SOL_SOCKET, SO_RCVTIMEO, &udpTimeout, socklen_t(MemoryLayout<timeval>.size))
var udpTarget = sockaddr_in()
udpTarget.sin_family = sa_family_t(AF_INET)
udpTarget.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
udpTarget.sin_port = discoveryResponder.boundPort.bigEndian
udpTarget.sin_addr.s_addr = inet_addr("127.0.0.1")
let query = Data("{\"carlifehost\":\"query\"}".utf8)
let querySent = query.withUnsafeBytes { bytes in
    withUnsafePointer(to: &udpTarget) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            sendto(udp, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
}
require(querySent == query.count, "UDP discovery query sent")
var answered = 0
for _ in 0..<100 where answered == 0 {
    answered += discoveryResponder.drain(target: "127.0.0.1").count
    if answered == 0 { usleep(5_000) }
}
require(answered == 1, "UDP discovery query answered once")
var readyBytes = [UInt8](repeating: 0, count: 512)
let readyCount = recv(udp, &readyBytes, readyBytes.count, 0)
require(readyCount > 0 && Data(readyBytes.prefix(max(0, readyCount))) == Data(CarLifeDiscovery.readyReply.utf8),
        "UDP ready JSON received at receiver source port")
print("RESULT: TCP INTEGRATION PASSED")
print("RESULT: UDP DISCOVERY INTEGRATION PASSED")
