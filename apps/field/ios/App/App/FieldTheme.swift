import SwiftUI

struct FieldPalette {
    let theme: AppearanceMode

    init(theme: AppearanceMode) {
        self.theme = theme
    }

    var colorScheme: ColorScheme { theme.colorScheme }
    var bg: Color { colors.bg }
    var paper: Color { colors.paper }
    var well: Color { colors.well }
    var raised: Color { colors.raised }
    var line: Color { colors.line }
    var ink: Color { colors.ink }
    var muted: Color { colors.muted }
    var subtle: Color { colors.subtle }
    var hero: Color { colors.hero }
    var heroInk: Color { colors.onAccent }
    var heroMuted: Color { colors.heroMuted }
    var primaryBg: Color { colors.accent }
    var primaryInk: Color { colors.onAccent }
    var secondaryBg: Color { colors.well }
    var secondaryInk: Color { colors.accentBright }
    var pillBg: Color { colors.raised }
    var pillInk: Color { colors.accentBright }
    var bannerBg: Color { colors.accentSoft }
    var bannerInk: Color { colors.accentBright }
    var warningBg: Color { colors.warningBg }
    var warningInk: Color { colors.warning }
    var dangerBg: Color { colors.danger }
    var dangerInk: Color { Color(hex: 0xFFF5F2) }
    var accentDot: Color { colors.accentBright }

    var mapParcelStroke: Color { colors.accentBright }
    var mapParcelFill: Color { colors.accentBright.opacity(0.16) }
    var mapBuildingFill: Color { colors.mapBuilding.opacity(0.38) }
    var mapBuildingStroke: Color { colors.mapBuildingStroke }
    var mapDraft: Color { colors.accentBright }
    var mapCheckpoint: Color { colors.warning }
    var mapGPS: Color { colors.blue }
    var mapSelection: Color { colorScheme == .dark ? .white : colors.accent }
    var mapHudBg: Color { colors.bg.opacity(0.90) }
    var mapHudFg: Color { colors.ink }

    func zoneColor(_ kind: ZoneKind) -> Color {
        switch kind {
        case .bed: return colors.mapBed
        case .lawn: return colors.mapLawn
        case .hardscape: return colors.mapHardscape
        case .edge: return colors.mapEdge
        case .tree: return colors.mapTree
        case .spigot: return colors.mapWater
        case .utility: return colors.mapUtility
        case .slope: return colors.mapSlope
        }
    }

    private var colors: Colors {
        switch theme {
        case .dark:
            return Colors(
                bg: 0x151619, paper: 0x1D1F23, well: 0x25282E, raised: 0x2E323A,
                line: 0x3C3F44, ink: 0xEEF1F5, muted: 0xA5AEB9, subtle: 0x6E7785,
                accent: 0x325E4A, accentBright: 0xA6CBB0, onAccent: 0xEEF5F0,
                accentSoft: 0x263B32, hero: 0x325E4A, heroMuted: 0xD6E9DC,
                warningBg: 0x49361D, warning: 0xFFD28A, danger: 0x982B35, blue: 0x4DABF7,
                mapBuilding: 0xABB8B2, mapBuildingStroke: 0xEEF4F0,
                mapBed: 0xC69154, mapLawn: 0x8CCB72, mapHardscape: 0xDDBA7C,
                mapEdge: 0x72D8E8, mapTree: 0x76C890, mapWater: 0x62B8FF,
                mapUtility: 0xFFC071, mapSlope: 0xCE9FEA
            )
        case .light:
            return Colors(
                bg: 0xEDF1F7, paper: 0xFFFFFF, well: 0xF3F6FA, raised: 0xDEE6F1,
                line: 0xB7C3D2, ink: 0x11223D, muted: 0x354866, subtle: 0x4B607A,
                accent: 0x174FC1, accentBright: 0x143F9E, onAccent: 0xFFFFFF,
                accentSoft: 0xE2EAF8, hero: 0x103F9E, heroMuted: 0xDCE7FF,
                warningBg: 0xFFF1D7, warning: 0x804400, danger: 0x982B35, blue: 0x185A89,
                mapBuilding: 0x8B99AA, mapBuildingStroke: 0xF9FBFF,
                mapBed: 0xA55E35, mapLawn: 0x3F8757, mapHardscape: 0xA57B3F,
                mapEdge: 0x0E7B9B, mapTree: 0x2F7D4D, mapWater: 0x1C6FB9,
                mapUtility: 0xB96816, mapSlope: 0x7553A5
            )
        case .blueprint:
            return Colors(
                bg: 0x081529, paper: 0x10223A, well: 0x182F4A, raised: 0x233F5B,
                line: 0x5B7A95, ink: 0xF1F8FF, muted: 0xC5DCEE, subtle: 0xA4C2D9,
                accent: 0x72DBFA, accentBright: 0x8DE5FF, onAccent: 0x09253E,
                accentSoft: 0x193B50, hero: 0x72DBFA, heroMuted: 0x1D4A5C,
                warningBg: 0x3A3421, warning: 0xFFD779, danger: 0xFF7878, blue: 0x72DBFA,
                mapBuilding: 0x89A9C0, mapBuildingStroke: 0xE8F8FF,
                mapBed: 0xE6A96B, mapLawn: 0x61D6A0, mapHardscape: 0xB7D3DE,
                mapEdge: 0x6FE8FF, mapTree: 0x67D4A3, mapWater: 0x56B9FF,
                mapUtility: 0xFFD36A, mapSlope: 0xBBA3FF
            )
        case .terracotta:
            return Colors(
                bg: 0xF4EADC, paper: 0xFFFBF3, well: 0xF5EADE, raised: 0xEAD8C7,
                line: 0xC8AD98, ink: 0x35251F, muted: 0x584237, subtle: 0x695043,
                accent: 0x973F27, accentBright: 0x84351F, onAccent: 0xFFFAF2,
                accentSoft: 0xF0D9CC, hero: 0x78311E, heroMuted: 0xF9E4D7,
                warningBg: 0xFDE6C2, warning: 0x804400, danger: 0x982B35, blue: 0x185A89,
                mapBuilding: 0x88766A, mapBuildingStroke: 0xFFF9EF,
                mapBed: 0xA64E31, mapLawn: 0x5E7C42, mapHardscape: 0xB58B5B,
                mapEdge: 0x347A87, mapTree: 0x4D713D, mapWater: 0x397CA2,
                mapUtility: 0xB36D20, mapSlope: 0x815D83
            )
        case .dusk:
            return Colors(
                bg: 0x1A1225, paper: 0x291D37, well: 0x342542, raised: 0x493554,
                line: 0x795E83, ink: 0xFFF4FF, muted: 0xE2CDE8, subtle: 0xCDB4D4,
                accent: 0xEDABDF, accentBright: 0xF8BCE9, onAccent: 0x36152F,
                accentSoft: 0x49304C, hero: 0xEDABDF, heroMuted: 0x5D3454,
                warningBg: 0x4A3327, warning: 0xFFD39A, danger: 0xFF8585, blue: 0x8DCBFF,
                mapBuilding: 0xB69EBD, mapBuildingStroke: 0xFFF0FC,
                mapBed: 0xD88A7D, mapLawn: 0x85C99B, mapHardscape: 0xD4B18B,
                mapEdge: 0x91DDEB, mapTree: 0x8BD5A3, mapWater: 0x84BFFF,
                mapUtility: 0xF4C37A, mapSlope: 0xDAB5FF
            )
        case .signal:
            return Colors(
                bg: 0x080808, paper: 0x121212, well: 0x1D1D1D, raised: 0x303030,
                line: 0x838383, ink: 0xFFFFFF, muted: 0xF4F4F4, subtle: 0xDEDEDE,
                accent: 0xFFE24A, accentBright: 0xFFEA70, onAccent: 0x101010,
                accentSoft: 0x38351D, hero: 0xFFE24A, heroMuted: 0x3B3408,
                warningBg: 0x453A00, warning: 0xFFF09B, danger: 0xFF5F5F, blue: 0x61D8FF,
                mapBuilding: 0xBDBDBD, mapBuildingStroke: 0xFFFFFF,
                mapBed: 0xFF9A4A, mapLawn: 0x66FF99, mapHardscape: 0xFFD36A,
                mapEdge: 0x6FE8FF, mapTree: 0x6AFF91, mapWater: 0x61D8FF,
                mapUtility: 0xFFE24A, mapSlope: 0xE79BFF
            )
        }
    }
}

private struct Colors {
    let bg: Color
    let paper: Color
    let well: Color
    let raised: Color
    let line: Color
    let ink: Color
    let muted: Color
    let subtle: Color
    let accent: Color
    let accentBright: Color
    let onAccent: Color
    let accentSoft: Color
    let hero: Color
    let heroMuted: Color
    let warningBg: Color
    let warning: Color
    let danger: Color
    let blue: Color
    let mapBuilding: Color
    let mapBuildingStroke: Color
    let mapBed: Color
    let mapLawn: Color
    let mapHardscape: Color
    let mapEdge: Color
    let mapTree: Color
    let mapWater: Color
    let mapUtility: Color
    let mapSlope: Color

    init(
        bg: UInt32, paper: UInt32, well: UInt32, raised: UInt32, line: UInt32,
        ink: UInt32, muted: UInt32, subtle: UInt32, accent: UInt32, accentBright: UInt32,
        onAccent: UInt32, accentSoft: UInt32, hero: UInt32, heroMuted: UInt32,
        warningBg: UInt32, warning: UInt32, danger: UInt32, blue: UInt32,
        mapBuilding: UInt32, mapBuildingStroke: UInt32, mapBed: UInt32, mapLawn: UInt32,
        mapHardscape: UInt32, mapEdge: UInt32, mapTree: UInt32, mapWater: UInt32,
        mapUtility: UInt32, mapSlope: UInt32
    ) {
        self.bg = Color(hex: bg)
        self.paper = Color(hex: paper)
        self.well = Color(hex: well)
        self.raised = Color(hex: raised)
        self.line = Color(hex: line)
        self.ink = Color(hex: ink)
        self.muted = Color(hex: muted)
        self.subtle = Color(hex: subtle)
        self.accent = Color(hex: accent)
        self.accentBright = Color(hex: accentBright)
        self.onAccent = Color(hex: onAccent)
        self.accentSoft = Color(hex: accentSoft)
        self.hero = Color(hex: hero)
        self.heroMuted = Color(hex: heroMuted)
        self.warningBg = Color(hex: warningBg)
        self.warning = Color(hex: warning)
        self.danger = Color(hex: danger)
        self.blue = Color(hex: blue)
        self.mapBuilding = Color(hex: mapBuilding)
        self.mapBuildingStroke = Color(hex: mapBuildingStroke)
        self.mapBed = Color(hex: mapBed)
        self.mapLawn = Color(hex: mapLawn)
        self.mapHardscape = Color(hex: mapHardscape)
        self.mapEdge = Color(hex: mapEdge)
        self.mapTree = Color(hex: mapTree)
        self.mapWater = Color(hex: mapWater)
        self.mapUtility = Color(hex: mapUtility)
        self.mapSlope = Color(hex: mapSlope)
    }
}
