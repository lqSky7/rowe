import SwiftUI
import CoreGraphics

// Native macOS pixel regression. Runs without a simulator.
// swiftc -parse-as-library RoweApp/RoweShared/MicroInteractions/RoweTaskStrikeRenderer.swift \
//   RoweApp/Tests/task_strike_frames_test.swift -o /tmp/rowe-strike && /tmp/rowe-strike
@main
enum TaskStrikeFramesTest {
    struct Frame {
        let width: Int, height: Int
        let red: Set<Int>
        let dark: Set<Int>
    }

    @MainActor
    static func frame(_ text: String, _ fraction: CGFloat, rtl: Bool = false, limit: Int? = nil) -> Frame {
        let label = Text(text)
            .font(.system(size: 19))
            .foregroundStyle(Color.black)
            .lineLimit(limit)
            .textRenderer(RoweStrikeRenderer(progress: fraction, color: .red,
                                            fallbackDirection: rtl ? .rightToLeft : .leftToRight,
                                            displayScale: 2))
            .frame(width: 164, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .background(Color.white)
        let renderer = ImageRenderer(content: label)
        renderer.scale = 2
        let source = renderer.cgImage!
        let w = source.width, h = source.height
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: colorSpace, bitmapInfo: flags)!
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        }
        var red = Set<Int>(), dark = Set<Int>()
        for pixel in 0..<(w * h) {
            let i = pixel * 4
            if bytes[i] > 180 && bytes[i + 1] < 85 && bytes[i + 2] < 85 { red.insert(pixel) }
            if bytes[i] < 60 && bytes[i + 1] < 60 && bytes[i + 2] < 60 { dark.insert(pixel) }
        }
        return Frame(width: w, height: h, red: red, dark: dark)
    }

    @MainActor
    static func main() {
        for (text, rtl, limit) in [("Check this wrapped task 👩🏽‍💻 with a second line", false, nil as Int?),
                                    ("مراجعة المشروع ثم إرسال تحديث", true, nil),
                                    ("RTL עברית 👨‍👩‍👧‍👦 العربية long long title", false, 1)] {
            let start = frame(text, 0, rtl: rtl, limit: limit)
            let half = frame(text, 0.5, rtl: rtl, limit: limit)
            let end = frame(text, 1, rtl: rtl, limit: limit)
            precondition((start.width, start.height) == (end.width, end.height))
            // Emoji can include red pixels by themselves. Compare newly drawn strike pixels only.
            let halfStroke = half.red.subtracting(start.red), fullStroke = end.red.subtracting(start.red)
            precondition(!halfStroke.isEmpty && halfStroke.count < fullStroke.count)
            precondition(halfStroke.isSubset(of: fullStroke))
            // Baseline ink must not move outside the fully painted strike rows.
            let strokeRows = Set(fullStroke.map { $0 / end.width })
            precondition(start.dark.filter { !strokeRows.contains($0 / start.width) } ==
                         end.dark.filter { !strokeRows.contains($0 / end.width) })
            precondition(frame(text, 0, rtl: rtl, limit: limit).dark == start.dark)
        }
        let ltrStart = frame("MMMMMMMM", 0.2), ltrEnd = frame("MMMMMMMM", 1)
        let rtlStart = frame("שלום עולם", 0.2, rtl: true), rtlEnd = frame("שלום עולם", 1, rtl: true)
        func xs(_ f: Frame) -> [Int] { f.red.map { $0 % f.width } }
        precondition(xs(ltrStart).min() == xs(ltrEnd).min())
        precondition(xs(rtlStart).max() == xs(rtlEnd).max())
        print("PASS: measured multiline, truncation, emoji, RTL, stable text layout and reversible endpoints")
    }
}
