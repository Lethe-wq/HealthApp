// A generated label checks the production Vision table-row grouping without any personal photos.
import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let width = 1050
let height = 720
let graphics = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
graphics.setFillColor(CGColor(gray: 1, alpha: 1))
graphics.fill(CGRect(x: 0, y: 0, width: width, height: height))
let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, 43, nil)
func label(_ text: String, x: Int, y: Int) {
    let attrs: [NSAttributedString.Key: Any] = [
        .init(kCTFontAttributeName as String): font,
        .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    graphics.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, graphics)
}
label("营养成分表", x: 80, y: 610)
label("每100毫升", x: 430, y: 505)
let rows = [("能量", "200 kJ"), ("蛋白质", "3.2 g"), ("脂肪", "2.0 g"), ("碳水化合物", "5.0 g")]
for (index, row) in rows.enumerated() {
    label(row.0, x: 80, y: 415 - index * 85)
    label(row.1, x: 430, y: 415 - index * 85)
}
let data = NSMutableData()
let dst = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dst, graphics.makeImage()!, nil)
precondition(CGImageDestinationFinalize(dst))
let text = try await FoodLabelReader.readLabel(data as Data)
let parsed = LabelParser.parse(text)
guard parsed.basis == .per100mL, parsed.protein == 3.2, parsed.carbs == 5, parsed.fat == 2,
      abs((parsed.energyKcal ?? 0) - 200 / 4.184) < 0.01 else {
    fatalError("Generated label did not round-trip through Vision. Observed text: \(text)")
}
print("On-device Vision recognized generated per-100 mL label with all four nutrients.")
