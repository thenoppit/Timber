//
//  TreeLadder.swift
//  Timber
//
//  §4 — the growth ladder: 13 stages, 15 minutes apart, maxed at three hours.
//
//  The problem this solves is an art budget, not a maths one. There are five
//  hand-drawn silhouettes per species, and the spec asks for a step every
//  10–15 minutes up to 180 minutes — thirteen steps. Drawing thirteen distinct
//  grids per species would be sixty new sprites, and hand-drawn silhouettes at
//  that size tend to converge: the audit's "distinct silhouette, strictly
//  increasing area" rule is what stops a ladder from reading as one tree scaled
//  up and down.
//
//  So the ladder is two things stacked:
//
//  1. A BACKBONE — five hand-drawn silhouettes, each a real jump in shape and
//     size. Backbone changes are the satisfying steps.
//  2. FULLNESS — within a backbone, the crown grows outward by a deterministic
//     fringe pass: leaf pixels are added hugging the existing crown, chosen by
//     a stable hash so the same stage always renders the same tree. Every
//     added pixel is 4-adjacent to crown it clings to, so connectivity is
//     preserved by construction, and filled area increases by exactly one per
//     step — strictly, which is what the audit checks.
//
//  Beyond three hours the tree is maxed and gains FLOURISH: blossom and fruit
//  pixels scattered on the crown fringe, up to a cap. Same mechanism, accent
//  characters instead of leaf ones, so a four-hour day's tree is visibly more
//  abundant than a three-hour one without ever becoming a different tree.
//

import AppKit

enum TreeLadder {

    // MARK: The ladder

    /// Minutes at which each stage begins. Stage 0 is 0; the last entry is the
    /// three-hour mark, where the tree maxes out.
    static let thresholds = [15, 30, 45, 60, 75, 90, 105, 120, 135, 150, 165, 180]

    /// Stage names, index-aligned with `stage(forMinutes:) + 1`.
    static let names = [
        "Sprout", "Seedling", "Sapling", "Young sapling", "Young tree",
        "Little tree", "Bushy tree", "Full tree", "Mature tree",
        "Sturdy tree", "Great tree", "Elder tree", "Ancient tree",
    ]

    static var stageCount: Int { names.count }

    /// The three-hour mark: past it the tree is maxed and only flourishes.
    static var maxMinutes: Int { thresholds.last ?? 180 }

    static func clamp(_ stage: Int) -> Int { min(max(stage, 0), stageCount - 1) }

    static func name(_ stage: Int) -> String { names[clamp(stage)] }

    /// The settings panel's milestone line, generated from the ladder itself so
    /// the copy cannot drift from the rungs a tree actually climbs. It used to
    /// be typed out by hand, and had since decayed into a five-rung ladder that
    /// named a stage — "Big tree" — that no longer exists.
    static var milestoneLine: String {
        let step = max(1, (names.count - 1) / 4)
        var parts: [String] = []
        var i = 0
        while i < names.count {
            // Stage 0 starts at nothing; every later rung is announced by the
            // threshold that opens it.
            let mark = i == 0 ? 0
                : (i - 1 < thresholds.count ? thresholds[i - 1] : maxMinutes)
            let isTop = i == names.count - 1
            parts.append("\(names[i]) \(mark)\(isTop ? "+" : "")")
            i += step
        }
        let top = names.last ?? ""
        if let last = parts.last, !last.hasPrefix(top) {
            parts.append("\(top) \(maxMinutes)+")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Backbone and fullness

    /// Which hand-drawn silhouette a stage uses, and how far its crown has
    /// grown within it.
    ///
    /// The pairing is deliberate: a backbone change lands on a multiple of four
    /// stages so the two "fullness-only" steps before it are small, and the
    /// backbone change itself is the biggest jump on the ladder. That is what
    /// makes the progression read as growth rather than as a scale bar.
    static func backbone(forStage stage: Int) -> (grid: Int, fullness: Int) {
        let s = clamp(stage)
        // stages 0-1 sprout, 2-3 the first tree, 4-5 the second, 6-7 the third,
        // 8-12 the last one, which carries the final four fullness steps.
        let grid: Int
        let fullness: Int
        switch s {
        case 0:   grid = 0; fullness = 0
        case 1:   grid = 0; fullness = 3
        case 2:   grid = 1; fullness = 0
        case 3:   grid = 1; fullness = 3
        case 4:   grid = 2; fullness = 0
        case 5:   grid = 2; fullness = 3
        case 6:   grid = 3; fullness = 0
        case 7:   grid = 3; fullness = 3
        case 8:   grid = 4; fullness = 0
        case 9:   grid = 4; fullness = 3
        case 10:  grid = 4; fullness = 6
        case 11:  grid = 4; fullness = 9
        default:  grid = 4; fullness = 12
        }
        return (grid, fullness)
    }

    /// Flourish pixels past the three-hour mark, capped so an all-nighter does
    /// not turn the crown into confetti.
    static func flourish(forMinutes m: Double) -> Int {
        guard m > Double(maxMinutes) else { return 0 }
        let steps = Int((m - Double(maxMinutes)) / 15)
        return min(max(steps, 0), 6)
    }

    /// Fruit and blossom earned by the rungs that share one silhouette.
    ///
    /// Measured: stages 8-12 all draw the last backbone, so fullness alone
    /// carries them — 1.8 % per step for oak and cherry, 4.3-4.8 % for palm —
    /// and a side-by-side render of 8 through 12 reads as the same tree five
    /// times. Three leaf pixels is not a stage change; a dark coconut on a
    /// green frond is, at a fraction of the pixel count. So maturity adds
    /// accent pixels from "Full tree" upward, which is also when a real tree
    /// would be fruiting. Zero below stage 8, so the backbone change at 8
    /// stays the biggest jump on the ladder.
    ///
    /// The step is BOUND BY CAPACITY, not by canopy size. A fringe pass places
    /// pixels one-out from the crown and that pool is finite: measured at 40
    /// placed pixels for an oak or cherry stage-12 crown, 42 for palm, 77 for
    /// birch. Maturity accents and `flourish(forMinutes:)` draw from the SAME
    /// pool, so spending all 40 on maturity starved the all-nighter bonus — an
    /// oak at 300 minutes stopped growing entirely, which the selftest caught.
    /// Five per rung keeps stage 12 inside the ceiling with room for flourish.
    /// An earlier attempt scaled this to 9 % of the canopy's filled area; it
    /// looked right on palm and silently over-requested on oak, where the
    /// surplus was dropped and the top rungs plateaued.
    static func maturityAccent(_ stage: Int) -> Int {
        let s = clamp(stage)
        guard s >= 8 else { return 0 }
        return 5 * (s - 8)
    }

    // MARK: The fringe pass

    /// Leaf characters, per species. All four species share L/l/h for foliage,
    /// which is what lets one silhouette serve every species — the palette is
    /// the identity.
    static let leafChars: Set<Character> = ["L", "l", "h"]

    /// Accent characters per species: what a flourishing tree gains. Birch has
    /// no fruit or blossom in its palette, so it takes the light leaf tone
    /// instead — an accent key that does not exist in a palette renders as an
    /// invisible pixel, which is the classic silent sprite bug.
    static func accentChars(for species: TreeSpecies) -> Set<Character> {
        switch species {
        case .oak:    return ["F", "p"]
        case .cherry: return ["F", "p"]
        case .palm:   return ["C"]
        case .birch:  return ["h"]
        }
    }

    /// Grow `grid`'s crown by `n` leaf pixels. Deterministic: the same inputs
    /// always produce the same tree, because candidate choice is a hash of the
    /// coordinate, not a random draw.
    static func grown(_ grid: [String], by n: Int, accents: Int = 0,
                      accent: Set<Character> = [], leaf: Set<Character> = leafChars) -> [String] {
        guard n > 0 || accents > 0 else { return grid }
        let w = grid.map { $0.count }.max() ?? 0
        guard w > 0 else { return grid }
        // Padded to the block's max width: stripped trailing dots make a grid
        // ragged, and a ragged grid shifts every render that sizes cells from
        // the widest row.
        var rows = grid.map { row -> [Character] in
            var r = Array(row)
            if r.count < w { r.append(contentsOf: repeatElement(".", count: w - r.count)) }
            return r
        }
        let h = rows.count

        // Only grow inside the crown's own bounding box, one pixel out. Without
        // this the fringe wanders down the trunk and the silhouette stops being
        // a tree.
        var minY = h, maxY = -1, minX = w, maxX = -1
        for y in 0..<h {
            for x in 0..<w where leaf.contains(rows[y][x]) {
                minY = min(minY, y); maxY = max(maxY, y)
                minX = min(minX, x); maxX = max(maxX, x)
            }
        }
        guard maxY >= 0 else { return grid }
        let boxY = max(0, minY - 1)...(min(h - 1, maxY + 1))
        let boxX = max(0, minX - 1)...(min(w - 1, maxX + 1))

        func neighbours(_ x: Int, _ y: Int) -> Int {
            var c = 0
            if y > 0, leaf.contains(rows[y - 1][x]) { c += 1 }
            if y < h - 1, leaf.contains(rows[y + 1][x]) { c += 1 }
            if x > 0, leaf.contains(rows[y][x - 1]) { c += 1 }
            if x < w - 1, leaf.contains(rows[y][x + 1]) { c += 1 }
            return c
        }

        // Stable per-coordinate hash. Two trees at the same stage in different
        // species are identical in shape and differ only by palette, which is
        // exactly the intent.
        func score(_ x: Int, _ y: Int) -> Int {
            let h1 = ((x &+ 7) &* 0x9E37_79B1) ^ ((y &+ 13) &* 0x85EB_CA6B)
            return neighbours(x, y) * 64 - Int(h1 & 0x3F)
        }

        for pass in 0..<2 {
            let useAccent = pass == 1
            var budget = useAccent ? accents : n
            guard budget > 0 else { continue }
            let pool: Set<Character> = useAccent
                ? (accent.isEmpty ? leaf : accent)
                : leaf
            // `Set` iteration order is unspecified and seeded per process, so
            // `.first` on one would hand out a different tone on every app
            // launch — the same tree would grow a different crown each time
            // Timber restarts. Sort first: the pick is then a pure function of
            // the set's contents, which is what "stable hash" above assumes.
            let poolPick: Character = pool.sorted().first ?? "l"
            // Top fringe gets the highlight tone: light comes from above, so the
            // new pixels read as sunlit rather than as noise.
            let highlight: Character = useAccent ? (accent.sorted().first ?? "h") : "h"

            while budget > 0 {
                var best: (Int, Int, Int)?
                for y in boxY {
                    for x in boxX where rows[y][x] == "." {
                        guard neighbours(x, y) > 0 else { continue }
                        let sc = score(x, y)
                        if best == nil || sc > best!.2 { best = (x, y, sc) }
                    }
                }
                guard let (bx, by, _) = best else { break }
                // A pixel with crown on two or more sides is filling a gap; one
                // with a single neighbour is extending the fringe upward.
                let above = by > 0 && leaf.contains(rows[by - 1][bx])
                rows[by][bx] = (above && !useAccent) ? highlight : poolPick
                budget -= 1
            }
        }
        return rows.map { String($0) }
    }

    // MARK: The monotonicity floor

    /// Filled (non-empty) pixels in a grid. Trunk and crown both count, because
    /// the eye reads total mass, not canopy alone.
    static func filledCount(_ grid: [String]) -> Int {
        grid.reduce(0) { partial, row in
            partial + row.reduce(0) { $1 == "." || $1 == " " ? $0 : $0 + 1 }
        }
    }

    private static var deltaCache: [String: [Int]] = [:]

    /// Mass of each hand-drawn backbone silhouette, before any fullness.
    private static func backboneMass(_ species: TreeSpecies) -> [Int] {
        species.stages.map { filledCount($0) }
    }

    /// How much EXTRA fullness each stage needs so the ladder never regresses.
    ///
    /// Stages 0 and 1 are a SHARED sprout and seedling — every species starts
    /// from the same two grids, because a seedling is a seedling. That is an
    /// art-budget win and a monotonicity trap: a species whose own first tree
    /// is sparser than the shared seedling gets SMALLER when it reaches its
    /// first real silhouette. The palm did exactly that — 26 filled pixels at
    /// 15m dropping to 16 at 30m, a tree that visibly shrank as time was
    /// recorded against it, which is the one thing a growth ladder must never
    /// do. A backbone can also land level with the one before it (the palm's
    /// fourth silhouette matched its third's fullness top), which reads as a
    /// stage that did nothing.
    ///
    /// So each stage's fullness is floored at "one pixel more mass than the
    /// stage before it". That makes strictly-increasing growth a property of
    /// the LADDER rather than a hope about every hand-drawn shape, and it costs
    /// nothing where the art already climbs on its own — the delta is zero for
    /// oak and cherry at every stage.
    static func fullnessDeltas(_ species: TreeSpecies) -> [Int] {
        let key = species.rawValue
        if let hit = deltaCache[key] { return hit }

        let mass = backboneMass(species)
        var deltas = [Int](repeating: 0, count: stageCount)
        var prevEnd = mass[backbone(forStage: 0).grid]
            + backbone(forStage: 0).fullness

        for i in 1..<stageCount {
            let b = backbone(forStage: i)
            let natural = mass[min(b.grid, mass.count - 1)] + b.fullness
            let need = max(0, prevEnd - natural + 1)
            deltas[i] = need
            prevEnd = natural + need
        }
        deltaCache[key] = deltas
        return deltas
    }

    /// The grid a species' tree shows at a stage, grown to that stage's
    /// fullness and, past three hours, flourished.
    static func grid(for species: TreeSpecies, stage: Int, minutes: Double = 0) -> [String] {
        let stages = species.stages
        let s = clamp(stage)
        let b = backbone(forStage: s)
        let base = stages[min(b.grid, stages.count - 1)]
        // The backbone's own fullness, plus whatever the floor needs so this
        // stage outweighs the one before it.
        let extra = fullnessDeltas(species)[s]
        return grown(base, by: b.fullness + extra,
                     accents: flourish(forMinutes: minutes) + maturityAccent(s),
                     accent: accentChars(for: species))
    }
}
// MARK: - Shared clock

/// The one way Timber writes a duration. It used to live inside DropdownView,
/// which the self-test target does not compile; a formatter is a utility, not a
/// view, so it sits here and both targets can reach it.
enum TimberTime {
    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec)
                     : String(format: "%02d:%02d", m, sec)
    }
}
