// Runs the actual LocalNativeReceiver + Network.framework on the host.
// Does NOT simulate an iPhone accepting iAP2 or prove that iOS renders a CarPlay picture.
import Foundation
import Network
import Darwin

func pump(until condition: () -> Bool, timeout: TimeInterval = 4) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !condition(), Date() < end {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return condition()
}
func settle(_ interval: TimeInterval = 0.1) {
    let end = Date().addingTimeInterval(interval)
    _ = pump(until: { Date() >= end }, timeout: interval + 0.1)
}
func require(_ condition: Bool, _ result: String) {
    guard condition else { print("FAIL " + result); exit(1) }
    print("PASS " + result)
}

// macOS commonly has its own AirPlay receiver on 7000. Reserve a free, nonzero port, then
// pass that exact value as the production receiver's preferred port. The bug applies to any
// preferred port; forcing 7000 on an occupied host would test only the fallback, masking it.
func freePreferredPort() throws -> UInt16 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw POSIXError(.EIO) }
    defer { Darwin.close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard bound == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let named = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
    }
    guard named == 0 else { throw POSIXError(.EIO) }
    return UInt16(bigEndian: address.sin_port)
}

let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SOURCE_ROOT"] ?? FileManager.default.currentDirectoryPath)
// The supplied identity is only read and locally checked; no key bytes or signatures are printed.
let identity = try AccessoryIdentity(
    certificateChain: Data(contentsOf: root.appendingPathComponent("App/LocalIdentity/certificate.p7b")),
    leafCertificate: Data(contentsOf: root.appendingPathComponent("App/LocalIdentity/leaf.cer")),
    privateKeyX963: Data(contentsOf: root.appendingPathComponent("App/LocalIdentity/private.x963")))
let receiver = LocalNativeReceiver()
var logs: [String] = []
var callbacks: [UInt16] = []
var stopped: [CarLifeSourceStopReason] = []
var connected = 0
receiver.onLog = { logs.append($0) }
receiver.onListening = { callbacks.append($0) }
receiver.onStopReason = { stopped.append($0) }
receiver.onControlConnected = { connected += 1 }

var config = ReceiverConfiguration(address: "127.0.0.1", ssid: "integration-fixture",
    password: "", deviceID: "02:00:00:00:07:05")
config.name = "Local Receiver Integration"
config.port = try freePreferredPort()
let preferredPort = config.port
receiver.start(configuration: config, identity: identity)
let ready = pump(until: { logs.contains(where: { $0.hasPrefix("carplay_listening ") }) || !stopped.isEmpty })
settle()
// This is the 0.7.4 regression: ready on 7000, callback_count=0 because the preferred port
// was incorrectly recorded as an already-advertised port before the listener was ready.
if !ready || !stopped.isEmpty || callbacks.count != 1 {
    receiver.stop(); settle()
    print("FAIL first_ready: listener_ready=\(ready ? 1 : 0) callback_count=\(callbacks.count) expected=1")
    exit(1)
}
require(callbacks[0] == preferredPort, "first_ready configured_port callback_count=1")

// The same onListening callback used by LocalCarPlaySource must permit a real TCP control
// connection and RTSP response; merely testing a policy object missed the missing handshake.
let client = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: callbacks[0])!, using: .tcp)
var response = Data()
var clientError: String?
client.stateUpdateHandler = { state in
    if case .failed(let error) = state {
        DispatchQueue.main.async { clientError = error.localizedDescription }
    }
    guard case .ready = state else { return }
    let request = Data("OPTIONS * RTSP/1.0\r\nCSeq: 1\r\nContent-Length: 0\r\n\r\n".utf8)
    client.send(content: request, completion: .contentProcessed { error in
        if let error { DispatchQueue.main.async { clientError = error.localizedDescription } }
    })
    client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, error in
        DispatchQueue.main.async {
            if let data { response = data }
            if let error { clientError = error.localizedDescription }
        }
    }
}
client.start(queue: DispatchQueue(label: "local.receiver.fixture.client"))
require(pump(until: { !response.isEmpty || clientError != nil }) && clientError == nil
    && String(data: response, encoding: .utf8)?.contains("RTSP/1.0 200 OK") == true,
    "control_tcp OPTIONS status=200")
require(connected == 1, "control_connected callback_count=1")

// Foreground/resume while the listener is healthy must neither replace it nor launch a
// second accessory probe, including when a live control socket is still using it.
for _ in 0..<10 { receiver.reviveIfNeeded() }
settle(0.2)
require(callbacks.count == 1 && stopped.isEmpty, "healthy_resume x10 duplicate_callbacks=0")

// A new run reusing the same configured port MUST advertise it again.
receiver.stop(); settle(0.2); client.cancel(); settle(0.1)
callbacks = []; logs = []; stopped = []; connected = 0
receiver.start(configuration: config, identity: identity)
require(pump(until: { !callbacks.isEmpty || !stopped.isEmpty }) && callbacks == [preferredPort] && stopped.isEmpty,
    "new_run same_configured_port callback_count=1")
// Calls made immediately after Start used to mistake .setup for a dead listener.
receiver.stop(); settle(0.2)
callbacks = []; logs = []; stopped = []
receiver.start(configuration: config, identity: identity)
for _ in 0..<10 { receiver.reviveIfNeeded() }
require(pump(until: { !callbacks.isEmpty || !stopped.isEmpty }) && callbacks.count == 1 && stopped.isEmpty,
    "startup_resume x10 initial_callback_count=1")
settle(0.2)
require(!logs.contains(where: { $0.hasPrefix("carplay_listener_revive ") }),
    "startup_listener preserved_while_preparing=1")

receiver.stop(); settle(0.2)
callbacks = []; logs = []; stopped = []
// Port 0 asks NWListener for an ephemeral port. Its actual port must always be advertised.
config.port = 0
receiver.start(configuration: config, identity: identity)
require(pump(until: { !callbacks.isEmpty || !stopped.isEmpty }) && callbacks.count == 1
    && callbacks[0] > 0 && stopped.isEmpty, "ephemeral_port actual_port_advertised=1")
receiver.stop(); settle(0.2)
callbacks = []; logs = []; stopped = []
// A genuinely occupied preferred port must fall back and advertise the actual bound port.
let blocker = try NWListener(using: .tcp, on: .any)
var blockerReady = false
blocker.newConnectionHandler = { $0.cancel() }
blocker.stateUpdateHandler = { state in
    if case .ready = state { DispatchQueue.main.async { blockerReady = true } }
}
blocker.start(queue: DispatchQueue(label: "local.receiver.fixture.blocker"))
require(pump(until: { blockerReady }) && blocker.port != nil, "occupied_port fixture_ready=1")
config.port = blocker.port!.rawValue
receiver.start(configuration: config, identity: identity)
require(pump(until: { !callbacks.isEmpty || !stopped.isEmpty }) && callbacks.count == 1
    && callbacks[0] != config.port && stopped.isEmpty, "occupied_port fallback_actual_advertised=1")
receiver.stop(); blocker.cancel(); settle(0.2)
print("RESULT: LOCAL RECEIVER STARTUP INTEGRATION PASSED")
