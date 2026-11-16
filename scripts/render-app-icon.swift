import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
enum RenderAppIcon {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        // ICNS identifies each size and scale with a four-character type.
        let representations = [
            ("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64), ("ic07", 128),
            ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024)
        ]
        var elements = Data()
        for (type, pixels) in representations {
            elements.append(container(type: type, payload: try renderPNG(pixels: pixels)))
        }
        try container(type: "icns", payload: elements).write(to: output, options: .atomic)
    }

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func container(type: String, payload: Data) -> Data {
        var bytes = Data(type.utf8)
        var length = UInt32(payload.count + 8).bigEndian
        withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
        bytes.append(payload)
        return bytes
    }

    private static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(
            colorSpace: colorSpace,
            components: [
                CGFloat((hex >> 16) & 0xFF) / 255,
                CGFloat((hex >> 8) & 0xFF) / 255,
                CGFloat(hex & 0xFF) / 255,
                alpha
            ]
        )!
    }

    private static func renderPNG(pixels: Int) throws -> Data {
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }

        let scale = CGFloat(pixels) / 1024
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        drawAppIcon(in: context)

        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    private static func drawAppIcon(in context: CGContext) {
        let bounds = CGRect(x: 96, y: 88, width: 832, height: 832)
        let tile = CGPath(roundedRect: bounds, cornerWidth: 192, cornerHeight: 192, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x111834, alpha: 0.34))
        context.setFillColor(color(0x232B64))
        context.addPath(tile)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(tile)
        context.clip()
        let gradient = CGGradient(
            colorsSpace: colorSpace, colors: [color(0x5966D5), color(0x3646A5), color(0x21295F)] as CFArray,
            locations: [0, 0.49, 1]
        )!
        context.drawLinearGradient(gradient, start: bounds.origin, end: CGPoint(x: 830, y: 950),
                                   options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])

        context.addPath(tile)
        context.setLineWidth(8)
        context.setStrokeColor(color(0xD5D8FF, alpha: 0.25))
        context.strokePath()
        context.restoreGState()

        for rowY: CGFloat in [287, 518] {
            let row = CGPath(roundedRect: CGRect(x: 180, y: rowY, width: 664, height: 218),
                             cornerWidth: 74, cornerHeight: 74, transform: nil)
            context.addPath(row)
            context.setFillColor(color(0x10183F, alpha: 0.38))
            context.setStrokeColor(color(0xB0BDFF, alpha: 0.25))
            context.setLineWidth(3)
            context.drawPath(using: .fillStroke)
        }

        context.saveGState()
        context.translateBy(x: 206, y: 216)
        context.scaleBy(x: 34, y: 32)
        TaskerIcon.drawChecklist(in: context, check: color(0x99F8D7),
                                 completed: color(0xF0F3FF), pending: color(0xB6C4FF))
        context.restoreGState()
    }
}
