#!/usr/bin/env swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Render the official Honda Fun App SVG supplied by the project owner.
// The SVG wraps its 300x203 artwork as a base64 JPEG; this tool extracts that
// artwork and reproduces the SVG's 24x24 white rounded tile at 1024x1024.

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let svgURL = CommandLine.arguments.count > 2
    ? URL(fileURLWithPath: CommandLine.arguments[2])
    : root.appendingPathComponent("tools/assets/HondaFunApp.svg")
let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : root.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")

let svg = try String(contentsOf: svgURL, encoding: .utf8)
guard let marker = svg.range(of: "data:image/jpeg;base64,") else {
    fatalError("HondaFunApp.svg does not contain the expected embedded JPEG")
}
let base64 = svg[marker.upperBound...].prefix { !$0.isWhitespace && $0 != "\"" }
guard let jpeg = Data(base64Encoded: String(base64)) else {
    fatalError("cannot decode embedded JPEG")
}

guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
      let artwork = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fatalError("cannot decode embedded artwork")
}

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
guard let ctx = CGContext(data: nil, width: size, height: size,
                          bitsPerComponent: 8, bytesPerRow: 0,
                          space: colorSpace, bitmapInfo: bitmapInfo.rawValue) else {
    fatalError("cannot create icon context")
}
ctx.interpolationQuality = .high
ctx.setAllowsAntialiasing(true)

// The SVG has a white rounded tile. Keep the PNG opaque because iOS app icons
// cannot contain an alpha channel; the system applies the final rounded mask.
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

let tile = CGRect(x: 0, y: 0, width: size, height: size)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 256, cornerHeight: 256,
                      transform: nil)
ctx.addPath(tilePath)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillPath()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// SVG: <rect x="2" y="5" width="20" height="13">. Core Graphics uses a
// bottom-left origin, so the vertical position is 24 - (5 + 13) = 6.
let scale = CGFloat(size) / 24
let artRect = CGRect(x: 2 * scale, y: 6 * scale,
                     width: 20 * scale, height: 13 * scale)
ctx.draw(artwork, in: artRect)
ctx.restoreGState()

guard let image = ctx.makeImage() else { fatalError("cannot render icon") }
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
guard let destination = CGImageDestinationCreateWithURL(
    output as CFURL, UTType.png.identifier as CFString, 1, nil
) else { fatalError("cannot create PNG destination") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("cannot write PNG") }
print("ICON=\(output.path)")
print("SOURCE=\(svgURL.path)")
print("SIZE=\(size)x\(size)")
