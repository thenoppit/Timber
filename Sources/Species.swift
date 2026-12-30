import AppKit

// MARK: - Tree species: identity, palettes, pixel grids, label mapping

enum TreeSpecies: String, Codable, CaseIterable, Identifiable {
    case oak, birch, cherry, palm

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .oak:    return "Oak"
        case .birch:  return "Birch"
        case .palm:   return "Palm"
        case .cherry: return "Cherry blossom"
        }
    }

    /// Automatic label -> species mapping (keyword based).
    /// Custom per-label mapping arrives later with the settings screen.
    static func autoFor(label: String) -> TreeSpecies {
        let l = label.lowercased()
        func any(_ words: [String]) -> Bool { words.contains { l.contains($0) } }
        if any(["uni", "school", "study", "eee", "course", "class", "lect",
                "exam", "hw", "assignment", "revision"]) { return .oak }
        if any(["work", "job", "shift", "client", "meeting", "office"]) { return .birch }
        if any(["sail", "boat", "outdoor", "club", "kids", "sea", "water"]) { return .palm }
        if any(["project", "side", "personal", "game", "art", "music", "coding"]) { return .cherry }
        return .oak
    }

    // MARK: Palettes

    var palette: [Character: NSColor] {
        switch self {
        case .oak:
            return [
                "T": PixelSprite.hex(0x4E342E),  // trunk dark
                "t": PixelSprite.hex(0x6D4C41),  // trunk light / roots
                "L": PixelSprite.hex(0x2E5E2E),  // foliage dark
                "l": PixelSprite.hex(0x5D9C4A),  // foliage mid
                "h": PixelSprite.hex(0x8FC46B),  // foliage highlight
                "F": PixelSprite.hex(0xE0533D),  // fruit
                "p": PixelSprite.hex(0xA9CE86),  // falling leaf (rim-adjacent tone)
                "d": PixelSprite.hex(0x8D6E63),  // dirt
            ]
        case .birch:
            return [
                "T": PixelSprite.hex(0xECE7DC),  // white bark
                "t": PixelSprite.hex(0xB8AE9C),  // shaded bark / roots
                "k": PixelSprite.hex(0x4A4A48),  // bark notch
                "L": PixelSprite.hex(0x57853F),
                "l": PixelSprite.hex(0x8FAE52),
                "h": PixelSprite.hex(0xB7D079),
                "d": PixelSprite.hex(0x8D6E63),
            ]
        case .cherry:
            return [
                "T": PixelSprite.hex(0x6D4C41),
                "t": PixelSprite.hex(0x8D6E63),
                "L": PixelSprite.hex(0xD66A8F),  // blossom dark
                "l": PixelSprite.hex(0xF2B3C9),  // blossom mid
                "h": PixelSprite.hex(0xFBDAE8),  // blossom highlight
                "F": PixelSprite.hex(0xE2557B),  // deep blossom
                "p": PixelSprite.hex(0xF7C6D9),  // falling petal
                "d": PixelSprite.hex(0x8D6E63),
            ]
        case .palm:
            return [
                "T": PixelSprite.hex(0x8A6A45),  // trunk
                "t": PixelSprite.hex(0xA5825A),
                "L": PixelSprite.hex(0x2A6B45),  // frond dark
                "l": PixelSprite.hex(0x4AA06A),  // frond mid
                "h": PixelSprite.hex(0x86D09C),  // frond highlight
                "C": PixelSprite.hex(0x6B4A2F),  // coconut
                "d": PixelSprite.hex(0xC2A878),  // sand
            ]
        }
    }

    // MARK: Growth stages (0 sprout, 1 sapling, 2 young, 3 mature, 4 big)

    var stages: [[String]] {
        switch self {
        case .oak:
            return [TreeSprites.sprout, TreeSprites.oak1, TreeSprites.oak2,
                    TreeSprites.oak3, TreeSprites.oak4]
        case .birch:
            return [TreeSprites.sprout, TreeSprites.birch1, TreeSprites.birch2,
                    TreeSprites.birch3, TreeSprites.birch4]
        case .cherry:
            // Same silhouettes as oak; the pink palette + 'p' petals do the talking.
            return [TreeSprites.sprout, TreeSprites.oak1, TreeSprites.oak2,
                    TreeSprites.oak3, TreeSprites.oak4]
        case .palm:
            return [TreeSprites.sprout, TreeSprites.palm1, TreeSprites.palm2,
                    TreeSprites.palm3, TreeSprites.palm4]
        }
    }

    /// The tree at a stage of the 13-step ladder. `minutes` drives the
    /// post-3h flourish, so a long day's tree is visibly more abundant.
    func image(stage: Int, scale: Int, sway: Int = 0, droop: Bool = false,
               minutes: Double = 0) -> NSImage {
        let s = TreeLadder.clamp(stage)
        let grid = TreeLadder.grid(for: self, stage: s, minutes: minutes)
        let fl = TreeLadder.flourish(forMinutes: minutes)
        return PixelSprite.image(grid: grid, palette: palette, scale: scale,
                                 sway: sway, droop: droop,
                                 key: "\(rawValue)|\(s)|\(sway)|\(droop)|\(scale)|\(fl)")
    }

    func cgImage(stage: Int, scale: Int, sway: Int = 0, droop: Bool = false,
                 minutes: Double = 0) -> CGImage? {
        let s = TreeLadder.clamp(stage)
        let grid = TreeLadder.grid(for: self, stage: s, minutes: minutes)
        // cgImage draws straight to a bitmap and has no cache, so the flourish
        // count is not part of a key here — it is already part of the grid.
        return PixelSprite.cgImage(grid: grid, palette: palette, scale: scale,
                                   sway: sway, droop: droop)
    }

    // MARK: Menu bar icon
    // 9x9 stage-aware tree, rendered as a template image so the system tints
    // it for light and dark menu bars. Two bitmap reps (2x and 4x device
    // pixels) share one point size, which keeps the pixels crisp on both 1x
    // and 2x displays — the same dual-rep trick the sibling apps use.

    static let menuIcons: [[String]] = [TreeSprites.icon0, TreeSprites.icon1, TreeSprites.icon2,
                                        TreeSprites.icon3, TreeSprites.icon4]

    private static var menuIconCache: [String: NSImage] = [:]

    /// `stage` tracks the running session (0 = the idle sprout); `sway` is the
    /// two-frame idle wobble. Results are cached, so a 1 Hz ticker never
    /// re-rasterises anything — at most ten images exist at any moment.
    static func menuIcon(stage: Int, sway: Int = 0, pointWidth: CGFloat = 16) -> NSImage {
        // §4: the ladder has thirteen stages but the menu-bar icon has five
        // hand-drawn 9x9 grids — at that size a fringe pass is mush, not
        // growth. So the thirteen are spread over the five, three stages each,
        // and the icon still changes as the day's tree grows.
        let ladder = min(max(stage, 0), TreeLadder.stageCount - 1)
        let s = min(ladder * (menuIcons.count - 1) / max(TreeLadder.stageCount - 1, 1),
                    menuIcons.count - 1)
        let key = "menu|\(s)|\(sway)|\(Int(pointWidth))"
        if let hit = menuIconCache[key] { return hit }

        let grid = menuIcons[s]
        let w = grid.map(\.count).max() ?? 1
        let h = grid.count
        let pt = NSSize(width: pointWidth, height: pointWidth * CGFloat(h) / CGFloat(w))
        let black = NSColor.black
        let pal: [Character: NSColor] = [
            "h": black, "l": black, "L": black, "T": black, "t": black,
            "F": black, "p": black, "d": black,
        ]
        let img = NSImage(size: pt)
        for scale in [2, 4] {
            let rep = NSBitmapImageRep(cgImage: PixelSprite.cgImage(grid: grid, palette: pal,
                                                                   scale: scale, sway: sway))
            rep.size = pt
            img.addRepresentation(rep)
        }
        img.isTemplate = true
        menuIconCache[key] = img
        return img
    }
}

// MARK: - Pixel grids
// Chunky and readable, Stardew-ish shading (highlight up top, dark toward
// the trunk), two-pixel-wide trunks so bark detail never reads as a hole.
// 'p' petals only render for species whose palette defines them — oak,
// birch and palm simply skip them, which is why cherry can share oak's
// silhouettes and still look like its own tree.

enum TreeSprites {

    // MARK: Shared sprout (stage 0)

    static let sprout = [
        ".....h.h.....",
        "....hlhlhh...",
        "....lLLLLl...",
        ".....lLLl....",
        "......T......",
        "......t......",
        ".....tTt.....",
    ]

    // MARK: Oak

    static let oak1 = [
        ".....hhh......",
        "....hlllh.....",
        "...hLLLLLh....",
        "...lLLLLLl....",
        "....lLLLl.....",
        ".....LLL......",
        "......T.......",
        "......t.......",
        ".....tTt......"
    ]

    static let oak2 = [
        ".....hhh...",
        "....hllLh..",
        "...hlllplh.",
        "..hLLLLhLLh",
        "..lLLLpLLLl",
        "...LLLhLLl.",
        "....lLLLl..",
        ".....LLL...",
        "......T....",
        "......t....",
        "......T....",
        ".....tTt..."
    ]

    static let oak3 = [
        "......hhh....",
        "....hhlllhh..",
        "...hlllllplh.",
        "..hllllllhllh",
        "..lLLLLLLLLLl",
        "..lLLLLFLLLpl",
        "...lLLLhLLLhL",
        "....lLLLLLLl.",
        ".....lLLLLl..",
        "......LLLL...",
        ".......tT....",
        ".......tT....",
        ".......tT....",
        "......tTTT...",
        ".....ttTTtt.."
    ]

    static let oak4 = [
        "........hhh.....",
        "......hhlllhh...",
        ".....hllllllLh..",
        "....hlllllllplh.",
        "...hllllllllhlLh",
        "...lllllllllFlpl",
        "..hLLLLLLLLLhLhL",
        "..lLLFLLLLLLLLLl",
        "..lLLhLLLLLLLLpl",
        "...lLLLLLLLLLLhL",
        "....lLLLLLLLpLl.",
        ".....lLLLLLLhl..",
        "......LllllLL...",
        ".......LLLL.....",
        "........tT......",
        "........tT......",
        "........tT......",
        "........tT......",
        ".......tTTT.....",
        "......ttTTtt...."
    ]

    // MARK: Birch (white bark with notches, lighter foliage)

    static let birch1 = [
        ".....hhh......",
        "....hlllh.....",
        "....lLLLl.....",
        ".....lLl......",
        "......t.......",
        "......T.......",
        "......t.......",
        ".....tTt......",
    ]

    static let birch2 = [
        "....hhh........",
        "...hlllh.......",
        "..hlllllh......",
        "..lLLLLLl......",
        "...lLLLl.......",
        "....lLl........",
        ".....t.........",
        ".....T.........",
        ".....t.........",
        ".....T.........",
        "....tTt........",
    ]

    static let birch3 = [
        ".....hhh........",
        "....hlllh.......",
        "...hlllllh......",
        "..hlllllllh.....",
        "..lLLLLLLLl.....",
        "..lLLLLLLLl.....",
        "...lLLLLLl......",
        "....lLLLl.......",
        ".....lLl........",
        "......Tt........",
        "......kT........",
        "......Tt........",
        "......Tt........",
        "......tk........",
        ".....tTTt.......",
    ]

    static let birch4 = [
        "......hhh...........",
        ".....hlllh..........",
        "....hlllllh.........",
        "...hlllllllh........",
        "...lllllllll........",
        "..hlllllllllh.......",
        "..lLLLLLLLLLl.......",
        "..lLLLLLLLLLl.......",
        "...lLLLLLLLl........",
        "....lLLLLLl.........",
        ".....lLLLl..........",
        "......LLL...........",
        ".......Tt...........",
        ".......kT...........",
        ".......Tt...........",
        ".......Tt...........",
        ".......tk...........",
        "......Tttt..........",
        ".....ttTTtt.........",
    ]

    // MARK: Palm (fronds arch out of the crown and droop at the tips)

    static let palm1 = [
        "....h.h.h....",
        "....hhhhh....",
        ".....lll.....",
        "......T......",
        "......t......",
        ".....tTt.....",
    ]

    // Young palm. This used to be a solid leaf-ball, which broke the species
    // read: palm1, palm3 and palm4 are all fronded, so a round bush in the
    // middle made 60–75m look like a different tree that wandered in. Same
    // frond vocabulary as palm3, one size down, with a longer trunk leading
    // into it — the crown spreads before the trunk thickens, which is how a
    // real palm grows.
    static let palm2 = [
        "...h.hhh.h...",
        "...hhhhhhh...",
        "....lllll....",
        "....lllll....",
        ".....LLL.....",
        "......T......",
        "......t......",
        "......T......",
        "......t......",
        ".....tTt.....",
    ]

    static let palm3 = [
        "..h...hhh...h..",
        "..hh..hhh..hh..",
        "...hh.hhh.hh...",
        "....hhhhhhh....",
        ".....lllll.....",
        "......lll......",
        ".......L.......",
        "......LLL......",
        ".......T.......",
        ".......t.......",
        ".......T.......",
        "......tTt......",
        ".....ddddd....."
    ]

    static let palm4 = [
        "...h...hhh...h...",
        "...hh..hhh..hh...",
        "....hh.hhh.hh....",
        ".....hhhhhhh.....",
        "......lllll......",
        ".......lll.......",
        "......lCll.......",
        "......LLLL.......",
        ".....LLLLLL......",
        "........T........",
        "........t........",
        "........T........",
        "........t........",
        ".......tTt.......",
        "......ddddd......"
    ]

    // MARK: Menu bar icons (9x9, one per growth stage) and grass tuft

    static let icon0 = [
        ".........",
        ".........",
        ".........",
        "..hh.hh..",
        ".hhh.hhh.",
        "..hhhhh..",
        "....T....",
        "....T....",
        "........."
    ]

    static let icon1 = [
        ".........",
        "....h....",
        "...hhh...",
        "..hhhhh..",
        "..hhhhh..",
        "...hhh...",
        "....T....",
        "....T....",
        "....T...."
    ]

    static let icon2 = [
        ".........",
        "..h...h..",
        ".hhhhhhh.",
        ".hhhhhhh.",
        "..hhhhh..",
        "....T....",
        "....T....",
        "....T....",
        "........."
    ]

    static let icon3 = [
        "..h...h..",
        ".hhhhhhh.",
        "hhhhhhhhh",
        "hhhhhhhhh",
        "..hhhhh..",
        "....T....",
        "....T....",
        "....T....",
        "........."
    ]

    static let icon4 = [
        ".hhhhhhh.",
        "hhhhFhhhh",
        "hhhhhhhhh",
        "hhhhhhhhh",
        ".hhhhhhh.",
        "....T....",
        "....T....",
        "...ttt...",
        "........."
    ]

    static let grass = [
        ".l.l.l.",
        ".lllll.",
        "..ddd..",
    ]
}
