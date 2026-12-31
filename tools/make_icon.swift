// tools/make_icon.swift — regenerates Resources/Timber.icns from the app's
// own oak sprite. The notification centre shows the bundle icon (wired via
// CFBundleIconFile), so this is what makes the inactivity ask recognisable.
//
// Build + run from the repo root:
//   swiftc tools/make_icon.swift $(ls Sources/*.swift | grep -vE 'main.swift|SelfTest.swift') \
//     -framework AppKit -framework SwiftUI -framework UserNotifications -o /tmp/make_icon
//   /tmp/make_icon Resources/Timber.iconset previews/appicon.png
//
// Composition: the stage-12 oak (the fullest tree on the ladder — the app's
// promise) at an integer pixel scale over flat sky, standing on a grass and
// soil band. Every iconset size is a nearest-neighbour downscale of the
// 1024 master, so pixels stay blocky and exact at every size.
import AppKit

func writePNG(_ image: NSImage, pixels: Int, interpolation: NSImageInterpolation, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        FileHandle.standardError.write("ctx failed: \(path)\n".data(using: .utf8)!)
        exit(1)
    }
    ctx.imageInterpolation = interpolation
    NSGraphicsContext.current = ctx
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
               from: .zero, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write("png failed: \(path)\n".data(using: .utf8)!)
        exit(1)
    }
    try! data.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments

@main
enum IconMaker {
    static func main() {
        run()
    }
}

func run() {
    guard args.count >= 3 else {
        FileHandle.standardError.write("usage: make_icon <iconset-dir> <preview.png>\n".data(using: .utf8)!)
        exit(1)
    }
let iconsetDir = args[1]
let previewPath = args[2]

let M = 1024
// Stage 7 — the fullest rung WITHOUT maturity accents (those start at stage
// 8 and read as stray specks at icon sizes). Two passes: 1x for the grid's
// cell count, then the real render at the integer pixel scale, so the draw
// into the master is 1:1 and stays crisp (an upscaled 1x draw would blur).
let probe = TreeSpecies.oak.image(stage: 7, scale: 1, minutes: 0)
let gw = Int(probe.size.width)
let gh = Int(probe.size.height)
let k = max(1, Int(Double(M) * 0.60 / Double(gh)))   // integer pixel scale
let sprite = TreeSpecies.oak.image(stage: 7, scale: k, minutes: 0)
let tw = Int(sprite.size.width), th = Int(sprite.size.height)
let grassH = 88, soilH = 72

// Icon palette — NSColor literals mirroring Theme's tokens (Theme exposes
// SwiftUI Colors only, and Theme.swift is byte-identical with the sibling
// app, so the bridge lives here instead of in the shared file).
let skyNS  = NSColor(red: 0.553, green: 0.749, blue: 0.867, alpha: 1)   // Theme.sky
let leafNS = NSColor(red: 0.478, green: 0.722, blue: 0.373, alpha: 1)   // Theme.leaf
let woodNS = NSColor(red: 0.76,  green: 0.53,  blue: 0.33,  alpha: 1)   // Theme.wood

let master = NSImage(size: NSSize(width: M, height: M))
master.lockFocus()
skyNS.setFill()
NSRect(x: 0, y: 0, width: M, height: M).fill()
woodNS.setFill()                                    // soil band
NSRect(x: 0, y: 0, width: M, height: soilH).fill()
leafNS.setFill()                                    // grass band on top
NSRect(x: 0, y: soilH, width: M, height: grassH).fill()
sprite.draw(in: NSRect(x: (M - tw) / 2, y: soilH + grassH, width: tw, height: th),
            from: .zero, operation: .sourceOver, fraction: 1.0)
master.unlockFocus()
print("sprite grid: \(gw)x\(gh) cells, scale x\(k) -> \(tw)x\(th) px")

let fm = FileManager.default
try? fm.removeItem(atPath: iconsetDir)
try! fm.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

// iconutil's naming: each logical size plus its @2x twin.
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
]
var written = Set<String>()
for (px, name) in sizes where !written.contains(name) {
    written.insert(name)
    writePNG(master, pixels: px, interpolation: .none, to: "\(iconsetDir)/\(name)")
    print("wrote \(name) (\(px)px)")
}
// A full-size preview for the vision check.
writePNG(master, pixels: 512, interpolation: .none, to: previewPath)
print("preview: \(previewPath)")
}  // run()
