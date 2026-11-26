// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit

/// The menu bar icon: a railway switch (points), with a dot in the corner while a development build runs.
/// Stays a template image (one colour), so it follows the menu bar's light and dark appearance.
enum StatusIcon {
    static func image(devRunning: Bool) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Pointsman")?
            .withSymbolConfiguration(configuration) else { return NSImage() }
        guard devRunning else {
            symbol.isTemplate = true
            return symbol
        }
        let size = NSSize(width: symbol.size.width + 4, height: max(symbol.size.height, 16))
        let image = NSImage(size: size, flipped: false) { rect in
            let symbolRect = NSRect(x: 0, y: (rect.height - symbol.size.height) / 2,
                                    width: symbol.size.width, height: symbol.size.height)
            symbol.draw(in: symbolRect)
            // Cut a ring around the dot so it stands apart from the symbol.
            let dot = NSRect(x: rect.width - 7, y: rect.height - 7, width: 7, height: 7)
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Pointsman"
        return image
    }
}
