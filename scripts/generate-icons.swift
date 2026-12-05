#!/usr/bin/env swift
// Renders the Alir app icon and menu bar glyph from code, so the artwork is
// reproducible and can be tweaked by editing numbers instead of pixels.
//
//   swift scripts/generate-icons.swift [--preview <dir>]
//
// Writes:
//   Assets/AppIcon.icns          (16…1024 px, @1x and @2x, via iconutil)
//   Assets/MenuBarIcon.png       (18×18 template glyph, black on transparent)
//   Assets/MenuBarIcon@2x.png    (36×36)
//   Assets/icon-preview.png      (256 px, for the README)
// With --preview, also writes the individual PNGs to <dir> for inspection.
//
// The mark: three tapered air currents flowing left to right, slightly offset
// like layered airflow. The top one rolls up into a soft curl, the bottom one
// rolls down, the middle one runs through and thins out — "alir" is
// Indonesian for flow.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Geometry

/// A centerline with a width at every sample, filled as one outline so the
/// stroke can taper (CoreGraphics strokes have a constant width).
struct TaperedStroke {
    var points: [CGPoint]
    var widths: [CGFloat]

    func path() -> CGPath {
        let n = points.count
        precondition(n >= 2 && widths.count == n)
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for i in 0..<n {
            let a = points[max(i - 1, 0)]
            let b = points[min(i + 1, n - 1)]
            var tx = b.x - a.x, ty = b.y - a.y
            let len = max(hypot(tx, ty), 1e-9)
            tx /= len; ty /= len
            let nx = -ty, ny = tx
            let h = widths[i] / 2
            left.append(CGPoint(x: points[i].x + nx * h, y: points[i].y + ny * h))
            right.append(CGPoint(x: points[i].x - nx * h, y: points[i].y - ny * h))
        }
        let path = CGMutablePath()
        path.move(to: left[0])
        for p in left.dropFirst() { path.addLine(to: p) }
        // Round end cap.
        addCap(to: path, center: points[n - 1], from: left[n - 1], to: right[n - 1], radius: widths[n - 1] / 2)
        for p in right.reversed().dropFirst() { path.addLine(to: p) }
        // Round start cap.
        addCap(to: path, center: points[0], from: right[0], to: left[0], radius: widths[0] / 2)
        path.closeSubpath()
        return path
    }

    private func addCap(to path: CGMutablePath, center: CGPoint, from: CGPoint, to: CGPoint, radius: CGFloat) {
        guard radius > 0.01 else { path.addLine(to: to); return }
        let start = atan2(from.y - center.y, from.x - center.x)
        let end = atan2(to.y - center.y, to.x - center.x)
        // The cap bulges outward: sweep clockwise from the left edge to the right edge.
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
    }
}

func cubic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: CGFloat) -> CGPoint {
    let u = 1 - t
    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
    return CGPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
                   y: a * p0.y + b * p1.y + c * p2.y + d * p3.y)
}

/// One air current in a unit square (y up): a gentle wave from `start` to
/// `end`, optionally rolling into a spiral curl (`curl` > 0 rolls up,
/// < 0 rolls down). The end of the wave is horizontal so the curl continues
/// it smoothly.
struct Current {
    var start: CGPoint
    var end: CGPoint
    var lift: CGFloat           // wave amplitude
    var curl: CGFloat = 0       // curl radius (signed)
    var sweep: CGFloat = 1.55   // curl turn, in full turns… of π (×π radians)
    var tighten: CGFloat = 0.5  // how much the curl radius shrinks
    var width: CGFloat          // peak width
    var tail: CGFloat = 0.10    // width at the thin start, × width
    var tip: CGFloat = 0.55     // width at the end, × width

    func stroke(scale s: CGFloat, offset o: CGPoint, widthBoost: CGFloat) -> TaperedStroke {
        var pts: [CGPoint] = []
        let len = end.x - start.x
        let c1 = CGPoint(x: start.x + len * 0.30, y: start.y + lift)
        let c2 = CGPoint(x: start.x + len * 0.62, y: end.y)
        let waveSamples = 120
        for i in 0...waveSamples {
            pts.append(cubic(start, c1, c2, end, CGFloat(i) / CGFloat(waveSamples)))
        }
        if curl != 0 {
            let up: CGFloat = curl > 0 ? 1 : -1
            let r0 = abs(curl)
            let center = CGPoint(x: end.x, y: end.y + up * r0)
            let theta0: CGFloat = up > 0 ? -.pi / 2 : .pi / 2
            let curlSamples = 140
            for i in 1...curlSamples {
                let u = CGFloat(i) / CGFloat(curlSamples)
                let theta = theta0 + up * sweep * .pi * u
                let r = r0 * (1 - tighten * u)
                pts.append(CGPoint(x: center.x + r * cos(theta), y: center.y + r * sin(theta)))
            }
        }
        // Width profile along arc length: thin tail → full body → softer tip.
        var lengths: [CGFloat] = [0]
        for i in 1..<pts.count {
            lengths.append(lengths[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y))
        }
        let total = lengths.last!
        let w = width * widthBoost
        let widths: [CGFloat] = lengths.map { l in
            let t = l / total
            let rise = smoothstep(0, 0.34, t)
            let fall = 1 - smoothstep(0.55, 1, t) * (1 - tip)
            return w * (tail + (1 - tail) * rise) * fall
        }
        let mapped = pts.map { CGPoint(x: o.x + $0.x * s, y: o.y + $0.y * s) }
        return TaperedStroke(points: mapped, widths: widths.map { $0 * s })
    }
}

func smoothstep(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

/// The three currents of the mark, in a unit square (y up). The app icon and
/// the menu bar glyph share one design; `compact` is the small-size cut
/// (menu bar, 16 and 32 px icon): even weight, rounder and more open curls, wider
/// gaps, so nothing closes up at 16–18 px.
func markCurrents(compact: Bool) -> [Current] {
    if compact {
        return [
            Current(start: CGPoint(x: 0.10, y: 0.62), end: CGPoint(x: 0.62, y: 0.64), lift: -0.02,
                    curl: 0.145, sweep: 1.30, tighten: 0.30, width: 0.09, tail: 0.75, tip: 1.0),
            Current(start: CGPoint(x: 0.02, y: 0.45), end: CGPoint(x: 0.98, y: 0.46), lift: -0.03,
                    width: 0.09, tail: 0.75, tip: 0.85),
            Current(start: CGPoint(x: 0.24, y: 0.28), end: CGPoint(x: 0.68, y: 0.28), lift: 0.015,
                    curl: -0.13, sweep: 1.30, tighten: 0.30, width: 0.09, tail: 0.75, tip: 1.0),
        ]
    }
    return [
        Current(start: CGPoint(x: 0.12, y: 0.66), end: CGPoint(x: 0.66, y: 0.71), lift: -0.035,
                curl: 0.115, sweep: 1.45, tighten: 0.42, width: 0.088, tail: 0.24, tip: 0.62),
        Current(start: CGPoint(x: 0.04, y: 0.47), end: CGPoint(x: 0.96, y: 0.50), lift: -0.05,
                width: 0.088, tail: 0.24, tip: 0.30),
        Current(start: CGPoint(x: 0.22, y: 0.29), end: CGPoint(x: 0.70, y: 0.30), lift: 0.03,
                curl: -0.10, sweep: 1.40, tighten: 0.42, width: 0.078, tail: 0.24, tip: 0.62),
    ]
}

// MARK: - Shapes and color

/// macOS Big Sur-style tile: a rounded rectangle whose corners are
/// superellipse quadrants (continuous curvature into the straight sides).
/// `radius` is the equivalent circular radius (22.37% of the tile on the
/// Apple grid); the curve starts ~1.53× that far from each corner.
func squirclePath(in rect: CGRect, radiusFraction: CGFloat = 0.2237, exponent n: CGFloat = 3.3) -> CGPath {
    let r = rect.width * radiusFraction
    let c = min(r * 1.528, rect.width / 2, rect.height / 2)
    let path = CGMutablePath()
    // Corner centres (where the superellipse quadrants are centred), walking
    // counter-clockwise from bottom-right in y-up space.
    let corners: [(CGPoint, CGFloat)] = [
        (CGPoint(x: rect.maxX - c, y: rect.minY + c), -.pi / 2),  // bottom-right: -90°…0°
        (CGPoint(x: rect.maxX - c, y: rect.maxY - c), 0),         // top-right: 0°…90°
        (CGPoint(x: rect.minX + c, y: rect.maxY - c), .pi / 2),   // top-left
        (CGPoint(x: rect.minX + c, y: rect.minY + c), .pi),       // bottom-left
    ]
    let steps = 90
    var first = true
    for (center, startAngle) in corners {
        for i in 0...steps {
            let t = startAngle + CGFloat(i) / CGFloat(steps) * (.pi / 2)
            let co = cos(t), si = sin(t)
            let x = center.x + c * copysign(pow(abs(co), 2 / n), co)
            let y = center.y + c * copysign(pow(abs(si), 2 / n), si)
            if first { path.move(to: CGPoint(x: x, y: y)); first = false } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
    }
    path.closeSubpath()
    return path
}

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func makeContext(_ px: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)
    return ctx
}

func writePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

// MARK: - App icon

func renderAppIcon(px: Int) -> CGImage {
    let ctx = makeContext(px)
    let S = CGFloat(px)
    // Apple grid: 824/1024 tile centred on the canvas, 100/1024 margin.
    let tile = CGRect(x: S * 100 / 1024, y: S * 100 / 1024, width: S * 824 / 1024, height: S * 824 / 1024)
    let tilePath = squirclePath(in: tile)

    // Soft drop shadow under the tile (inside the margin, like system icons).
    if px >= 64 {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -S * 10 / 1024), blur: S * 22 / 1024, color: rgb(0x000000, 0.30))
        ctx.addPath(tilePath)
        ctx.setFillColor(rgb(0x3A3FD8))
        ctx.fillPath()
        ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Base: deep blue (bottom-left) → violet (top-right).
    let base = CGGradient(colorsSpace: sRGB,
                          colors: [rgb(0x1F3BEF), rgb(0x2B4CFF), rgb(0x6A55FF), rgb(0x8A5CF6)] as CFArray,
                          locations: [0, 0.28, 0.72, 1])!
    ctx.drawLinearGradient(base, start: CGPoint(x: tile.minX, y: tile.minY),
                           end: CGPoint(x: tile.maxX, y: tile.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // Pink warmth from the top-right corner, like the voice glow's hot end.
    let pink = CGGradient(colorsSpace: sRGB, colors: [rgb(0xFF6B9D, 0.80), rgb(0xFF6B9D, 0.0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(pink, startCenter: CGPoint(x: tile.maxX - tile.width * 0.06, y: tile.maxY - tile.height * 0.04), startRadius: 0,
                           endCenter: CGPoint(x: tile.maxX - tile.width * 0.06, y: tile.maxY - tile.height * 0.04), endRadius: tile.width * 0.62,
                           options: [])

    // A cooler pool bottom-left keeps depth.
    let deep = CGGradient(colorsSpace: sRGB, colors: [rgb(0x1530C8, 0.55), rgb(0x1530C8, 0.0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(deep, startCenter: CGPoint(x: tile.minX, y: tile.minY), startRadius: 0,
                           endCenter: CGPoint(x: tile.minX, y: tile.minY), endRadius: tile.width * 0.75, options: [])

    // Gentle top sheen.
    let sheen = CGGradient(colorsSpace: sRGB, colors: [rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0.0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.midY + tile.height * 0.05), options: [])

    // The mark, white, with a soft depth shadow. Small sizes get slightly
    // heavier strokes so the currents don't dissolve.
    let markRect = tile.insetBy(dx: tile.width * 0.13, dy: tile.height * 0.13)
    let boost: CGFloat = px <= 16 ? 1.5 : px <= 32 ? 1.15 : px <= 64 ? 1.12 : 1.0
    let strokes = markCurrents(compact: px <= 32).map {
        $0.stroke(scale: markRect.width, offset: markRect.origin, widthBoost: boost)
    }
    ctx.saveGState()
    if px >= 32 {
        ctx.setShadow(offset: CGSize(width: 0, height: -S * 12 / 1024), blur: S * 26 / 1024, color: rgb(0x10106A, 0.38))
    }
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    for stroke in strokes { ctx.addPath(stroke.path()) }
    ctx.setFillColor(rgb(0xFFFFFF))
    ctx.fillPath()
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    ctx.restoreGState()

    // Hairline inner edge so the tile reads on light and dark backgrounds.
    if px >= 64 {
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.setStrokeColor(rgb(0xFFFFFF, 0.10))
        ctx.setLineWidth(S * 2 / 1024)
        ctx.strokePath()
        ctx.restoreGState()
    }
    return ctx.makeImage()!
}

// MARK: - Menu bar glyph

func renderMenuBarIcon(px: Int) -> CGImage {
    let ctx = makeContext(px)
    let S = CGFloat(px)
    // Fill most of the 18 pt square; the glyph is wide, not tall.
    let inset = S * 0.03
    let rect = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
    // 0.09 × 1.0 × 18 pt ≈ 1.6 pt strokes: ~3.2 px at @2x, ≥ 1.5 px at @1x.
    let boost: CGFloat = 1.0
    for current in markCurrents(compact: true) {
        ctx.addPath(current.stroke(scale: rect.width, offset: rect.origin, widthBoost: boost).path())
    }
    ctx.setFillColor(rgb(0x000000))
    ctx.fillPath()
    return ctx.makeImage()!
}

// MARK: - Main

let args = CommandLine.arguments
let scriptURL = URL(fileURLWithPath: args[0]).standardizedFileURL
let projectDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let assets = projectDir.appendingPathComponent("Assets", isDirectory: true)
var previewDir: URL?
if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
    previewDir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
    try FileManager.default.createDirectory(at: previewDir!, withIntermediateDirectories: true)
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset) }

var rendered: [Int: CGImage] = [:]
func icon(_ px: Int) -> CGImage {
    if let image = rendered[px] { return image }
    let image = renderAppIcon(px: px)
    rendered[px] = image
    return image
}

for base in [16, 32, 128, 256, 512] {
    writePNG(icon(base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(icon(base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let icns = assets.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote \(icns.path)")

writePNG(renderMenuBarIcon(px: 18), to: assets.appendingPathComponent("MenuBarIcon.png"))
writePNG(renderMenuBarIcon(px: 36), to: assets.appendingPathComponent("MenuBarIcon@2x.png"))
print("wrote \(assets.appendingPathComponent("MenuBarIcon.png").path) (+ @2x)")

// README image.
writePNG(icon(256), to: assets.appendingPathComponent("icon-preview.png"))

if let previewDir {
    for px in [16, 32, 64, 128, 256, 512, 1024] {
        writePNG(icon(px), to: previewDir.appendingPathComponent("icon_\(px).png"))
    }
    writePNG(renderMenuBarIcon(px: 18), to: previewDir.appendingPathComponent("menubar_18.png"))
    writePNG(renderMenuBarIcon(px: 36), to: previewDir.appendingPathComponent("menubar_36.png"))
    writePNG(renderMenuBarIcon(px: 288), to: previewDir.appendingPathComponent("menubar_288.png"))
    print("previews in \(previewDir.path)")
}
