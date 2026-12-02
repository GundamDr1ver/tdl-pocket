import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: size * 4, space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let colors = [CGColor(red: 0.015, green: 0.20, blue: 0.29, alpha: 1),
              CGColor(red: 0.015, green: 0.65, blue: 0.71, alpha: 1)] as CFArray
let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1])!
context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0),
                           end: CGPoint(x: size, y: size), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

// A white download arrow and an open pocket remain legible at home-screen size.
context.setLineCap(.round)
context.setLineJoin(.round)
context.setStrokeColor(CGColor(red: 0.65, green: 0.96, blue: 0.97, alpha: 1))
context.setLineWidth(62)
context.move(to: CGPoint(x: 235, y: 355))
context.addLine(to: CGPoint(x: 235, y: 260))
context.addQuadCurve(to: CGPoint(x: 285, y: 210), control: CGPoint(x: 235, y: 210))
context.addLine(to: CGPoint(x: 739, y: 210))
context.addQuadCurve(to: CGPoint(x: 789, y: 260), control: CGPoint(x: 789, y: 210))
context.addLine(to: CGPoint(x: 789, y: 355))
context.strokePath()
context.setStrokeColor(CGColor(gray: 1, alpha: 1))
context.setLineWidth(80)
context.move(to: CGPoint(x: 512, y: 790))
context.addLine(to: CGPoint(x: 512, y: 410))
context.move(to: CGPoint(x: 355, y: 560))
context.addLine(to: CGPoint(x: 512, y: 403))
context.addLine(to: CGPoint(x: 669, y: 560))
context.strokePath()

let image = context.makeImage()!
let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
let center = (512 * size + 512) * 4
precondition(pixels[center] > 240 && pixels[center + 1] > 240 && pixels[center + 2] > 240, "Missing arrow")
precondition(pixels[1] > pixels[0] && pixels[2] > pixels[0], "Missing teal background")

let directory = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let destination = CGImageDestinationCreateWithURL(directory.appendingPathComponent("AppIcon.png") as CFURL,
                                                 UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
precondition(CGImageDestinationFinalize(destination), "Cannot write app icon")
try """
{"images":[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
""".write(to: directory.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
