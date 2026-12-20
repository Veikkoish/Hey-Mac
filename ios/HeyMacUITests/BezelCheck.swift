import XCTest
import UIKit

@MainActor
enum BezelCheck {
    // Centred 123.6 × 59.2 mm opening over the Xs display. Require another
    // 18 points (~3 mm, 54 physical pixels) inside each edge of the opening.
    static func safeBounds(_ screen: CGRect) -> CGRect {
        screen.insetBy(dx: screen.width * (1 - 123.6 / 134.8) / 2 + 18,
                       dy: screen.height * (1 - 59.2 / 62.3) / 2 + 18)
    }

    private static var background: [UInt8] = []

    static func prepare(_ app: XCUIApplication) {
        guard background.isEmpty else { return }
        app.launchEnvironment["HEYMAC_UI_TEST"] = "background"
        app.launch()
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        background = pixels(XCUIScreen.main.screenshot(), size: app.frame.size)
        app.terminate()
    }

    // Render upright at one sample per point, including non-accessible artwork.
    static func pixels(_ shot: XCUIScreenshot, size: CGSize) -> [UInt8] {
        let w = Int(size.width), h = Int(size.height)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                    bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            shot.image.draw(in: CGRect(origin: .zero, size: size))
            UIGraphicsPopContext()
        }
        return bytes
    }

    static func check(_ app: XCUIApplication, shot: XCUIScreenshot) {
        let screen = app.frame
        let actual = pixels(shot, size: screen.size)
        guard actual.count == background.count else { return XCTFail("Screen dimensions changed") }
        if let point = violation(actual, comparedTo: background, screen: screen) {
            XCTFail("Foreground too close to the bezel at \(point). Safe area: \(safeBounds(screen))")
        }
    }

    static func violation(_ actual: [UInt8], comparedTo background: [UInt8], screen: CGRect) -> CGPoint? {
        let safe = safeBounds(screen)
        let w = Int(screen.width), h = Int(screen.height)
        for y in 0..<h {
            for x in 0..<w {
                if safe.contains(CGPoint(x: x, y: y)) { continue }
                // iOS briefly restores its home indicator after touch input.
                if y >= h - 14 && y <= h - 7 && abs(x - w / 2) <= 107 { continue }
                let i = (y * w + x) * 4
                for c in i..<(i + 3) where abs(Int(actual[c]) - Int(background[c])) > 18 {
                    return CGPoint(x: x, y: y)
                }
            }
        }
        return nil
    }
}

@MainActor
final class BezelCheckTests: XCTestCase {
    func testArtworkJustInsideEachCutoutEdgeIsRejected() {
        print("HEYMAC_CLIP begin \(Date().timeIntervalSince1970) testBezel pixel-check")
        defer { print("HEYMAC_CLIP end \(Date().timeIntervalSince1970)") }
        let screen = CGRect(x: 0, y: 0, width: 812, height: 375)
        let blank = [UInt8](repeating: 0, count: 812 * 375 * 4)
        for (x, y) in [(36, 185), (776, 185), (160, 12), (160, 363), (406, 187)] {
            var sample = blank
            sample[(y * 812 + x) * 4] = 255
            let hit = BezelCheck.violation(sample, comparedTo: blank, screen: screen)
            XCTAssertEqual(hit, x == 406 ? nil : CGPoint(x: x, y: y))
        }
    }
}
