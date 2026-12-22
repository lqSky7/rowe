import Foundation

/// A preset is stored in its original, canonical palette. Appearance changes
/// are presentation only: never rewrite the document, stamp its clock, or sync.
private struct EditionPalette: Sendable {
    let paper: String
    let ink: String
    let surround: [String]

    init(_ paper: String, _ ink: String, _ surround: [String]) {
        self.paper = paper
        self.ink = ink
        self.surround = surround
    }
}

private struct Edition: Sendable {
    let preset: ThemePreset
    let light: EditionPalette
    let dark: EditionPalette

    init(_ id: String, _ title: String, _ font: FontFamily, _ ruling: PaperPattern, _ divider: SeparatorStyle,
         _ accent: String, _ lightPaper: String, _ lightInk: String, _ darkPaper: String, _ darkInk: String,
         art: String? = nil) {
        let light = EditionPalette(lightPaper, lightInk, [accent, DocumentStyle.mix(accent, lightPaper, fraction: 0.70)])
        self.light = light
        dark = EditionPalette(darkPaper, darkInk, [
            DocumentStyle.mix(accent, darkPaper, fraction: 0.58),
            DocumentStyle.mix(accent, darkPaper, fraction: 0.88)
        ])
        preset = ThemePreset(id: id, name: title, style: DocumentStyle(
            themeId: id, backdropKind: art == nil ? .gradient : .sketch, backdropColorsHex: light.surround,
            documentColorHex: light.paper, paperPattern: ruling, textColorHex: light.ink, coverImageName: art,
            separatorStyle: divider, fontFamily: font
        ))
    }

    init?(legacy: ThemePreset) {
        guard let paper = legacy.style.documentColorHex, let ink = legacy.style.textColorHex else { return nil }
        preset = legacy
        let canonical = EditionPalette(paper, ink, legacy.style.backdropColorsHex)
        let accent = canonical.surround.first ?? paper
        let isLight = DocumentStyle.isHexLight(paper)
        let alternate = EditionPalette(
            DocumentStyle.mix(accent, isLight ? "#16161A" : "#FAFAF8", fraction: isLight ? 0.88 : 0.94),
            isLight ? "#EEECE7" : "#272728",
            canonical.surround.map { DocumentStyle.mix($0, isLight ? "#141416" : "#F1F0EC", fraction: 0.72) }
        )
        light = isLight ? canonical : alternate
        dark = isLight ? alternate : canonical
    }
}

public enum EditionShelf: String, CaseIterable, Sendable {
    case all = "All"
    case prints = "Illustrated"
    case papers = "Writing Papers"

    public func includes(_ preset: ThemePreset) -> Bool {
        switch self {
        case .all: true
        case .prints: preset.style.coverImageName != nil
        case .papers: preset.style.coverImageName == nil
        }
    }
}

extension ThemePreset {
    // Six original illustrated plates, followed by writing papers. Each paper
    // combines its own ink, stock, typeface, ruling and divider, not a wallpaper swap.
    private static let editions: [Edition] = [
        Edition("tideland", "Tideland", .iowan, .none, .light, "#748D9B", "#F4F7F6", "#20343A", "#18282F", "#E2EFEE", art: "RowePlateTideland"),
        Edition("herbarium", "Herbarium", .baskerville, .none, .dotted, "#99A18A", "#F9F8EF", "#34432D", "#222C23", "#EAF1D9", art: "RowePlateHerbarium"),
        Edition("quarry", "Quarry", .gillSans, .none, .strong, "#BB8979", "#FCF4EE", "#442D2A", "#302323", "#F4E4DA", art: "RowePlateQuarry"),
        Edition("observatory", "Observatory", .mono, .dots, .light, "#75869C", "#F2F5F8", "#243447", "#171F32", "#DCE7F5", art: "RowePlateObservatory"),
        Edition("ink_garden", "Ink Garden", .cochin, .none, .regular, "#98A8A0", "#F4F6F0", "#2C3933", "#1D2925", "#E3EBE0", art: "RowePlateInkGarden"),
        Edition("risograph", "Risograph", .avenir, .none, .strong, "#CA8A66", "#FFF6E7", "#3A2C30", "#2D2229", "#FBE9D6", art: "RowePlateRisograph"),
        Edition("dispatch", "Dispatch", .typewriter, .lines, .dotted, "#D3B78C", "#FCF5E7", "#3D3226", "#29231B", "#F1E5CC"),
        Edition("vellum", "Vellum", .hoefler, .none, .light, "#CDC0A5", "#FCF8EB", "#3D342B", "#25211D", "#EDE5D3"),
        Edition("blueprint", "Blueprint", .mono, .grid, .regular, "#6D94B2", "#EDF4FC", "#1D3851", "#152B3B", "#D3E7F9"),
        Edition("florilegium", "Florilegium", .palatino, .lines, .light, "#A6AA8C", "#F7F8EF", "#373F31", "#25291E", "#E6E9D6"),
        Edition("newsroom", "Newsroom", .georgia, .none, .strong, "#A7A5A1", "#F6F5F1", "#232323", "#222324", "#E9E7E3"),
        Edition("signal", "Signal", .courier, .crosshair, .dotted, "#93B4A6", "#EDF6EF", "#1B3A30", "#162B24", "#D4EBDD"),
        Edition("oxblood", "Oxblood", .baskerville, .none, .regular, "#A2797E", "#F9F0EE", "#462D37", "#301E27", "#EFDDE1"),
        Edition("graphite", "Graphite", .system, .dots, .light, "#9DA2AC", "#F3F4F6", "#293039", "#20242B", "#E3E6EF"),
        Edition("brass_ledger", "Brass Ledger", .gillSans, .grid, .strong, "#BDAC7D", "#FAF7EC", "#403926", "#2A261B", "#EDE5C9"),
        Edition("blue_letter", "Blue Letter", .cochin, .lines, .dotted, "#94A3BB", "#F4F6FB", "#2A354A", "#202638", "#E0E7F5"),
        Edition("carbon_copy", "Carbon Copy", .typewriter, .none, .dotted, "#9194AD", "#F2F1F7", "#37344B", "#252333", "#E4E0F2"),
        Edition("sorbet", "Sorbet", .rounded, .dots, .doodle, "#D7AA9C", "#FEF2E9", "#4A322C", "#312520", "#F4DED0"),
        Edition("glacier", "Glacier", .avenir, .none, .light, "#AEC9CD", "#F1F8F8", "#263E43", "#1A2A30", "#DEEEF1"),
        Edition("wild_plum", "Wild Plum", .iowan, .none, .regular, "#A893AA", "#FAF2F8", "#402F42", "#2C222E", "#EDDEEC"),
        Edition("specimen", "Specimen", .gillSans, .crosshair, .light, "#B4B4A5", "#F7F6F0", "#373A32", "#242820", "#E9EADA"),
        Edition("marigold", "Marigold", .georgia, .lines, .regular, "#C4A267", "#FFF7E3", "#493824", "#302718", "#F0E4C5"),
        Edition("typescript", "Typescript", .courier, .none, .regular, "#B8ABA1", "#FAF7F3", "#3B342E", "#292420", "#EAE4DA"),
        Edition("porcelain", "Porcelain", .hoefler, .none, .dotted, "#B7C3C3", "#F9FAF7", "#323D3C", "#202A2A", "#E7EFEB")
    ]

    /// Discovery shows Original and current editions; retired IDs remain resolvable.
    public static let builtInPresets: [ThemePreset] = Array(retiredCatalog.prefix(1)) + editions.map(\.preset)
    private static let byID = Dictionary(uniqueKeysWithValues: (retiredCatalog + editions.map(\.preset)).map { ($0.id, $0) })
    private static let palettes = Dictionary(uniqueKeysWithValues:
        (retiredCatalog.compactMap(Edition.init(legacy:)) + editions).map { ($0.preset.id, $0) })

    public static func named(_ id: String) -> ThemePreset? { byID[id] }

    fileprivate static func resolve(_ style: DocumentStyle, dark: Bool) -> DocumentStyle {
        guard let edition = palettes[style.themeId] else { return style }
        let original = edition.preset.style
        let palette = dark ? edition.dark : edition.light
        var result = style
        // Custom values remain explicit; only colors inherited from the preset adapt.
        if style.documentColorHex == original.documentColorHex { result.documentColorHex = palette.paper }
        if style.textColorHex == original.textColorHex { result.textColorHex = palette.ink }
        if style.backdropColorsHex == original.backdropColorsHex { result.backdropColorsHex = palette.surround }
        return result
    }
}

extension DocumentStyle {
    public func resolved(forDarkAppearance dark: Bool) -> Self { ThemePreset.resolve(self, dark: dark) }

    fileprivate static func mix(_ first: String, _ second: String, fraction: Double) -> String {
        guard let a = UInt32(first.dropFirst(), radix: 16), let b = UInt32(second.dropFirst(), radix: 16) else { return first }
        var output = 0
        for shift in [16, 8, 0] {
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            output = output << 8 | Int((x + (y - x) * fraction).rounded())
        }
        return String(format: "#%06X", output)
    }
}
