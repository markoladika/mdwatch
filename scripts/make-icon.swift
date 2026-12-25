#!/usr/bin/env swift
// REQ-403 — generate AppIcon.icns from code, so the icon is reproducible and versioned.
//
// Design: DESIGN.md §8. "MDW" monogram, white on the brand indigo-violet squircle.
// Small sizes drop the gradient and thicken the mark, because a gradient at 32 px reads as mud.
//
//   swift scripts/make-icon.swift        ->  Resources/AppIcon.icns

import AppKit

let brandTop    = NSColor(srgbRed: 0.435, green: 0.373, blue: 0.827, alpha: 1) // #6F5FD3
let brandBottom = NSColor(srgbRed: 0.298, green: 0.239, blue: 0.706, alpha: 1) // #4C3DB4
let brandFlat   = NSColor(srgbRed: 0.357, green: 0.294, blue: 0.769, alpha: 1) // #5B4BC4
let ink         = NSColor.white

func icon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else { image.unlockFocus(); return image }

    // macOS squircle: full-bleed rounded rect, ~22% corner radius.
    let inset = s * 0.06
    let rect  = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    if size >= 64 {
        let colors = [brandTop.cgColor, brandBottom.cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient,
                                   start: CGPoint(x: rect.midX, y: rect.maxY),
                                   end:   CGPoint(x: rect.midX, y: rect.minY),
                                   options: [])
        }
    } else {
        ctx.setFillColor(brandFlat.cgColor)   // flat at Dock size — DESIGN.md §8
        ctx.fill(rect)
    }
    ctx.restoreGState()

    // "MDW" — heavier at small sizes so the mark survives.
    let weight: NSFont.Weight = size < 64 ? .heavy : .semibold
    var fontSize = rect.width * 0.34
    let text = "MDW"

    var attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: fontSize, weight: weight),
        .foregroundColor: ink,
        .kern: -fontSize * 0.03,
    ]

    // Shrink to fit the width with a margin.
    var measured = (text as NSString).size(withAttributes: attrs)
    let maxWidth = rect.width * 0.76
    if measured.width > maxWidth {
        fontSize *= maxWidth / measured.width
        attrs[.font] = NSFont.systemFont(ofSize: fontSize, weight: weight)
        attrs[.kern] = -fontSize * 0.03
        measured = (text as NSString).size(withAttributes: attrs)
    }

    // Optical centring: cap-height sits slightly above the geometric middle.
    let origin = CGPoint(x: rect.midX - measured.width / 2,
                         y: rect.midY - measured.height / 2 + s * 0.012)
    (text as NSString).draw(at: origin, withAttributes: attrs)

    image.unlockFocus()
    return image
}

/// Renders at an EXACT pixel size.
///
/// `rep.size` sets the *point* size; going via `tiffRepresentation` keeps whatever pixel
/// dimensions the drawing context had, which on a Retina Mac is 2x. Every file came out
/// double — `icon_16x16.png` at 32x32 — and `iconutil` silently DROPS entries whose
/// dimensions do not match their name. The icns shipped without 16, 128 and their @2x
/// variants, so macOS scaled from a neighbour and the icon looked soft in alerts, which
/// render at exactly 128px. Draw into a bitmap of known pixel size instead.
func png(_ image: NSImage, _ size: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
               from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)

// name -> pixel size
let variants: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

for (name, size) in variants {
    guard let data = png(icon(size: size), size) else { continue }
    let url = iconset.appendingPathComponent("\(name).png")
    try! data.write(to: url)

    // iconutil drops mismatched entries WITHOUT complaining, so verify here or the
    // failure only shows up later as a soft-looking icon.
    if let check = NSImage(contentsOf: url)?.representations.first,
       check.pixelsWide != size || check.pixelsHigh != size {
        FileHandle.standardError.write(Data(
            "\(name): expected \(size)x\(size), got \(check.pixelsWide)x\(check.pixelsHigh)\n".utf8))
        exit(1)
    }
}

let out = root.appendingPathComponent("Resources/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try! task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "✓ \(out.path)" : "✗ iconutil failed")
