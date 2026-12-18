// The wink of «Imitazione» (owner, 28 Nov 2026: «replichiamo il più possibile il funzionamento perfetto di Loi»; Looi
// copies a wink with a face winking on the same side, as in a mirror). Made from pictures the robot already has: the
// eyes closed of the waking up (<style>wake-0, the box WAKE_BOXES of portrait-state.js over the serene picture) and the
// serene picture itself. A wink is one eye of the first and the other of the second: the eyes are found one in each
// half of the screen (prepare-wake-eyes.swift), and between them both pictures are the serene face, so the join at
// the middle of the screen does not show (checked here: the script stops if it would).
// Writes assets/<style>wink-l.png (the eye on the left of the screen closed) and <style>wink-r.png, the size of the
// eye box, drawn over the serene picture like the waking eyes. With a path argument, also writes an enlarged check.
// Run from the repository root: swift firmware/stackchan-mod/prepare-wink-eyes.swift [check.png]
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let assets = "firmware/stackchan-mod/assets/"
struct Picture { let w: Int, h: Int; var px: [UInt8] }
func load(_ name: String, _ w: Int, _ h: Int) -> Picture {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: assets + name) as CFURL, nil)!
    let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    guard img.width == w, img.height == h else { fatalError("\(name): not \(w)×\(h)") }
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Picture(w: w, h: h, px: Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4)))
}
func cgImage(_ p: Picture) -> CGImage {
    var px = p.px
    return CGContext(data: &px, width: p.w, height: p.h, bitsPerComponent: 8, bytesPerRow: p.w * 4,
                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
}
func write(_ image: CGImage, _ path: String) {
    let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, image, nil); if !CGImageDestinationFinalize(dst) { fatalError("cannot write \(path)") }
}

// The boxes of WAKE_BOXES (portrait-state.js): portrait is girl-, redhead red-, curly curly-.
let faces: [(String, Int, Int, Int, Int)] = [("girl-", 93, 103, 138, 48), ("red-", 116, 122, 96, 32), ("curly-", 86, 96, 148, 78)]
var check: [Picture] = []
for (style, left, top, width, height) in faces {
    let serene = load(style + "neutral.png", 320, 240), closed = load(style + "wake-0.png", width, height)
    // The serene picture inside the box, row by row as the closed one.
    var open = closed
    for y in 0..<height { for x in 0..<width { for c in 0..<4 { open.px[(y * width + x) * 4 + c] = serene.px[((top + y) * 320 + left + x) * 4 + c] } } }
    // The join: the column near the middle of the screen where the two pictures differ least (no eye there; the
    // curly girl's closed picture is drawn again whole, so it differs a little everywhere), with a soft passage of a
    // few pixels. The script stops if the join would show.
    func most(_ x: Int) -> Int { (0..<height).map { y in let i = (y * width + x) * 4; return (0..<3).map { abs(Int(open.px[i + $0]) - Int(closed.px[i + $0])) }.max()! }.max()! }
    let middle = ((160 - left - 15)...(160 - left + 15)).min { most($0) < most($1) }!, soft = 4.0
    guard most(middle) <= 24 else { fatalError("\(style): the eyes reach the middle of the screen (difference \(most(middle)))") }
    for (name, closedLeft) in [("l", true), ("r", false)] {
        var wink = open
        for y in 0..<height { for x in 0..<width {
            // How much of the closed picture: all on its side, none on the other, a ramp across the join.
            let side = (Double(middle - x) + 0.5) / soft / 2 + 0.5, part = max(0, min(1, closedLeft ? side : 1 - side))
            for c in 0..<4 { let i = (y * width + x) * 4; wink.px[i + c] = UInt8((Double(open.px[i + c]) * (1 - part) + Double(closed.px[i + c]) * part).rounded()) }
        } }
        write(cgImage(wink), assets + "\(style)wink-\(name).png")
        var whole = serene
        for y in 0..<height { for x in 0..<width { for c in 0..<4 { whole.px[((top + y) * 320 + left + x) * 4 + c] = wink.px[(y * width + x) * 4 + c] } } }
        check.append(whole)
    }
    print("\(style)wink-l, \(style)wink-r: \(width)×\(height), join at x \(left + middle), difference \(most(middle))")
}
if CommandLine.arguments.count > 1 {
    // Each face on a row, left and right wink side by side, the eye area twice as large.
    let zoom = 2, cell = (w: 180 * zoom, h: 90 * zoom), rows = check.count / 2
    let ctx = CGContext(data: nil, width: cell.w * 2, height: cell.h * rows, bitsPerComponent: 8, bytesPerRow: cell.w * 2 * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .none
    for (n, p) in check.enumerated() {
        let part = cgImage(p).cropping(to: CGRect(x: 70, y: 80, width: 180, height: 90))!
        ctx.draw(part, in: CGRect(x: (n % 2) * cell.w, y: (rows - 1 - n / 2) * cell.h, width: cell.w, height: cell.h))
    }
    write(ctx.makeImage()!, CommandLine.arguments[1])
}
