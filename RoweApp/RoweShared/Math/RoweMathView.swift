import SwiftUI

/// Native SwiftUI LaTeX math parser and typesetter (fractions, radicals with overbar,
/// superscripts/subscripts, large operators, Greek letters, and upright `\text{...}`).
/// Zero external dependencies — works identically on macOS and iOS.
public struct RoweMathView: View, Equatable {
    public let latex: String
    public let fontSize: CGFloat
    public let inkColor: Color

    nonisolated public static func == (lhs: RoweMathView, rhs: RoweMathView) -> Bool {
        lhs.latex == rhs.latex && lhs.fontSize == rhs.fontSize && lhs.inkColor == rhs.inkColor
    }

    private final class ASTBox: NSObject {
        let node: MathNode
        init(_ node: MathNode) { self.node = node }
    }

    nonisolated(unsafe) private static let astCache: NSCache<NSString, ASTBox> = {
        let c = NSCache<NSString, ASTBox>()
        c.countLimit = 512
        return c
    }()

    private static func cachedAST(for latex: String) -> MathNode {
        let key = latex as NSString
        if let hit = astCache.object(forKey: key) {
            return hit.node
        }
        let parsed = LaTeXMathParser(latex).parse()
        astCache.setObject(ASTBox(parsed), forKey: key)
        return parsed
    }

    /// Leave empty or incomplete typesetting results in the original prose.
    public static func canRender(_ latex: String) -> Bool {
        cachedAST(for: latex).readiness == .visible
    }

    public init(latex: String, fontSize: CGFloat = 15, inkColor: Color = .primary) {
        self.latex = latex
        self.fontSize = fontSize
        self.inkColor = inkColor
    }

    public var body: some View {
        let ast = Self.cachedAST(for: latex)
        MathNodeView(node: ast, fontSize: fontSize, inkColor: inkColor)
            .fixedSize(horizontal: true, vertical: true)
    }
}

// MARK: - AST

private indirect enum MathNode {
    case empty
    case row([MathNode])
    case text(String, bold: Bool)
    case variable(String)
    case number(String)
    case op(String)
    case symbol(String)
    case fraction(num: MathNode, den: MathNode)
    case sqrt(index: MathNode?, radicand: MathNode)
    case script(base: MathNode, sup: MathNode?, sub: MathNode?)
    case largeOp(symbol: String, lower: MathNode?, upper: MathNode?)
    case accent(mark: String, body: MathNode)
}

private extension MathNode {
    enum Readiness { case empty, incomplete, visible }

    var readiness: Readiness {
        switch self {
        case .empty: return .empty
        case .text(let text, _), .variable(let text), .number(let text), .op(let text), .symbol(let text):
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .empty : .visible
        case .row(let children):
            var visible = false
            for child in children {
                switch child.readiness {
                case .incomplete: return .incomplete
                case .visible: visible = true
                case .empty: break
                }
            }
            return visible ? .visible : .empty
        case .fraction(let num, let den):
            return num.readiness == .visible && den.readiness == .visible ? .visible : .incomplete
        case .sqrt(let index, let body):
            return body.readiness == .visible && index?.readiness != .incomplete ? .visible : .incomplete
        case .script(let base, let sup, let sub):
            return base.readiness == .visible && (sup == nil || sup?.readiness == .visible) &&
                (sub == nil || sub?.readiness == .visible) ? .visible : .incomplete
        case .largeOp(_, let lower, let upper):
            return (lower == nil || lower?.readiness == .visible) &&
                (upper == nil || upper?.readiness == .visible) ? .visible : .incomplete
        case .accent(_, let body): return body.readiness == .visible ? .visible : .incomplete
        }
    }
}

// MARK: - Recursive-Descent LaTeX Parser

private final class LaTeXMathParser {
    private let chars: [Character]
    private var idx: Int = 0

    init(_ input: String) {
        self.chars = Array(input)
    }

    func parse() -> MathNode {
        parseSequence(stopAt: nil)
    }

    private var isAtEnd: Bool { idx >= chars.count }
    private func peek() -> Character? { isAtEnd ? nil : chars[idx] }
    private func advance() -> Character {
        let c = chars[idx]
        idx += 1
        return c
    }

    private func skipWhitespace() {
        while let c = peek(), c.isWhitespace { _ = advance() }
    }

    private func parseSequence(stopAt: Character?) -> MathNode {
        var nodes: [MathNode] = []
        while !isAtEnd {
            skipWhitespace()
            guard let c = peek() else { break }
            if let stop = stopAt, c == stop {
                _ = advance()
                break
            }
            if let node = parseScriptedAtom() {
                nodes.append(node)
            }
        }
        if nodes.isEmpty { return .empty }
        if nodes.count == 1 { return nodes[0] }
        return .row(nodes)
    }

    private func parseScriptedAtom() -> MathNode? {
        guard var base = parseAtom() else { return nil }
        var sup: MathNode?
        var sub: MathNode?

        while true {
            skipWhitespace()
            guard let c = peek(), c == "^" || c == "_" else { break }
            _ = advance()
            skipWhitespace()
            let arg = parseGroupOrAtom()
            if c == "^" {
                sup = arg
            } else {
                sub = arg
            }
        }

        if sup != nil || sub != nil {
            if case .largeOp(let sym, nil, nil) = base {
                return .largeOp(symbol: sym, lower: sub, upper: sup)
            }
            base = .script(base: base, sup: sup, sub: sub)
        }
        return base
    }

    private func parseGroupOrAtom() -> MathNode {
        skipWhitespace()
        if peek() == "{" {
            _ = advance()
            return parseSequence(stopAt: "}")
        }
        return parseAtom() ?? .empty
    }

    private func parseOptionalBracket() -> MathNode? {
        skipWhitespace()
        guard peek() == "[" else { return nil }
        _ = advance()
        return parseSequence(stopAt: "]")
    }

    private func parseRawBraceText() -> String {
        skipWhitespace()
        guard peek() == "{" else {
            return isAtEnd ? "" : String(advance())
        }
        _ = advance()
        var depth = 1
        var out = ""
        while !isAtEnd && depth > 0 {
            let c = advance()
            if c == "{" {
                depth += 1
                out.append(c)
            } else if c == "}" {
                depth -= 1
                if depth > 0 { out.append(c) }
            } else {
                out.append(c)
            }
        }
        return out
    }

    private func parseAtom() -> MathNode? {
        skipWhitespace()
        guard let c = peek() else { return nil }

        if c == "{" {
            _ = advance()
            return parseSequence(stopAt: "}")
        }
        if c == "}" {
            _ = advance()
            return nil
        }
        if c == "\\" {
            return parseCommand()
        }
        if c.isNumber {
            var num = ""
            while let ch = peek(), ch.isNumber || ch == "." {
                num.append(advance())
            }
            return .number(num)
        }
        if c.isLetter {
            _ = advance()
            return .variable(String(c))
        }
        _ = advance()
        switch c {
        case "+", "=", "<", ">":
            return .op(String(c))
        case "-":
            return .op("−")
        case "/":
            return .op("/")
        case ",":
            return .symbol(", ")
        case ";":
            return .symbol("; ")
        case ":":
            return .op(":")
        default:
            return .symbol(String(c))
        }
    }

    private func parseCommand() -> MathNode? {
        _ = advance() // consume '\'
        guard let first = peek() else { return nil }

        // Single-character escaped symbols: \{ \} \| \, \; \! \\
        if !first.isLetter {
            _ = advance()
            switch first {
            case "{": return .symbol("{")
            case "}": return .symbol("}")
            case "|": return .symbol("‖")
            case ",": return .symbol(" ")
            case ";": return .symbol(" ")
            case " ": return .symbol(" ")
            case "!": return .empty
            default: return .symbol(String(first))
            }
        }

        var cmd = ""
        while let ch = peek(), ch.isLetter {
            cmd.append(advance())
        }

        switch cmd {
        case "frac", "dfrac", "tfrac":
            let num = parseGroupOrAtom()
            let den = parseGroupOrAtom()
            return .fraction(num: num, den: den)
        case "sqrt":
            let index = parseOptionalBracket()
            let rad = parseGroupOrAtom()
            return .sqrt(index: index, radicand: rad)
        case "text", "mathrm", "operatorname", "textrm":
            return .text(parseRawBraceText(), bold: false)
        case "mathbf", "textbf", "bm":
            return .text(parseRawBraceText(), bold: true)
        case "mathbb":
            let raw = parseRawBraceText()
            return .text(Self.blackboardMap[raw] ?? raw, bold: false)
        case "hat":
            return .accent(mark: "ˆ", body: parseGroupOrAtom())
        case "bar", "overline":
            return .accent(mark: "¯", body: parseGroupOrAtom())
        case "vec":
            return .accent(mark: "→", body: parseGroupOrAtom())
        case "tilde":
            return .accent(mark: "˜", body: parseGroupOrAtom())
        case "left", "right":
            skipWhitespace()
            if peek() == "." {
                _ = advance()
                return .empty
            }
            if peek() == "\\" {
                return parseCommand()
            }
            if let delim = peek() {
                _ = advance()
                return .symbol(String(delim))
            }
            return .empty
        case "sum": return .largeOp(symbol: "∑", lower: nil, upper: nil)
        case "prod": return .largeOp(symbol: "∏", lower: nil, upper: nil)
        case "int": return .largeOp(symbol: "∫", lower: nil, upper: nil)
        case "lim": return .largeOp(symbol: "lim", lower: nil, upper: nil)
        case "sin", "cos", "tan", "log", "ln", "exp", "max", "min", "arg", "det", "softmax", "Attn":
            return .text(cmd, bold: false)
        case "quad": return .symbol("  ")
        case "qquad": return .symbol("    ")
        default:
            if let op = Self.operatorMap[cmd] { return .op(op) }
            if let sym = Self.symbolMap[cmd] { return .symbol(sym) }
            return .text(cmd, bold: false)
        }
    }

    private static let blackboardMap: [String: String] = [
        "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "E": "𝔼", "P": "ℙ"
    ]

    private static let operatorMap: [String: String] = [
        "times": "×", "cdot": "·", "pm": "±", "mp": "∓", "div": "÷",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "propto": "∝",
        "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆", "supset": "⊃",
        "cup": "∪", "cap": "∩", "to": "→", "rightarrow": "→", "leftarrow": "←",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "iff": "⇔", "mapsto": "↦", "circ": "∘"
    ]

    private static let symbolMap: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ",
        "sigma": "σ", "tau": "τ", "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ",
        "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
        "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃",
        "emptyset": "∅", "dots": "…", "ldots": "…", "cdots": "⋯", "vdots": "⋮",
        "langle": "⟨", "rangle": "⟩", "ell": "ℓ", "hbar": "ℏ", "top": "⊤", "bot": "⊥"
    ]
}

// MARK: - SwiftUI Recursive Typesetter

private struct MathNodeView: View {
    let node: MathNode
    let fontSize: CGFloat
    let inkColor: Color

    var body: some View {
        switch node {
        case .empty:
            EmptyView()

        case .row(let items):
            HStack(alignment: .center, spacing: 1) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, child in
                    MathNodeView(node: child, fontSize: fontSize, inkColor: inkColor)
                }
            }

        case .text(let str, let bold):
            Text(str)
                .font(.system(size: fontSize, weight: bold ? .semibold : .regular, design: .serif))
                .foregroundStyle(inkColor)

        case .variable(let str):
            Text(str)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .italic()
                .foregroundStyle(inkColor)

        case .number(let str):
            Text(str)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .foregroundStyle(inkColor)

        case .op(let str):
            Text(str)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .foregroundStyle(inkColor.opacity(0.9))
                .padding(.horizontal, str == "/" ? 2 : 3.5)

        case .symbol(let str):
            Text(str)
                .font(.system(size: fontSize, weight: .regular, design: .serif))
                .foregroundStyle(inkColor)

        case .fraction(let num, let den):
            VStack(spacing: 1.5) {
                MathNodeView(node: num, fontSize: max(10, fontSize * 0.84), inkColor: inkColor)
                    .padding(.horizontal, 3)
                Rectangle()
                    .fill(inkColor.opacity(0.75))
                    .frame(height: 1)
                MathNodeView(node: den, fontSize: max(10, fontSize * 0.84), inkColor: inkColor)
                    .padding(.horizontal, 3)
            }
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 2)

        case .sqrt(let index, let radicand):
            HStack(alignment: .center, spacing: 0) {
                if let index {
                    MathNodeView(node: index, fontSize: max(8.5, fontSize * 0.58), inkColor: inkColor)
                        .offset(x: 3, y: -fontSize * 0.34)
                }
                Text("√")
                    .font(.system(size: fontSize * 1.16, weight: .light, design: .serif))
                    .foregroundStyle(inkColor)
                MathNodeView(node: radicand, fontSize: fontSize, inkColor: inkColor)
                    .padding(.horizontal, 2.5)
                    .padding(.top, 1.5)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(inkColor.opacity(0.8))
                            .frame(height: 1)
                    }
            }
            .padding(.horizontal, 1.5)

        case .script(let base, let sup, let sub):
            HStack(alignment: .center, spacing: 0.5) {
                MathNodeView(node: base, fontSize: fontSize, inkColor: inkColor)
                VStack(alignment: .leading, spacing: 0) {
                    if let sup {
                        MathNodeView(node: sup, fontSize: max(9, fontSize * 0.68), inkColor: inkColor)
                            .offset(y: sub == nil ? -fontSize * 0.28 : -1)
                    }
                    if let sub {
                        MathNodeView(node: sub, fontSize: max(9, fontSize * 0.68), inkColor: inkColor)
                            .offset(y: sup == nil ? fontSize * 0.28 : 1)
                    }
                }
            }

        case .largeOp(let symbol, let lower, let upper):
            VStack(spacing: 0) {
                if let upper {
                    MathNodeView(node: upper, fontSize: max(9, fontSize * 0.64), inkColor: inkColor)
                }
                Text(symbol)
                    .font(.system(size: symbol == "lim" ? fontSize * 0.95 : fontSize * 1.38, weight: .regular, design: .serif))
                    .foregroundStyle(inkColor)
                if let lower {
                    MathNodeView(node: lower, fontSize: max(9, fontSize * 0.64), inkColor: inkColor)
                }
            }
            .padding(.horizontal, 2)

        case .accent(let mark, let body):
            VStack(spacing: -fontSize * 0.32) {
                Text(mark)
                    .font(.system(size: fontSize * 0.85, weight: .regular, design: .serif))
                    .foregroundStyle(inkColor)
                MathNodeView(node: body, fontSize: fontSize, inkColor: inkColor)
            }
        }
    }
}


// MARK: - Inline native TextKit math

import RoweCore
#if os(macOS)
import AppKit
private typealias InlinePlatformColor = NSColor
private typealias InlinePlatformFont = NSFont
#elseif os(iOS)
import UIKit
private typealias InlinePlatformColor = UIColor
private typealias InlinePlatformFont = UIFont
#endif

/// Native TextKit layout, not a parallel geometry calculation. The editor
/// regression harness can inspect actual line fragments and glyph hit targets.
struct RoweInlineMathLayoutSnapshot {
    struct Glyph {
        let displayedCharacter: Int
        let sourceOffset: Int
        let rect: CGRect
        let lineRect: CGRect
        let baselineY: CGFloat
        let isAttachment: Bool
    }
    let displayedText: String
    let glyphs: [Glyph]
    let sourceLength: Int
}

private func inlineAttachmentBounds(size: CGSize, axis: CGFloat, container: NSTextContainer?) -> CGRect {
    // Use the full available line, not the remainder after preceding prose:
    // TextKit can wrap the atomic equation intact onto the following line.
    let available = container.map { max(1, $0.size.width - 2 * $0.lineFragmentPadding) } ?? size.width
    let scale = min(1, available / max(1, size.width))
    return CGRect(x: 0, y: (axis - size.height / 2) * scale,
                  width: size.width * scale, height: size.height * scale)
}

#if os(macOS)
/// AppKit TextKit 1 still asks the attachment cell for metrics and rendering.
private final class RoweInlineMathCell: NSTextAttachmentCell {
    private let naturalSize: CGSize
    private let axis: CGFloat

    init(image: NSImage, size: CGSize, axis: CGFloat) {
        self.naturalSize = size
        self.axis = axis
        super.init(imageCell: image)
    }

    required init(coder: NSCoder) { fatalError("Inline math cells are view-only") }

    override func cellSize() -> NSSize { naturalSize }
    override func cellBaselineOffset() -> NSPoint {
        NSPoint(x: 0, y: axis - naturalSize.height / 2)
    }
    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect,
                            glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        inlineAttachmentBounds(size: naturalSize, axis: axis, container: textContainer)
    }
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        image?.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1,
                    respectFlipped: true, hints: nil)
    }
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?,
                       characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }
}
#endif

/// Immutable reading attachment. Never inserted into the editable text storage
/// or serialized with a document.
private final class RoweInlineMathAttachment: NSTextAttachment {
    let sourceEquation: RoweMathReading.InlineEquation
    private let naturalSize: CGSize
    private let axis: CGFloat

    init(equation: RoweMathReading.InlineEquation, image: CGImage, size: CGSize, axis: CGFloat) {
        self.sourceEquation = equation
        self.naturalSize = size
        self.axis = axis
        super.init(data: nil, ofType: nil)
        #if os(macOS)
        let native = NSImage(cgImage: image, size: size)
        self.image = native
        attachmentCell = RoweInlineMathCell(image: native, size: size, axis: axis)
        #else
        self.image = UIImage(cgImage: image, scale: CGFloat(image.width) / size.width, orientation: .up)
        #endif
        bounds = inlineAttachmentBounds(size: size, axis: axis, container: nil)
    }

    required init(coder: NSCoder) { fatalError("Inline math attachments are view-only") }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        inlineAttachmentBounds(size: naturalSize, axis: axis, container: textContainer)
    }
}

@MainActor
enum RoweInlineMathText {
    private final class Bitmap: NSObject {
        let image: CGImage
        let size: CGSize
        init(image: CGImage, size: CGSize) { self.image = image; self.size = size }
    }

    // Bound cost as well as count; an unusually long source cannot cause a huge
    // bitmap allocation. Repeated equations reuse the same rendered pixels.
    private static let cache: NSCache<NSString, Bitmap> = {
        let cache = NSCache<NSString, Bitmap>()
        cache.countLimit = 128
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private struct ResolvedInk {
        let color: Color
        let key: String
        init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
            color = Color(red: red, green: green, blue: blue, opacity: alpha)
            key = [red, green, blue, alpha].map { String(Double($0).bitPattern) }.joined(separator: ":")
        }
    }

    private static func resolved(_ color: InlinePlatformColor, dark: Bool) -> ResolvedInk? {
        #if os(macOS)
        var rgb: NSColor?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            rgb = color.usingColorSpace(.deviceRGB)
        }
        guard let rgb else { return nil }
        return ResolvedInk(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, alpha: rgb.alphaComponent)
        #else
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return ResolvedInk(red: r, green: g, blue: b, alpha: a)
        #endif
    }

    private static func bitmap(latex: String, fontSize: CGFloat, ink: ResolvedInk, dark: Bool, struck: Bool, scale: CGFloat) -> Bitmap? {
        guard latex.utf16.count <= 384, fontSize.isFinite, fontSize >= 8, fontSize <= 72 else { return nil }
        let key = "\(latex.utf16.count):\(latex)|\(Double(fontSize).bitPattern)|\(ink.key)|\(dark)|\(struck)|\(Double(scale).bitPattern)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let math = RoweMathView(latex: latex, fontSize: fontSize, inkColor: ink.color)
            .overlay(alignment: .center) {
                if struck { Rectangle().fill(ink.color).frame(height: 1) }
            }
            .padding(.vertical, 1)
            .fixedSize()
            .environment(\.colorScheme, dark ? .dark : .light)
        // Match the native display layout and bitmap resolution. Setting
        // rasterizationScale alone leaves ImageRenderer at its default 1x layout.
        let renderer = ImageRenderer(content: math.environment(\.displayScale, scale))
        renderer.scale = scale
        var result: Bitmap?
        renderer.render(rasterizationScale: scale) { size, draw in
            // ImageRenderer provides logical bounds before allocating pixels.
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
                  size.width <= 1024, size.height <= 192 else { return }
            let pixelsWide = Int(ceil(size.width * scale))
            let pixelsHigh = Int(ceil(size.height * scale))
            guard let ctx = CGContext(data: nil, width: pixelsWide, height: pixelsHigh,
                                      bitsPerComponent: 8, bytesPerRow: pixelsWide * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return }
            ctx.clear(CGRect(x: 0, y: 0, width: CGFloat(pixelsWide), height: CGFloat(pixelsHigh)))
            ctx.scaleBy(x: scale, y: scale)
            draw(ctx)
            guard let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return }
            var hasInk = false
            for offset in stride(from: 3, to: pixelsWide * pixelsHigh * 4, by: 4) where pixels[offset] != 0 {
                hasInk = true
                break
            }
            guard hasInk, let image = ctx.makeImage() else { return }
            result = Bitmap(image: image, size: CGSize(width: CGFloat(pixelsWide) / scale,
                                                       height: CGFloat(pixelsHigh) / scale))
        }
        if let result {
            cache.setObject(result, forKey: key, cost: result.image.bytesPerRow * result.image.height)
        }
        return result
    }

    /// Replace only successfully rendered single-dollar spans in the original
    /// attributed prose. All unaffected rich-text attributes remain byte-for-byte
    /// native. On failure the original literal span remains untouched.
    static func project(_ attributed: NSAttributedString, inline: [RoweMathReading.InlineEquation], dark: Bool, displayScale: CGFloat? = nil) -> NSAttributedString {
        guard !inline.isEmpty else { return attributed }
        #if os(macOS)
        let nativeScale = displayScale ?? NSScreen.main?.backingScaleFactor ?? 1
        let scale = nativeScale.isFinite ? min(3, max(1, nativeScale)) : 1
        #else
        let scale: CGFloat = 3
        #endif
        let result = NSMutableAttributedString(attributedString: attributed)
        let accepted = RoweMathReading.OffsetMap(sourceLength: attributed.length, rendered: inline).entries
        for entry in accepted.reversed() {
            let equation = entry.equation
            // The surrounding paragraph and formula's local font, ink and
            // highlight are inherited from the original source attributes.
            var attrs = attributed.attributes(at: equation.range.location, effectiveRange: nil)
            guard let font = attrs[.font] as? InlinePlatformFont,
                  let ink = attrs[.foregroundColor] as? InlinePlatformColor,
                  let color = resolved(ink, dark: dark),
                  let image = bitmap(latex: equation.latex, fontSize: font.pointSize, ink: color, dark: dark,
                                     struck: (attrs[.strikethroughStyle] as? Int ?? 0) != 0, scale: scale) else { continue }
            // The renderer's base symbols share the center of its math row;
            // align that math axis with the native prose's typographic center.
            let axis = (font.ascender + font.descender) / 2
            let attachment = RoweInlineMathAttachment(equation: equation, image: image.image, size: image.size, axis: axis)
            attrs[.attachment] = attachment
            attrs.removeValue(forKey: .link)
            let replacement = NSAttributedString(string: "\u{FFFC}", attributes: attrs)
            result.replaceCharacters(in: equation.range, with: replacement)
        }
        return result
    }

    static func cacheCost(_ attributed: NSAttributedString) -> Int {
        var cost = 0
        attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if let attachment = value as? RoweInlineMathAttachment {
                // Conservative 3x RGBA image cost. Ordinary rows remain cost 0.
                cost += Int(ceil(attachment.bounds.width * 3)) * Int(ceil(attachment.bounds.height * 3)) * 4
            }
        }
        return cost
    }

    static func map(in attributed: NSAttributedString, sourceLength: Int) -> RoweMathReading.OffsetMap {
        var rendered: [RoweMathReading.InlineEquation] = []
        attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if let attachment = value as? RoweInlineMathAttachment { rendered.append(attachment.sourceEquation) }
        }
        return RoweMathReading.OffsetMap(sourceLength: sourceLength, rendered: rendered)
    }

    static func accessibilityLabel(source: String, map: RoweMathReading.OffsetMap) -> String {
        let result = NSMutableString(string: source)
        for entry in map.entries.reversed() {
            result.replaceCharacters(in: entry.equation.range, with: "Equation: \(entry.equation.latex)")
        }
        return result as String
    }

    /// TextKit's nearest glyph supplies a caret boundary; a real hit within an
    /// attachment glyph instead opens the original LaTeX, regardless of which
    /// half of the atomic glyph the reader tapped.
    static func sourceOffset(at point: CGPoint, storage: NSTextStorage, manager: NSLayoutManager,
                             container: NSTextContainer, map: RoweMathReading.OffsetMap?) -> Int {
        guard storage.length > 0 else { return 0 }
        manager.ensureLayout(for: container)
        guard manager.numberOfGlyphs > 0 else { return 0 }
        var fraction: CGFloat = 0
        let glyph = manager.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard glyph < manager.numberOfGlyphs else { return map?.sourceLength ?? storage.length }
        var character = manager.characterIndexForGlyph(at: glyph)
        if let offset = map?.attachmentEditOffset(atDisplayedCharacter: character),
           manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(point) {
            return offset
        }
        if character < storage.length {
            let composed = (storage.string as NSString).rangeOfComposedCharacterSequence(at: character)
            character = fraction > 0.5 ? NSMaxRange(composed) : composed.location
        }
        let boundary = max(0, min(character, storage.length))
        return map?.sourceOffset(forDisplayedOffset: boundary) ?? boundary
    }

    static func snapshot(storage: NSTextStorage, manager: NSLayoutManager, container: NSTextContainer,
                         origin: CGPoint, map: RoweMathReading.OffsetMap?) -> RoweInlineMathLayoutSnapshot {
        manager.ensureLayout(for: container)
        let range = manager.glyphRange(for: container)
        var glyphs: [RoweInlineMathLayoutSnapshot.Glyph] = []
        for glyph in range.location..<NSMaxRange(range) {
            let character = manager.characterIndexForGlyph(at: glyph)
            let attachment = map?.attachmentEditOffset(atDisplayedCharacter: character)
            let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let location = manager.location(forGlyphAt: glyph)
            var baseline = line.minY + location.y + origin.y
            #if os(iOS)
            // TextKit 1 reports an attachment's draw anchor, not its text
            // baseline. Convert with the actual, width-dependent attachment
            // bounds. Native simulator verification measured 28.2pt anchor
            // plus -4.990234375pt origin = 23.209765625pt prose baseline.
            if attachment != nil, character < storage.length,
               let native = storage.attribute(.attachment, at: character, effectiveRange: nil) as? RoweInlineMathAttachment {
                let effectiveBounds = native.attachmentBounds(for: container, proposedLineFragment: line,
                                                              glyphPosition: location, characterIndex: character)
                baseline += effectiveBounds.origin.y
            }
            #endif
            glyphs.append(.init(displayedCharacter: character,
                                sourceOffset: attachment ?? map?.sourceOffset(forDisplayedOffset: character) ?? character,
                                rect: rect.offsetBy(dx: origin.x, dy: origin.y),
                                lineRect: line.offsetBy(dx: origin.x, dy: origin.y),
                                baselineY: baseline,
                                isAttachment: attachment != nil))
        }
        return RoweInlineMathLayoutSnapshot(displayedText: storage.string, glyphs: glyphs,
                                            sourceLength: map?.sourceLength ?? storage.length)
    }
}
