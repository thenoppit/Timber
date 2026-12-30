import AppKit
import SwiftUI

// MARK: - Tiny pixel-art engine
// String grids -> crisp, integer-scaled CGImages/NSImages.
// Characters map to species palette colors; '.' and ' ' are transparent.
// Characters missing from a palette are skipped, so one grid can serve
// several species (e.g. cherry 'p' petals are invisible to the oak palette).

enum PixelSprite {

    private static var cache: [String: NSImage] = [:]

    // MARK: Public API

    static func image(grid: [String], palette: [Character: NSColor], scale: Int,
                      sway: Int = 0, droop: Bool = false, key: String? = nil) -> NSImage {
        if let key, let hit = cache[key] { return hit }
        let cg = cgImage(grid: grid, palette: palette, scale: scale, sway: sway, droop: droop)
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        if let key { cache[key] = img }
        return img
    }

    static func cgImage(grid: [String], palette: [Character: NSColor], scale: Int,
                        sway: Int = 0, droop: Bool = false) -> CGImage {
        let h = grid.count
        let w = grid.map(\.count).max() ?? 0
        let pxW = max(w * scale, 1)
        let pxH = max(h * scale, 1)
        guard let ctx = CGContext(data: nil, width: pxW, height: pxH, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            // Allocation failure is effectively impossible at these sizes.
            return compose(width: 1, height: 1) { _ in } ?? blankPixel()
        }
        ctx.interpolationQuality = .none

        // Crown rows (top ~62%) sway side-to-side; droop lets them sag + desaturate.
        // Petals count as crown wherever they sit: oak4's lowest blossom lands
        // exactly on the split line, and a petal that stays frozen while the
        // canopy above it drifts reads as a glitch rather than as art.
        let crownSplit = Int(Double(h) * 0.62)
        for (y, row) in grid.enumerated() {
            let rowIsCrown = y < crownSplit
            for (x, ch) in row.enumerated() {
                guard ch != ".", ch != " ", let base = palette[ch] else { continue }
                let isCrown = rowIsCrown || ch == "p"
                let dy = (droop && isCrown) ? y + 1 : y
                let dx = (isCrown && sway != 0) ? x + sway : x
                let color = (droop && isCrown) ? desaturate(base) : base
                ctx.setFillColor(color.cgColor)
                // Flip Y: grid row 0 is the top of the sprite.
                ctx.fill(CGRect(x: dx * scale, y: (h - 1 - dy) * scale,
                                width: scale, height: scale))
            }
        }
        return ctx.makeImage() ?? blankPixel()
    }

    static func grassImage(scale: Int) -> NSImage {
        image(grid: TreeSprites.grass, palette: groundPalette, scale: scale, key: "grass|\(scale)")
    }

    static let groundPalette: [Character: NSColor] = [
        "l": hex(0x5D9C4A),
        "h": hex(0x8FC46B),
        "d": hex(0x8D6E63),
    ]

    // MARK: Helpers

    /// Blend a color toward its own luminance — used for the paused "droop".
    static func desaturate(_ color: NSColor, amount: CGFloat = 0.5) -> NSColor {
        guard let c = color.usingColorSpace(.sRGB) else { return color }
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        return NSColor(srgbRed: r + (lum - r) * amount,
                       green: g + (lum - g) * amount,
                       blue: b + (lum - b) * amount,
                       alpha: c.alphaComponent)
    }

    static func compose(width: Int, height: Int, bg: NSColor? = nil,
                        draw: (CGContext) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.interpolationQuality = .none
        if let bg {
            ctx.setFillColor(bg.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        draw(ctx)
        return ctx.makeImage()
    }

    static func hex(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
               green: CGFloat((v >> 8) & 0xFF) / 255,
               blue: CGFloat(v & 0xFF) / 255,
               alpha: 1)
    }

    private static func blankPixel() -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                            bytesPerRow: 4, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }
}

// MARK: - The view
//
// Lives here rather than beside its first caller because every sprite surface
// in the app draws through it — the menu-bar icons, the running timer, the
// weekly forest — and the test target compiles this file, not the views.

struct SpriteView: View {
    let image: NSImage
    var body: some View {
        Image(nsImage: image)
            .interpolation(.none)
    }
}
