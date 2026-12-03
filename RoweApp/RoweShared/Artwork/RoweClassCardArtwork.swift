import SwiftUI
import RoweCore

// MARK: - Rectangular Monochrome Isometric Class Card (Shared iOS & macOS)
//
// Inspired directly by the pure black-and-white isometric SVG language:
// - Crisp rectangular geometry with customizable isometric line-art background motifs
// - Signature solid-ink lower-left bevel edge (toggleable per class)
// - Adaptive / Paper Ink / Noir Ink surface modes
// - Course code pill, bold class title, schedule/subtitle, and page-day count badge

public struct RoweClassCardView: View {
    public let document: RoweDocument
    public var compact: Bool = false

    @Environment(\.colorScheme) private var systemScheme

    public init(document: RoweDocument, compact: Bool = false) {
        self.document = document
        self.compact = compact
    }

    private var cardStyle: ClassCardStyle {
        document.classCardStyle ?? ClassCardStyle()
    }

    private var isInvertedDark: Bool {
        switch cardStyle.surface {
        case .adaptive: return systemScheme == .dark
        case .paper: return false
        case .inverted: return true
        }
    }

    private var bgColor: Color {
        isInvertedDark ? Color(red: 0.085, green: 0.088, blue: 0.095) : Color.white
    }

    private var inkColor: Color {
        isInvertedDark ? Color(white: 0.95) : Color(white: 0.08)
    }

    private var pageCount: Int {
        let breaks = document.blocks.filter { $0.deletedAt == nil && $0.kind == .line && $0.separatorStyle == .pageBreak }.count
        return breaks + 1
    }

    public var body: some View {
        let radius: CGFloat = 16
        ZStack(alignment: .topLeading) {
            bgColor

            // Monochrome isometric SVG motif on the trailing edge
            RoweClassPatternCanvas(
                pattern: cardStyle.pattern,
                ink: inkColor,
                surface: bgColor
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                HStack(alignment: .center, spacing: 6) {
                    if !cardStyle.courseCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(cardStyle.courseCode.uppercased())
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(isInvertedDark ? Color.black : Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(inkColor))
                    } else {
                        Text("CLASS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(inkColor.opacity(0.70))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .strokeBorder(inkColor.opacity(0.28), lineWidth: 1)
                            )
                    }

                    Spacer()

                    if document.isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(inkColor.opacity(0.75))
                    }
                    if document.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(inkColor.opacity(0.75))
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 3) {
                    Text(document.displayTitle)
                        .font(.system(size: compact ? 16 : 18, weight: .bold))
                        .foregroundStyle(inkColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if !cardStyle.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(cardStyle.subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(inkColor.opacity(0.62))
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 8) {
                    Label("\(pageCount) \(pageCount == 1 ? "day" : "days")", systemImage: "doc.plaintext")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(inkColor.opacity(0.58))

                    Text("·")
                        .foregroundStyle(inkColor.opacity(0.32))

                    Text(document.updatedAt.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(inkColor.opacity(0.58))

                    Spacer()

                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(inkColor.opacity(0.65))
                }
                .padding(.top, 2)
            }
            .padding(compact ? 14 : 18)
        }
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 132 : 148)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(inkColor.opacity(isInvertedDark ? 0.24 : 0.85), lineWidth: 1.4)
        )
        .background {
            if cardStyle.showSolidBevel {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(inkColor.opacity(isInvertedDark ? 0.32 : 0.92))
                    .offset(x: -3, y: 4)
            }
        }
        .padding(.leading, cardStyle.showSolidBevel ? 3 : 0)
        .padding(.bottom, cardStyle.showSolidBevel ? 4 : 0)
    }
}

/// Pure monochrome isometric line-art background patterns for rectangular Class Cards.
public struct RoweClassPatternCanvas: View {
    public let pattern: ClassCardPattern
    public let ink: Color
    public let surface: Color

    public init(pattern: ClassCardPattern, ink: Color, surface: Color) {
        self.pattern = pattern
        self.ink = ink
        self.surface = surface
    }

    public var body: some View {
        Canvas { ctx, sz in
            let w = sz.width
            let h = sz.height
            let faint = ink.opacity(0.11)
            let med = ink.opacity(0.24)
            let strong = ink.opacity(0.45)

            switch pattern {
            case .stackedSheets:
                // Signature stacked isometric sheets tucked on top-right
                let ox = w - 58
                let oy: CGFloat = 46
                for idx in 0..<3 {
                    let dy = CGFloat(idx) * -7.0
                    var p = Path()
                    p.move(to: CGPoint(x: ox, y: oy + dy - 14))
                    p.addLine(to: CGPoint(x: ox + 26, y: oy + dy))
                    p.addLine(to: CGPoint(x: ox, y: oy + dy + 14))
                    p.addLine(to: CGPoint(x: ox - 26, y: oy + dy))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(surface))
                    ctx.stroke(p, with: .color(idx == 2 ? strong : med), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
                }
                // Floating dashed top sheet
                var dash = Path()
                let dy: CGFloat = -23
                dash.move(to: CGPoint(x: ox, y: oy + dy - 14))
                dash.addLine(to: CGPoint(x: ox + 26, y: oy + dy))
                dash.addLine(to: CGPoint(x: ox, y: oy + dy + 14))
                dash.addLine(to: CGPoint(x: ox - 26, y: oy + dy))
                dash.closeSubpath()
                ctx.stroke(dash, with: .color(med), style: StrokeStyle(lineWidth: 1.1, dash: [3, 3]))

            case .isoGrid:
                // True 30-degree isometric drafting grid on trailing half
                var grid = Path()
                let startX = w * 0.42
                var x = startX
                while x < w + h {
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x - h * 1.732, y: h))
                    grid.move(to: CGPoint(x: x - h * 0.8, y: 0))
                    grid.addLine(to: CGPoint(x: x - h * 0.8 + h * 1.732, y: h))
                    x += 22
                }
                ctx.stroke(grid, with: .color(faint), style: StrokeStyle(lineWidth: 0.85))

            case .orbitRings:
                // Concentric isometric ellipses on top-right
                let cx = w - 42
                let cy: CGFloat = 34
                for (i, r) in [14.0, 26.0, 38.0, 50.0].enumerated() {
                    let rx = CGFloat(r) * 1.35
                    let ry = CGFloat(r) * 0.72
                    let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
                    let style = i.isMultiple(of: 2)
                        ? StrokeStyle(lineWidth: 1.0)
                        : StrokeStyle(lineWidth: 1.0, dash: [3, 3.5])
                    ctx.stroke(Path(ellipseIn: rect), with: .color(i == 0 ? strong : faint.opacity(1.8)), style: style)
                }

            case .circuitNodes:
                // Isometric orthogonal signal lines + hollow diamonds
                let ox = w - 96
                var lines = Path()
                lines.move(to: CGPoint(x: ox, y: 24))
                lines.addLine(to: CGPoint(x: ox + 36, y: 24))
                lines.addLine(to: CGPoint(x: ox + 52, y: 40))
                lines.addLine(to: CGPoint(x: w - 12, y: 40))
                lines.move(to: CGPoint(x: ox + 20, y: 56))
                lines.addLine(to: CGPoint(x: ox + 46, y: 56))
                lines.addLine(to: CGPoint(x: ox + 62, y: 40))
                ctx.stroke(lines, with: .color(med), style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))

                for pt in [CGPoint(x: ox, y: 24), CGPoint(x: ox + 52, y: 40), CGPoint(x: ox + 20, y: 56)] {
                    var d = Path()
                    d.move(to: CGPoint(x: pt.x, y: pt.y - 4))
                    d.addLine(to: CGPoint(x: pt.x + 4, y: pt.y))
                    d.addLine(to: CGPoint(x: pt.x, y: pt.y + 4))
                    d.addLine(to: CGPoint(x: pt.x - 4, y: pt.y))
                    d.closeSubpath()
                    ctx.fill(d, with: .color(surface))
                    ctx.stroke(d, with: .color(strong), lineWidth: 1.2)
                }

            case .diagonalHatch:
                // Architectural diagonal drafting strokes in corner
                var hatch = Path()
                var offset: CGFloat = w * 0.56
                while offset < w + h {
                    hatch.move(to: CGPoint(x: offset, y: 0))
                    hatch.addLine(to: CGPoint(x: offset - h * 0.85, y: h))
                    offset += 11
                }
                ctx.stroke(hatch, with: .color(faint), style: StrokeStyle(lineWidth: 1.0))

            case .blueprintMesh:
                // Crisp editorial dot matrix across trailing edge
                let step: CGFloat = 12
                var x = w * 0.48
                while x < w - 8 {
                    var y: CGFloat = 10
                    while y < h - 8 {
                        let dot = Path(ellipseIn: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                        ctx.fill(dot, with: .color(med))
                        y += step
                    }
                    x += step
                }
            }
        }
    }
}

// MARK: - Shared Class Creator & Card Customizer Sheet (iOS & macOS)

public struct RoweClassEditorSheet: View {
    public let existingDoc: RoweDocument?
    public var onSave: (_ title: String, _ style: ClassCardStyle) -> Void
    public var onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var title: String
    @State private var courseCode: String
    @State private var subtitle: String
    @State private var pattern: ClassCardPattern
    @State private var surface: ClassCardSurface
    @State private var showSolidBevel: Bool
    @State private var showMoreSettings: Bool = false

    public init(
        existingDoc: RoweDocument? = nil,
        onSave: @escaping (_ title: String, _ style: ClassCardStyle) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingDoc = existingDoc
        self.onSave = onSave
        self.onCancel = onCancel
        let style = existingDoc?.classCardStyle ?? ClassCardStyle()
        _title = State(initialValue: existingDoc?.title ?? "")
        _courseCode = State(initialValue: style.courseCode)
        _subtitle = State(initialValue: style.subtitle)
        _pattern = State(initialValue: style.pattern)
        _surface = State(initialValue: style.surface)
        _showSolidBevel = State(initialValue: style.showSolidBevel)
    }

    private var previewDocument: RoweDocument {
        RoweDocument(
            id: existingDoc?.id ?? "preview-class",
            spaceId: existingDoc?.spaceId ?? "preview",
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Algorithms & Complexity" : title,
            blocks: existingDoc?.blocks ?? [],
            isClassDocument: true,
            classCardStyle: ClassCardStyle(
                courseCode: courseCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "CS 301" : courseCode,
                subtitle: subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Mon · Wed · Fri" : subtitle,
                pattern: pattern,
                surface: surface,
                showSolidBevel: showSolidBevel
            )
        )
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(existingDoc == nil ? "New Class" : "Customize Class Card")
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            // Live rectangular Class Card preview
            RoweClassCardView(document: previewDocument, compact: true)

            VStack(spacing: 10) {
                TextField("Class Name (e.g. Computer Networks)", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

                HStack(spacing: 10) {
                    TextField("Code (e.g. CS 301)", text: $courseCode)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

                    TextField("Schedule / Room", text: $subtitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
            }

            DisclosureGroup(isExpanded: $showMoreSettings) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CARD PATTERN")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(ClassCardPattern.allCases, id: \.self) { pat in
                                let selected = pattern == pat
                                Button {
                                    pattern = pat
                                } label: {
                                    Text(pat.rawValue)
                                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? (colorScheme == .dark ? .black : .white) : .primary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(selected ? Color.primary : Color.primary.opacity(0.06))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        ForEach(ClassCardSurface.allCases, id: \.self) { surf in
                            let selected = surface == surf
                            Button {
                                surface = surf
                            } label: {
                                Text(surf.rawValue)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? (colorScheme == .dark ? .black : .white) : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule().fill(selected ? Color.primary : Color.primary.opacity(0.06))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("3D Bottom Shadow Edge", isOn: $showSolidBevel)
                            .font(.system(size: 13, weight: .medium))
                        Text("Adds a solid ink drop-edge along the bottom of the card.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                    Text("More Card Settings")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }

            Button {
                let style = ClassCardStyle(
                    courseCode: courseCode.trimmingCharacters(in: .whitespacesAndNewlines),
                    subtitle: subtitle.trimmingCharacters(in: .whitespacesAndNewlines),
                    pattern: pattern,
                    surface: surface,
                    showSolidBevel: showSolidBevel
                )
                onSave(title.trimmingCharacters(in: .whitespacesAndNewlines), style)
            } label: {
                Text(existingDoc == nil ? "Create Class" : "Save Changes")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Color.primary.opacity(canSave ? 1.0 : 0.35)))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
        }
        .padding(20)
    }
}
