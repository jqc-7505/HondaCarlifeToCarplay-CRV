import Foundation
import AVFoundation
import Darwin

let warmed = DispatchSemaphore(value: 0)
var didWarm = false
let started = DispatchSemaphore(value: 0), encoded = DispatchSemaphore(value: 0), decoded = DispatchSemaphore(value: 0)
let lock = NSLock()
var captured: CarLifeVideoFrame?
var pixelResult: CVPixelBuffer?
let bridge = CarPlayVideoBridge()
bridge.onLog = { line in print(line); if line.hasPrefix("carplay_bridge_started") { started.signal() } }
let source = try CarLifeVideoEncoder(width: 1280, height: 720, fps: 30) { frame in
    do {
        var annex = Data()
        lock.lock(); let isFirst = !didWarm; if isFirst { didWarm = true }; lock.unlock()
        if isFirst && frame.keyFrame {
            let sets = try CarLifeNal.parameterSets(fromAvcC: frame.format.avcC)
            for unit in sets.sps + sets.pps { annex.append(contentsOf: [0, 0, 0, 1]); annex.append(unit) }
        }
        annex.append(try CarLifeNal.avccToAnnexB(frame.data))
        bridge.append(annex, codec: .h264)
        if isFirst { warmed.signal() }
    } catch { print("BRIDGE_TEST: SOURCE_CONVERSION_ERROR \(error)") }
}
var input: CVPixelBuffer?
let status = CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
    [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &input)
guard status == kCVReturnSuccess, let input else { print("BRIDGE_TEST: INPUT_BUFFER_ERROR"); exit(1) }
CVPixelBufferLockBaseAddress(input, [])
for plane in 0..<CVPixelBufferGetPlaneCount(input) {
    memset(CVPixelBufferGetBaseAddressOfPlane(input, plane), plane == 0 ? 150 : 128,
           CVPixelBufferGetBytesPerRowOfPlane(input, plane) * CVPixelBufferGetHeightOfPlane(input, plane))
}
CVPixelBufferUnlockBaseAddress(input, [])
try source.encode(input)
guard warmed.wait(timeout: .now() + 5) == .success else { print("BRIDGE_TEST: PREVIEW_CACHE_TIMEOUT"); exit(1) }
bridge.start(width: 640, height: 480, fps: 20) { frame in
    lock.lock(); if captured == nil, frame.keyFrame { captured = frame; encoded.signal() }; lock.unlock()
}
guard started.wait(timeout: .now() + 5) == .success else { print("BRIDGE_TEST: START_TIMEOUT"); exit(1) }
source.requestKeyFrame()
// Subsequent IDRs intentionally carry no parameter sets: the desk-preview cache is required.
for _ in 0..<15 { try source.encode(input); usleep(40_000) }
guard encoded.wait(timeout: .now() + 10) == .success, let frame = captured else {
    print("BRIDGE_TEST: OUTPUT_TIMEOUT"); exit(1)
}
guard frame.format.width == 640, frame.format.height == 480 else { print("BRIDGE_TEST: WRONG_SIZE"); exit(1) }
let decoder = try TailingH264Decoder(configuration: frame.format.avcC, output: { pixel in
    lock.lock(); pixelResult = pixel; lock.unlock(); decoded.signal()
}, failure: { print("BRIDGE_TEST: OUTPUT_DECODE_ERROR \($0)"); decoded.signal() })
try decoder.decode(frame.data, presentationTimeMicroseconds: 0, isKeyframe: true)
guard decoded.wait(timeout: .now() + 5) == .success, let picture = pixelResult else { print("BRIDGE_TEST: DECODE_TIMEOUT"); exit(1) }
CVPixelBufferLockBaseAddress(picture, .readOnly)
let row = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
let base = CVPixelBufferGetBaseAddressOfPlane(picture, 0)!.assumingMemoryBound(to: UInt8.self)
let top = Int(base[10 * row + 320]), center = Int(base[240 * row + 320])
CVPixelBufferUnlockBaseAddress(picture, .readOnly)
guard center > top + 40 else { print("BRIDGE_TEST: ASPECT_FIT_PIXELS_FAILED top=\(top) center=\(center)"); exit(1) }
bridge.stop(); source.invalidate(); decoder.invalidate()
print("BRIDGE_TEST: PASS H264_1280x720_TO_640x480; IDR=1; PREVIEW_PARAMETER_CACHE=1; LETTERBOX_LUMA=\(top); PICTURE_LUMA=\(center)")
