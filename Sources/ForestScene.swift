import SwiftUI
import AppKit

// MARK: - §3 The weekly forest, as Stardew scenes
//
// Research first, then the grammar it gave us (Stardew's own art direction):
//
//   • Season is a PALETTE SWAP, not new geometry. The same tiles sit in the
//     same places; only the plate they sample changes. So one scene layout
//     serves all four seasons and the season decides the colours.
//   • Outlines are a dark version of the sprite's OWN colour, never black —
//     black makes sprites read as stickers.
//   • Snow is not white. It reflects its surroundings: a highlight on exposed
//     tops, a cool blue-grey in drifts and shadow, and a warm amber tint near
//     any light. Three values, minimum.
//   • Depth is layered and desaturates with distance: sky, a muted far tree
//     line, then ground and scenery.
//   • One light, top-left, for everything, so the whole scene reads as lit by
//     the same sun.
//   • Hue-shift the shades — greens go bluer in shadow, not merely darker.
//
// Each column is a 22×28 pixel scene at integer scale: sky, far tree line,
// ground, a little scenery, and the day's hero tree composited on top. It is
// generated once per (season, day, scale) and cached, because the forest is
// opened occasionally and must not redraw on a timer.

enum ForestSeason: String, CaseIterable {
    case spring, summer, fall, winter

    /// Northern-hemisphere months, which is what the user's calendar is.
    static func of(_ date: Date) -> ForestSeason {
        switch Calendar.current.component(.month, from: date) {
        case 3...5:  return .spring
        case 6...8:  return .summer
        case 9...11: return .fall
        default:     return .winter
        }
    }

    /// Winter is the committed one right now: pale blue and white with warm
    /// amber light, the most aggressive palette shift of the four.
    var label: String { rawValue.capitalized }
}

/// One season's plate. Every scene colour lives here so a season is a single
/// edit, and so no view ever hard-codes a hue.
struct ForestPalette {
    let skyTop: NSColor
    let skyMid: NSColor
    let skyLow: NSColor
    let farTree: NSColor      // desaturated, atmospheric perspective
    let farTreeHi: NSColor
    let groundTop: NSColor    // the lit surface
    let groundMid: NSColor
    let groundShade: NSColor  // cool, in drifts
    let groundWarm: NSColor   // amber where a light falls
    let bush: NSColor
    let bushShade: NSColor
    let bushSnow: NSColor
    let bushFruit: NSColor    // the bush's berry. Its own field, not `touch`:
                              // it sits inside the bush body, so it must clear
                              // the bush and bush shade it grows in, per season.
    let grass: NSColor        // blades pushing through; muted in winter
    let accent: NSColor       // the season's vivid ground spot — spare slot;
                              // §4 moved the weather pixel to `touch` below
    /// §4: the seasonal weather pixel — petals, fireflies, falling leaves.
    /// Its own field rather than `accent`, because it does a different job:
    /// `accent` has to read against the GROUND, this has to read against
    /// whatever the season's air is. Measured, spring's blossom pink sits
    /// 0.031 luminance from its own sky — invisible — so the petals are a
    /// deep rose instead. The four values are chosen per band each season's
    /// weather actually crosses, and SelfTest pins that.
    let touch: NSColor

    static func forSeason(_ s: ForestSeason) -> ForestPalette {
        switch s {
        case .winter:
            // Pale blue-white sky, snow in three values, amber window light.
            return ForestPalette(
                skyTop: PixelSprite.hex(0x0A1A3A),
                skyMid: PixelSprite.hex(0x1A2A4A),
                skyLow: PixelSprite.hex(0xC8D8E8),
                farTree: PixelSprite.hex(0x2A1A0A),
                farTreeHi: PixelSprite.hex(0x3D2B1A),
                groundTop: PixelSprite.hex(0xE8F0F8),
                groundMid: PixelSprite.hex(0xD8E4F0),
                groundShade: PixelSprite.hex(0xC8D8E8),
                groundWarm: PixelSprite.hex(0xFFB347),
                bush: PixelSprite.hex(0x3D5A4A),
                bushShade: PixelSprite.hex(0x2A4034),
                bushSnow: PixelSprite.hex(0xFFFFFF),
                bushFruit: PixelSprite.hex(0xFF8080),
                grass: PixelSprite.hex(0x3D5A4A),
                accent: PixelSprite.hex(0xCC0000),
                // Winter's own weather is the snow already drawn above, so
                // this is the flake white — present for completeness, never
                // stamped, because winter has no second touch.
                touch: PixelSprite.hex(0xFFFFFF))

        case .spring:
            // Pastel green and blossom pink, cool morning light.
            return ForestPalette(
                skyTop: PixelSprite.hex(0x7EB8E8),
                skyMid: PixelSprite.hex(0xA8D4F0),
                skyLow: PixelSprite.hex(0xE8F4FF),
                farTree: PixelSprite.hex(0x4A7A5A),
                farTreeHi: PixelSprite.hex(0x5D9468),
                groundTop: PixelSprite.hex(0x7EC850),
                groundMid: PixelSprite.hex(0x5AA832),
                groundShade: PixelSprite.hex(0x3D8C1E),
                groundWarm: PixelSprite.hex(0xC8E8A0),
                bush: PixelSprite.hex(0x5AA832),
                bushShade: PixelSprite.hex(0x3D8C1E),
                bushSnow: PixelSprite.hex(0xFFB3C1),
                bushFruit: PixelSprite.hex(0xFFD6E7),
                grass: PixelSprite.hex(0x3D8C1E),
                accent: PixelSprite.hex(0xFF91A4),
                // Measured: the blossom pink above is 0.031 luminance from
                // this season's own sky, so petals in `accent` would be
                // invisible. A deep rose reads as a petal in shadow and
                // clears every band of the sky ramp by 0.30 or more.
                touch: PixelSprite.hex(0xA83A62))

        case .summer:
            // Deep saturated green and golden sun — the most vivid plate.
            return ForestPalette(
                skyTop: PixelSprite.hex(0x2E7ACC),
                skyMid: PixelSprite.hex(0x5CA8E8),
                skyLow: PixelSprite.hex(0xFFD98A),
                farTree: PixelSprite.hex(0x1E6B1E),
                farTreeHi: PixelSprite.hex(0x2D8A2D),
                groundTop: PixelSprite.hex(0x6BBF3A),
                groundMid: PixelSprite.hex(0x4A9E28),
                groundShade: PixelSprite.hex(0x2D8A2D),
                groundWarm: PixelSprite.hex(0xFFD700),
                bush: PixelSprite.hex(0x3A8A22),
                bushShade: PixelSprite.hex(0x1E6B1E),
                bushSnow: PixelSprite.hex(0xBFE86A),
                bushFruit: PixelSprite.hex(0xFFB347),
                grass: PixelSprite.hex(0x1E6B1E),
                accent: PixelSprite.hex(0xFF8C42),
                // Fireflies are placed over the GRASS, not the sky — summer's
                // low sky is a warm dusk gold, and a warm speck on a warm
                // field reads as nothing at all. Against the ground band a
                // pale yellow clears by 0.31 and over the bush by 0.51.
                touch: PixelSprite.hex(0xFFF07A))

        case .fall:
            // Rust, amber and burgundy against a cooling evening sky.
            return ForestPalette(
                skyTop: PixelSprite.hex(0x1A1A4E),
                skyMid: PixelSprite.hex(0x2E4A6A),
                skyLow: PixelSprite.hex(0xE8A860),
                farTree: PixelSprite.hex(0x5A3A1E),
                farTreeHi: PixelSprite.hex(0x7A4E28),
                groundTop: PixelSprite.hex(0xC87830),
                groundMid: PixelSprite.hex(0xA85A20),
                groundShade: PixelSprite.hex(0x884418),
                groundWarm: PixelSprite.hex(0xFF8800),
                bush: PixelSprite.hex(0xAA3300),
                bushShade: PixelSprite.hex(0x882200),
                bushSnow: PixelSprite.hex(0xFF8800),
                bushFruit: PixelSprite.hex(0xFF8080),
                grass: PixelSprite.hex(0x884418),
                accent: PixelSprite.hex(0xFFD700),
                // Leaves fall against the DARK upper sky, where gold clears by
                // 0.52 and 0.67. Down near the horizon the sky turns the same
                // amber the leaves are, so the low band is left empty on
                // purpose — that is a placement decision, not an oversight.
                touch: PixelSprite.hex(0xFFD700))
        }
    }
}

// MARK: - The scene builder

enum ForestScene {
    static let width = 22
    static let height = 28
    /// Where the ground plane starts. The hero tree is bottom-aligned to it.
    static let horizon = 16

    private static var cache: [String: NSImage] = [:]


    /// The scene's character grid before it is coloured — sky, far tree
    /// line, ground, scenery, weather and, since §3c, ambient life. Hoisted
    /// out of `backdrop` so the selftest can assert on the REAL builder,
    /// not a copy of it.
    static func rows(season: ForestSeason, day: Int, drift: Int) -> [String] {
        let d = ((drift % 4) + 4) % 4
        let p = ForestPalette.forSeason(season)
        var rows = [String](repeating: String(repeating: ".", count: width), count: height)

        // 1. Sky — three values, dithered between them so the bands do not
        //    read as stripes.
        for y in 0..<horizon {
            let t = CGFloat(y) / CGFloat(horizon - 1)
            let base: Character = t < 0.45 ? "A" : (t < 0.8 ? "B" : "C")
            for x in 0..<width {
                rows[y] = replace(rows[y], at: x, with: dither(base: base, x: x, y: y, p: p))
            }
        }

        // 1b. Winter: snow drifting across the sky. §6 names it explicitly —
        //     "drifting snow in winter" — and it is the one piece of ambient
        //     motion the scene itself carries, as opposed to the trees swaying.
        //
        //     The flakes live in the top seven rows: that is the darkest part
        //     of the winter sky, because below it the plate lightens towards
        //     the horizon and a white flake stops reading as snow. Positions
        //     come from small multipliers rather than a stride, because a
        //     stride lines the flakes up into a band and a band reads as a
        //     stripe, not as weather. Two of them move at twice the rate of
        //     the rest so the sky has depth instead of sliding as one sheet.
        //
        //     Cost: the plate is cached per drift phase, so a moving sky is a
        //     dictionary hit, not a redraw — four phases exist in total for
        //     the whole forest, shared by every winter column.
        if season == .winter {
            for i in 0..<8 {
                let fy = 1 + (i * 3 + day * 2) % 7
                let base = (i * 9 + day * 7) % width
                let fx = (base + d * (1 + i % 2) + width * 4) % width
                rows[fy] = replace(rows[fy], at: fx, with: "N")
            }
        }

        // 2. Far tree line — two muted silhouettes along the horizon, snow
        //    sitting on their tops in winter. Stamped from ONE tree grid so
        //    each mass is a single connected shape.
        stamp(&rows, farTree, atX: 0, y: horizon - 5)
        stamp(&rows, farTree, atX: 11, y: horizon - 4)

        // 3. Ground — three values of snow (or soil), plus a warm patch where
        //    the light lands.
        for y in horizon..<height {
            let depth = y - horizon
            for x in 0..<width {
                let c = groundChar(x: x, y: y, depth: depth, season: season)
                rows[y] = replace(rows[y], at: x, with: c)
            }
        }

        // 4. Scenery — a bush, a tuft and a stone, scattered by day.
        let off = day % 4
        stamp(&rows, bush, atX: 1 + off % 3, y: horizon + 2)
        stamp(&rows, tuft, atX: 8 + off, y: horizon + 6)
        stamp(&rows, stone, atX: 15 - off % 3, y: horizon + 8)
        // 5. §4: the seasonal touch. Winter's weather is the snow above; the
        //    other three get their own, because a forest that only changes
        //    COLOUR with the season reads as a recolour rather than as a year.
        //
        //    One character, `R`, one meaning: the season's weather pixel,
        //    coloured by `touch` — deep rose in spring, pale gold over the
        //    summer grass, amber against autumn's dark upper sky. Base
        //    spacing is stride 9, coprime with the 22-column width, so the
        //    particles land in distinct columns; a stride sharing a factor
        //    with the width — 11 did — collapses them into two, and the
        //    small drift multipliers keep a band from reading as a stripe.
        //
        //    Stamped last so nothing paints over it: these are in the air
        //    between the scene and the eye.
        if season != .winter {
            // WHERE each season's touch lands is a contrast decision, not a
            // decoration one, and it was measured rather than guessed:
            //   · petals and leaves fall through the air column, but autumn's
            //     is only the UPPER sky — down near the horizon it turns the
            //     same amber the leaves are, so the low band is left empty.
            //   · summer's fireflies sit over the GRASS, below the horizon.
            //     Summer's low sky is a warm dusk gold and a warm speck on a
            //     warm field reads as nothing; over the ground it clears.
            //     Fireflies belong down there anyway.
            let n = season == .summer ? 5 : 7
            for i in 0..<n {
                let fy: Int
                switch season {
                case .summer:
                    fy = horizon + (i * 2 + day) % 6          // 16…21, over grass
                case .fall:
                    fy = 2 + (i * 3 + day * 2) % 8            // 2…9, dark sky
                default:                                       // spring
                    fy = 2 + (i * 3 + day * 2) % (horizon - 4) // 2…13, whole air
                }
                let base = (i * 9 + day * 5) % width
                let fx = (base + d * (1 + i % 3) + width * 4) % width
                rows[fy] = replace(rows[fy], at: fx, with: "R")
            }
        }

        // 6. §3c ambient life — birds and butterflies, stamped into the same
        //    cached grid on the same drift phase as the weather: no new timer,
        //    no new redraw, a handful of characters per phase. Winter gets
        //    none; the snow is winter's ambient life.
        let flap = d % 2 == 0
        switch season {
        case .spring:
            // Gulls in the top two rows — the petal band starts at row 2, so
            // a bird never crosses a petal. The tree line's green clears the
            // pale sky top by 0.27 and the dithered sky mid by 0.38.
            for i in 0..<2 {
                let x = (i * 9 + day * 5 + d * 2) % (width - 2)
                stamp(&rows, flap ? birdUp : birdDown, atX: x, y: (i + d) % 2)
            }
            // Butterflies low over the lit ground, right above the bush — the
            // bush starts at row 18, so a moth at row 16 owns rows 16-17,
            // pure ground-top, and the petal rose clears it by 0.27.
            for i in 0..<2 {
                let x = (i * 7 + day * 3 + d) % (width - 2)
                stamp(&rows, flap ? mothOpen : mothClosed, atX: x, y: horizon)
            }
        case .summer:
            // Butterflies high in the dusk sky. Fireflies own rows 16-21 and
            // the tree line rows 11+, so the top rows are theirs alone; a
            // moth at row 1 owns rows 0-2, all sky, and the firefly gold
            // clears the sky top by 0.48 and the dithered mid by 0.31.
            for i in 0..<2 {
                let x = (i * 7 + day * 3 + d) % (width - 2)
                stamp(&rows, flap ? mothOpen : mothClosed, atX: x, y: (i + d) % 2)
            }
        case .fall:
            // Birds crossing the indigo above the leaf band — the cap's
            // maple orange clears the sky top by 0.49 and the dithered sky
            // mid by 0.34, and at rows 0-1 it never meets the leaf gold it
            // would otherwise blur against.
            for i in 0..<2 {
                let x = (i * 9 + day * 5 + d * 2) % (width - 2)
                stamp(&rows, flap ? birdUpFall : birdDownFall, atX: x, y: (i + d) % 2)
            }
        case .winter:
            break
        }

        return rows
    }

    /// The backdrop for one day: sky, far tree line, ground and scenery.
    ///
    /// `day` varies the scenery placement so seven columns do not read as the
    /// same picture seven times — the layout is fixed (that is the Stardew
    /// rule: same tiles, same places) but the scatter is not.
    static func backdrop(season: ForestSeason, day: Int, scale: Int, drift: Int = 0) -> NSImage {
        // §4: every season now carries a little weather, so every season drifts.
        // The phase is still folded into the cache key, which is what keeps the
        // cost bounded: four phases per season per day, shared by all seven
        // columns because they all read the same beat. A moving sky is a
        // dictionary hit after the first four renders, not a redraw.
        let d = ((drift % 4) + 4) % 4
        let key = "scene|\(season.rawValue)|\(day)|\(scale)|\(d)"
        if let hit = cache[key] { return hit }

        let grid = rows(season: season, day: day, drift: d)
        let p = ForestPalette.forSeason(season)
        let img = PixelSprite.image(grid: grid, palette: scenePalette(p),
                                    scale: scale, key: key)
        cache[key] = img
        return img
    }

    // MARK: The character map
    //
    // One character, one meaning. Scenery used to borrow the ground's
    // letters and the two collided; a duplicated dictionary key is worse
    // than a wrong colour because it is undefined which one wins.
    //
    // Hoisted out of `backdrop` so the ground strip is coloured from the
    // *same* fields — a second ground vocabulary drifts out of sync the
    // first time a season colour changes.

    static func scenePalette(_ p: ForestPalette) -> [Character: NSColor] {
        [
            "A": p.skyTop, "B": p.skyMid, "C": p.skyLow,       // sky, three values
            "L": p.farTree, "l": p.farTreeHi,                   // far tree line
            "T": p.groundTop,                                   // lit ground
            "D": p.groundShade, "d": p.groundShade,             // cool drifts
            "W": p.groundWarm,                                  // amber, off-scene light
            "N": p.bushSnow,                                    // snow / blossom highlight
            "V": p.bush, "v": p.bushShade,                      // bush
            "F": p.bushFruit,                                    // the bush's berry
            "G": p.grass, "g": p.grass,                          // grass tuft
            "M": p.groundMid, "m": p.groundShade,               // stone
            "R": p.touch,                                       // the season's weather
            // §3c ambient life: the gulls wear the tree line's letter, the
            // fall birds the cap's, the moths the weather's — one character
            // per season's colour, so the map never needs a season switch.
            "K": p.farTree,
            "J": p.bushSnow,
            "Y": p.touch,
        ]
    }

    // MARK: Ground

    /// Which of the three ground values a pixel gets: lit surface on top,
    /// cool shade in the drifts, warm amber where the light falls.
    private static func groundChar(x: Int, y: Int, depth: Int, season: ForestSeason) -> Character {
        // The lit top edge of the ground plane.
        if depth == 0 { return "T" }
        // Light from off-scene, low-left: dithered to a third so it reads as
        // a glow on the snow, not as a wedge lying on it.
        if depth > 3, x < 7, (x * 2 + depth) % 6 < 2 { return "W" }
        // Cool shadow in the lower drifts, dithered so it is not a hard band.
        if depth > 5 { return ((x + y) % 3 == 0) ? "d" : "D" }
        if depth > 2 { return ((x + y) % 4 == 0) ? "d" : "T" }
        return "T"
    }

    /// Deterministic dither between two sky values — stable across renders,
    /// so the sky never shimmers between redraws.
    private static func dither(base: Character, x: Int, y: Int, p: ForestPalette) -> Character {
        let h = (x * 7 + y * 13) % 11
        switch base {
        case "A": return h < 2 ? "B" : "A"
        case "B": return h < 3 ? "C" : (h > 9 ? "A" : "B")
        default:  return h < 2 ? "B" : "C"
        }
    }

    // MARK: Grid helpers

    private static func replace(_ row: String, at i: Int, with c: Character) -> String {
        guard i >= 0, i < row.count else { return row }
        let idx = row.index(row.startIndex, offsetBy: i)
        return row.replacingCharacters(in: idx...idx, with: String(c))
    }

    /// Writes a sprite grid into the scene rows. `.` is transparent, so the
    /// sky and ground show through.
    private static func stamp(_ rows: inout [String], _ grid: [String], atX x0: Int, y y0: Int) {
        for (dy, line) in grid.enumerated() {
            let y = y0 + dy
            guard y >= 0, y < rows.count else { continue }
            for (dx, ch) in line.enumerated() {
                guard ch != ".", ch != " " else { continue }
                let x = x0 + dx
                guard x >= 0, x < width else { continue }
                rows[y] = replace(rows[y], at: x, with: ch)
            }
        }
    }

    // MARK: §5 — Ambient life for the detail window's sky box

    /// §5: the birds over the detail window's tree — gulls in spring and
    /// summer, fall birds in autumn, none in winter (the snow is winter's
    /// ambient life, the same rule the forest scene plays by). The same
    /// motif grids and the same palette as the scene, at the tree's scale.
    /// Deterministic per season and day: the same day wears the same sky.
    static func ambientBirds(season: ForestSeason, day: Int) -> [(x: Int, y: Int, flap: Bool)] {
        guard season != .winter else { return [] }
        var seed = UInt64(day &+ 1) &* 2654435761 &+ seasonSalt(season)
        func next() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 33
        }
        let n = 1 + Int(next() % 2)   // one or two birds
        var out: [(x: Int, y: Int, flap: Bool)] = []
        for _ in 0..<n {
            // Top of the 14-row box only — clear of where the crown reaches.
            out.append((x: Int(next() % 18), y: Int(next() % 5), flap: next() % 2 == 0))
        }
        return out
    }

    /// §5: the season's weather over the tree — petals, fireflies, leaves,
    /// snow. The scene's own "R" character, so the season's palette colours
    /// it; four to six motes, deterministic per season and day.
    static func ambientWeather(season: ForestSeason, day: Int) -> [(x: Int, y: Int)] {
        var seed = UInt64(day &+ 17) &* 2654435761 &+ seasonSalt(season)
        func next() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 33
        }
        let n = 4 + Int(next() % 3)
        var out: [(x: Int, y: Int)] = []
        for _ in 0..<n {
            out.append((x: Int(next() % 23), y: Int(next() % 13)))
        }
        return out
    }

    private static func seasonSalt(_ season: ForestSeason) -> UInt64 {
        switch season {
        case .spring: return 101
        case .summer: return 202
        case .fall:   return 303
        case .winter: return 404
        }
    }

    /// §5: the overlay plate — a 24×14 sky box at the tree's own scale,
    /// birds and weather stamped in, everything else clear so the window's
    /// gradient shows through. Cached like every other scene image.
    static func ambientOverlay(season: ForestSeason, day: Int, scale: Int) -> NSImage {
        let key = "ambient|\(season.rawValue)|\(day)|\(scale)"
        if let hit = cache[key] { return hit }
        var rows = [String](repeating: String(repeating: " ", count: 24), count: 14)
        let pal = scenePalette(ForestPalette.forSeason(season))
        for b in ambientBirds(season: season, day: day) {
            let grid: [String]
            if season == .fall {
                grid = b.flap ? birdUpFall : birdDownFall
            } else {
                grid = b.flap ? birdUp : birdDown
            }
            stamp(&rows, grid, atX: b.x, y: b.y)
        }
        for w in ambientWeather(season: season, day: day) {
            var chars = Array(rows[w.y])
            if w.x < chars.count {
                chars[w.x] = "R"
                rows[w.y] = String(chars)
            }
        }
        let img = PixelSprite.image(grid: rows, palette: pal, scale: scale, key: key)
        cache[key] = img
        return img
    }


    // MARK: Scenery grids
    //
    // Small, round-cornered, and outlined in a dark version of their own
    // colour rather than black.

    /// One far tree: a rounded mass with snow on top. Stamped twice to make
    /// the tree line, at different heights, so the two do not mirror.
    private static let farTree: [String] = [
        "...N...",
        "..NNN..",
        ".NLLLN.",
        "NLLlLLN",
        "...l...",
    ]

    /// A snow-capped bush. `F` is the one vivid pixel — a berry set inside
    /// the body, never on the silhouette edge, so it is read against the
    /// bush it grows on and not against the ground or the snow cap.
    private static let bush: [String] = [
        "..NNN..",
        ".VNNNV.",
        "VFvVVVv",
        ".VvFvV.",
        "..vv...",
    ]

    /// A grass tuft pushing through the snow — one connected clump, not loose
    /// pixels, so it reads as a shape at 2x.
    private static let tuft: [String] = [
        "..N..",
        ".NGN.",
        "NGGGN",
        ".ggg.",
    ]

    /// A half-buried stone.
    private static let stone: [String] = [
        ".MMM.",
        "MMmMM",
        ".mmm.",
    ]
    // §3c: ambient life — the smallest possible sprites. A bird is a single
    // row that spreads its wings on the up-beat and folds them on the
    // down-beat; a moth is two wing pairs that close to a single body. Three
    // by one (two for the moth): a whole flock costs fewer pixels than the
    // hero tree's shadow — and stays inside the row band it was measured
    // against, which a two-row bird would spill out of.
    private static let birdUp: [String] = [
        "K.K",
    ]
    private static let birdDown: [String] = [
        ".K.",
    ]
    private static let birdUpFall: [String] = [
        "J.J",
    ]
    private static let birdDownFall: [String] = [
        ".J.",
    ]
    private static let mothOpen: [String] = [
        "Y.Y",
        "Y.Y",
    ]
    private static let mothClosed: [String] = [
        ".Y.",
        ".Y.",
    ]

    /// The day's tree, with snow capping every upward-facing surface — which
    /// is what "snow on the ground AND the trees" asks for, and what makes a
    /// summer-green canopy sit in a winter scene without looking pasted in.
    ///
    /// The rule is one pixel per column: the topmost opaque cell of each
    /// column becomes snow. That caps the canopy without needing to know the
    /// species' silhouette, and leaves the trunk and underside untouched.
    static func heroTree(_ species: TreeSpecies, stage: Int, scale: Int,
                         snowy: Bool, sway: Int = 0, minutes: Double = 0) -> NSImage {
        let s = TreeLadder.clamp(stage)
        // The ladder's grown grid, not the bare backbone — the forest tree and
        // the panel tree must be the same tree, flourish included.
        let grid = TreeLadder.grid(for: species, stage: s, minutes: minutes)
        let fl = TreeLadder.flourish(forMinutes: minutes)
        guard snowy else {
            return species.image(stage: s, scale: scale, sway: sway, minutes: minutes)
        }

        // Sway and flourish both change the pixels, so both belong in the key —
        // otherwise a swaying winter tree keeps serving the first frame it ever
        // drew, and the sway silently stops working in winter only.
        let key = "snow|\(species.rawValue)|\(s)|\(scale)|\(sway)|\(fl)"
        if let hit = cache[key] { return hit }

        // Two passes, so the cap is two pixels deep. One pixel per column is
        // correct arithmetic and invisible at 2x — it reads as a highlight,
        // not as snow lying on the branch.
        var rows = grid
        let w = grid.map(\.count).max() ?? 0
        for _ in 0..<2 {
            for x in 0..<w {
                // Topmost opaque cell in this column that is not already snow.
                for (y, row) in rows.enumerated() where x < row.count {
                    let ch = row[row.index(row.startIndex, offsetBy: x)]
                    guard ch != ".", ch != " ", ch != "N" else { continue }
                    var r = Array(row)
                    r[x] = "N"
                    rows[y] = String(r)
                    break
                }
            }
        }

        let pal = species.palette.merging(["N": ForestPalette.forSeason(.winter).bushSnow]) { _, new in new }
        let img = PixelSprite.image(grid: rows, palette: pal, scale: scale,
                                    sway: sway, key: key)
        return img
    }

    // MARK: Ground strip — the standalone showcase

    /// The ground a standalone tree stands on: the backdrop's own depth bands
    /// at the backdrop's own scale.
    ///
    /// Sized against the *frame*, not the sprite. 24 columns at scale 4 is
    /// 96 px, exactly the width of TreeDetail's tree frame, and 4 rows is
    /// 16 px under the tallest ladder rung (oak4, 20 rows = 80 px), which is
    /// the whole 96 px frame with nothing to spare.
    static let stripWidth = 24
    static let stripRows = 4

    /// The strip before its tufts, so the selftest can measure every tuft
    /// pixel against the exact colour it replaces rather than against a
    /// generic accent.
    static func groundBase(season: ForestSeason) -> [String] {
        let depths = [0, 3, 5, 6]
        return (0..<depths.count).map { y in
            String((0..<stripWidth).map { x in
                groundChar(x: x, y: y, depth: depths[y], season: season)
            })
        }
    }

    /// Four rows of seasonal ground, tufts on the lit surface row.
    ///
    /// Tuft columns 2/10/18 were measured, not eyeballed: they keep all three
    /// 5-wide tufts whole inside 24 columns, and they hold their worst season
    /// at 11 of 36 pixels clearing the ground by 0.25. The neighbouring
    /// 1/9/17 wins winter alone (22 of 36 against 21) and then collapses to
    /// 2 of 36 in spring and fall, so 2/10/18 is the placement (see §3d).
    static let groundRows: [String] = [
            "TTTTNTTTTTTTNTTTTTTTNTTT",
            "TTTNGNTdTTTNGNTdTTTNGNTd",
            "TWNGGGNTTTNGGGNTTTNGGGNT",
            "WDDgggWDDdDgggDdDDdgggDD",
    ]

    /// The ground strip as an image, cached like every other scene.
    ///
    /// No `day` in the key on purpose: the strip is the fixed layout, the
    /// Stardew rule of same tiles in same places. Four seasons times one
    /// scale is four cached images, and a redraw is a dictionary hit.
    static func groundStrip(season: ForestSeason, scale: Int) -> NSImage {
        let key = "strip|\(season.rawValue)|\(scale)"
        if let hit = cache[key] { return hit }
        let img = PixelSprite.image(grid: groundRows,
                                    palette: scenePalette(ForestPalette.forSeason(season)),
                                    scale: scale, key: key)
        cache[key] = img
        return img
    }
}

// MARK: - The view

/// One day's forest scene: the backdrop, the hero tree standing in it, and
/// the day's letter and date beneath.
struct ForestSceneView: View {
    let backdrop: NSImage
    let hero: NSImage?
    let season: ForestSeason
    let letter: String
    let dayNumber: Int
    let isToday: Bool
    let help: String
    /// §5: clicking the column opens that tree's detail window. Optional so
    /// the preview and the QA harness can build a scene without one.
    var onSelect: (() -> Void)? = nil
    /// §6: the stage the hero sprite represents. Changing it pops the tree.
    /// The sway changes the image without changing this, so idle motion never
    /// triggers a pop — the two kinds of movement stay separate.
    var popStage: Int = 0

    /// §3b: renders the hero at a given sway offset, so a hovered tree can
    /// rustle without this view owning any sprite knowledge. Nil when there
    /// is no tree, or when the caller has no rustle to give.
    var heroAt: ((Int) -> NSImage?)? = nil

    /// §3b: one shared hover clock, running only while a column is under the
    /// pointer. Seven columns and at most one pointer means at most one
    /// timer, and none at all when the pointer is anywhere else.
    @ObservedObject private var rustle = RustlePulse.shared
    @State private var hovering = false

    /// The frame to draw: the ambient sway normally, a rustle frame while
    /// hovered. Falls back to the plain hero when the caller passed no rustle
    /// closure, so a preview or the QA harness still draws a tree.
    private var shownHero: NSImage? {
        guard let hero else { return nil }
        guard hovering, let heroAt else { return hero }
        let n = Motion.rustleFrames.count
        guard n > 0 else { return hero }
        return heroAt(Motion.rustleFrames[rustle.frame % n]) ?? hero
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(letter)
                .font(Theme.body(9, .bold))
                .foregroundStyle(isToday ? Theme.leaf : Theme.creamDim)

            ZStack(alignment: .bottom) {
                // The scene itself. Fixed pixel size, integer scale, no
                // interpolation — it stays chunky at any panel width.
                SpriteView(image: backdrop)
                    .frame(width: 44, height: 56)

                if let shownHero {
                    // The tree stands ON the ground plane, not on the bottom
                    // edge of the column. SpriteView already nearest-neighbours.
                    SpriteView(image: shownHero)
                        .offset(y: -12)
                        // §6: grow/pop on a stage change. Keyed on the stage,
                        // not the image, so the per-beat sway never pops.
                        .growthPop(stage: popStage)
                }
            }
            .frame(height: 56, alignment: .bottom)
            .help(help)

            Text("\(dayNumber)")
                .font(Theme.body(8))
                .foregroundStyle(Theme.creamFaint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .background(
            isToday ? Theme.leaf.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: Theme.radiusChip)
        )
        .contentShape(Rectangle())
        .onTapGesture { onSelect?() }
        // §3b: the leaves rustle under the pointer. The clock starts on enter
        // and stops on exit, so an unhovered forest costs exactly nothing —
        // and onDisappear stops it too, in case the panel closes while the
        // pointer is still sitting on a tree.
        .onHover { inside in
            guard inside != hovering else { return }
            hovering = inside
            if inside {
                RustlePulse.shared.start()
            } else {
                RustlePulse.shared.stop()
            }
        }
        .onDisappear { RustlePulse.shared.stop() }
    }
}