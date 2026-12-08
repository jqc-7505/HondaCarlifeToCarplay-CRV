import Foundation
import ImageIO
import CoreGraphics

@main
struct InspectPreviewFrames {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        var colors: [[UInt8]] = []
        for name in ["01-warm", "03-waiting-for-idr", "04-fresh"] {
            let url = folder.appendingPathComponent(name + ".png")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let crop = image.cropping(to: CGRect(x: image.width / 2, y: Int(Double(image.height) * 0.28), width: 1, height: 1)) else {
                throw NSError(domain: "fixtureImage", code: 1)
            }
            var pixel = [UInt8](repeating: 0, count: 4)
            let rendered = pixel.withUnsafeMutableBytes { data -> Bool in
                guard let context = CGContext(data: data.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1)); return true
            }
            guard rendered else { throw NSError(domain: "fixturePixel", code: 1) }
            let rgb = Array(pixel.prefix(3)); colors.append(rgb)
            print(name + " CENTER_RGB=" + rgb.map(String.init).joined(separator: ","))
        }
        let delta = zip(colors[0], colors[1]).map { abs(Int($0) - Int($1)) }.max()!
        print("HOLD_RGB_MAX_DELTA=" + String(delta))
        guard delta <= 3 else { print("RESULT: HOLD COLOR MISMATCH"); exit(1) }
        print("RESULT: HOLD COLOR MATCHED")
    }
}
