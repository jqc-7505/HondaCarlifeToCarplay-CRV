import AVFoundation
import Foundation

@main
struct GeneratePreviewFrames {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let completed = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var frames: [CarLifeVideoFrame] = []
        let encoder = try CarLifeVideoEncoder(width: 640, height: 360, fps: 30) { frame in
            lock.lock(); frames.append(frame); lock.unlock(); completed.signal()
        }
        for (index, values) in [[145, 54, 34], [145, 54, 34], [160, 60, 200]].enumerated() {
            var pixel: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel) == kCVReturnSuccess,
                  let pixel else { throw NSError(domain: "fixturePixel", code: 1) }
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddressOfPlane(pixel, 0), Int32(values[0]),
                   CVPixelBufferGetBytesPerRowOfPlane(pixel, 0) * CVPixelBufferGetHeightOfPlane(pixel, 0))
            let uv = CVPixelBufferGetBaseAddressOfPlane(pixel, 1)!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<CVPixelBufferGetHeightOfPlane(pixel, 1) {
                for col in stride(from: 0, to: CVPixelBufferGetBytesPerRowOfPlane(pixel, 1), by: 2) {
                    uv[row * CVPixelBufferGetBytesPerRowOfPlane(pixel, 1) + col] = UInt8(values[1])
                    uv[row * CVPixelBufferGetBytesPerRowOfPlane(pixel, 1) + col + 1] = UInt8(values[2])
                }
            }
            CVPixelBufferUnlockBaseAddress(pixel, [])
            if index != 1 { encoder.requestKeyFrame() }
            try encoder.encode(pixel)
            guard completed.wait(timeout: .now() + 5) == .success else { throw NSError(domain: "fixtureEncode", code: 1) }
            lock.lock(); let frame = frames[index]; lock.unlock()
            guard frame.keyFrame == (index != 1) else { throw NSError(domain: "fixtureFrameType", code: index) }
            var annex = Data()
            if frame.keyFrame {
                let sets = try CarLifeNal.parameterSets(fromAvcC: frame.format.avcC)
                for unit in sets.sps + sets.pps { annex.append(contentsOf: [0,0,0,1]); annex.append(unit) }
            }
            annex.append(try CarLifeNal.avccToAnnexB(frame.data))
            try annex.write(to: folder.appendingPathComponent(["warm.h264", "dependent.h264", "fresh.h264"][index]))
        }
        encoder.invalidate()
        print("FIXTURE_FRAMES: H264_IDR_P_IDR 640x360")
    }
}
