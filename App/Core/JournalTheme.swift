/// Stable identifiers are stored locally, independent of the localized names.
enum JournalTheme: String, CaseIterable {
    case pine, ocean, iris, rose, amber, graphite

    // Shared warning / partial-day color on the dark cards.
    static let apricot: UInt32 = 0xFFCE99

    /// sRGB values shared by the SwiftUI views and the contrast tests.
    struct Palette {
        let name: String
        let symbol: String
        let start, end, highlight, detail: UInt32
        let tint, ink, comparison, paper: UInt32
        let nightTint, nightComparison, nightPaper: UInt32
    }

    var palette: Palette {
        switch self {
        case .pine:
            Palette(name: "松林绿", symbol: "tree.fill",
                    start: 0x0E3932, end: 0x1A594A, highlight: 0xC4F0A6, detail: 0xA8D9FF,
                    tint: 0x1F6E52, ink: 0x0F5C42, comparison: 0x5540A3, paper: 0xF7F5ED,
                    nightTint: 0x99E0BD, nightComparison: 0xBBA8FF, nightPaper: 0x0C1311)
        case .ocean:
            Palette(name: "深海蓝", symbol: "water.waves",
                    start: 0x102A50, end: 0x12517B, highlight: 0x8FF1EF, detail: 0xD7C5FF,
                    tint: 0x145F99, ink: 0x114F85, comparison: 0x943D6F, paper: 0xEFF5FA,
                    nightTint: 0x8CCCFF, nightComparison: 0xFFABCF, nightPaper: 0x0B111C)
        case .iris:
            Palette(name: "暮光紫", symbol: "moon.stars.fill",
                    start: 0x2D214F, end: 0x554083, highlight: 0xF3D3FF, detail: 0x94EFE3,
                    tint: 0x6541A5, ink: 0x53338B, comparison: 0x006764, paper: 0xF5F1FB,
                    nightTint: 0xCEB5FF, nightComparison: 0x74E1CF, nightPaper: 0x14101C)
        case .rose:
            Palette(name: "蔷薇粉", symbol: "camera.macro",
                    start: 0x511D38, end: 0x823754, highlight: 0xFFD8E9, detail: 0x9FEDE5,
                    tint: 0xA13562, ink: 0x86284F, comparison: 0x006962, paper: 0xFCF1F4,
                    nightTint: 0xFFB2CC, nightComparison: 0x86E2C6, nightPaper: 0x1B1015)
        case .amber:
            Palette(name: "琥珀棕", symbol: "sun.max.fill",
                    start: 0x45291F, end: 0x744321, highlight: 0xFFF1A8, detail: 0xA3E7F8,
                    tint: 0x915024, ink: 0x773B18, comparison: 0x1F5781, paper: 0xFBF4E8,
                    nightTint: 0xFFC186, nightComparison: 0x89CFFF, nightPaper: 0x19120D)
        case .graphite:
            Palette(name: "石墨灰", symbol: "mountain.2.fill",
                    start: 0x1C212B, end: 0x434B5B, highlight: 0xE8EFFF, detail: 0x8FE8DD,
                    tint: 0x495566, ink: 0x344052, comparison: 0x8A427E, paper: 0xF2F3F5,
                    nightTint: 0xD1DAE9, nightComparison: 0xF9AFDF, nightPaper: 0x101115)
        }
    }
}
