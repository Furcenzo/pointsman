// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo
//
// Draws the Pointsman app icon as a 1024 × 1024 PNG: a railway switch (points) on a signal-green rounded square –
// one track goes straight on, the other branches off, like switching between a release and a development build.
// Run via scripts/make-icon.sh (`swift scripts/icon/AppIcon.swift <output.png>`), which also builds the .icns.

import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Background: macOS icon shape (824 pt body on a 1024 canvas) with a soft shadow.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
shadow.shadowColor = color(0x000000, 0.3)
shadow.set()
color(0x1E6B4C).setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: color(0x2F8F66), ending: color(0x134A34))!.draw(in: shape, angle: -90)

// The tracks, clipped to the icon body.
NSGraphicsContext.saveGraphicsState()
shape.addClip()

/// Points along a cubic Bézier curve with the unit normal at each point.
func samples(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p3: CGPoint, count: Int = 400) -> [(CGPoint, CGVector)] {
    (0...count).map { step in
        let t = CGFloat(step) / CGFloat(count), u = 1 - t
        let point = CGPoint(
            x: u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p3.x,
            y: u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p3.y)
        let dx = 3 * u * u * (c1.x - p0.x) + 6 * u * t * (c2.x - c1.x) + 3 * t * t * (p3.x - c2.x)
        let dy = 3 * u * u * (c1.y - p0.y) + 6 * u * t * (c2.y - c1.y) + 3 * t * t * (p3.y - c2.y)
        let length = max(sqrt(dx * dx + dy * dy), 0.001)
        return (point, CGVector(dx: -dy / length, dy: dx / length))
    }
}

let gauge: CGFloat = 124
let center: CGFloat = 390
let start = CGPoint(x: center, y: 40)
let straight = samples(start, CGPoint(x: center, y: 400), CGPoint(x: center, y: 700), CGPoint(x: center, y: 1000))
let branch = samples(start, CGPoint(x: center, y: 420), CGPoint(x: 540, y: 640), CGPoint(x: 900, y: 990))
let tieOverhang: CGFloat = 50
/// Where the branch is this far from the straight track, it gets its own sleepers.
let apart = gauge + 2 * tieOverhang + 30

func branchOffset(atY y: CGFloat) -> CGFloat {
    let nearest = branch.min { abs($0.0.y - y) < abs($1.0.y - y) }!
    return nearest.0.x - center
}

func tie(_ a: CGPoint, _ b: CGPoint) {
    let path = NSBezierPath()
    path.move(to: a)
    path.line(to: b)
    path.lineWidth = 34
    path.lineCapStyle = .round
    color(0x7A4E2C).setStroke()
    path.stroke()
}

let spacing: CGFloat = 74
// Straight track: long shared sleepers where the branch still runs close (as in a real switch).
for y in stride(from: CGFloat(60), through: 1000, by: spacing) {
    let offset = branchOffset(atY: y)
    let right = offset < apart ? offset + gauge / 2 + tieOverhang : gauge / 2 + tieOverhang
    tie(CGPoint(x: center - gauge / 2 - tieOverhang, y: y), CGPoint(x: center + right, y: y))
}
// Branch: its own sleepers, at right angles to it, once it is clear of the straight track.
var travelled: CGFloat = 0
for index in 1..<branch.count {
    let (a, _) = branch[index - 1], (b, normal) = branch[index]
    travelled += hypot(b.x - a.x, b.y - a.y)
    guard travelled >= spacing, b.x - center >= apart else { continue }
    travelled = 0
    let half = gauge / 2 + tieOverhang
    tie(CGPoint(x: b.x - normal.dx * half, y: b.y - normal.dy * half),
        CGPoint(x: b.x + normal.dx * half, y: b.y + normal.dy * half))
}

func rails(_ track: [(CGPoint, CGVector)], tone: NSColor) {
    for side: CGFloat in [-1, 1] {
        let path = NSBezierPath()
        for (index, (point, normal)) in track.enumerated() {
            let p = CGPoint(x: point.x + normal.dx * gauge / 2 * side, y: point.y + normal.dy * gauge / 2 * side)
            if index == 0 { path.move(to: p) } else { path.line(to: p) }
        }
        path.lineWidth = 26
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color(0x0B2E20, 0.45).setStroke()
        let shadowPath = path.copy() as! NSBezierPath
        shadowPath.transform(using: AffineTransform(translationByX: 0, byY: -8))
        shadowPath.stroke()
        tone.setStroke()
        path.stroke()
    }
}

rails(straight, tone: color(0xD9E2DC))
rails(branch, tone: color(0xFFC94A))
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
