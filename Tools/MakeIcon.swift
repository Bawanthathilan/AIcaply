import SwiftUI

// Draws Resources/AppIcon.icns from LogoMark. Run with ./build.sh icon
@main
enum MakeIcon {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = CGFloat(points * scale)
                // macOS icons leave a margin: the shape fills 824 of 1024.
                let renderer = ImageRenderer(content: LogoMark(size: pixels * 824 / 1024).frame(width: pixels, height: pixels))
                let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
                try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }
}
