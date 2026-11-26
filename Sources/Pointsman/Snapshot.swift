// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import PointsmanCore
import SwiftUI

/// README screenshots (scripts/screenshots.sh): the popover drawn by the app itself with sample apps and services,
/// so none of this Mac's apps, projects or processes end up in the pictures.
@MainActor enum Snapshot {
    static func render(controller: Controller, to folder: URL) {
        let projects = URL(fileURLWithPath: "/Users/sample/Developer")
        func app(_ name: String, _ id: String) -> ManagedApp {
            let folder = projects.appending(path: name.replacingOccurrences(of: " ", with: ""))
            return ManagedApp(name: name, releaseBundleID: "com.example.\(id)", devBundleID: "com.example.\(id).dev",
                              folder: folder, devAppURL: folder.appending(path: "build/\(name) Dev.app"),
                              buildCommand: "./scripts/run.sh", tccServices: [])
        }
        let built = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 41))
        controller.showSample([
            AppRow(sample: app("Clipboard Keeper", "clipboard"), release: "2.0.3", devBuilt: built, gitHash: "9c1e2fa",
                   running: [.release]),
            AppRow(sample: app("Ledger", "ledger"), release: "1.4.0", devBuilt: built, gitHash: "4b7d0c3",
                   running: [.dev]),
            AppRow(sample: app("Sketchpad", "sketchpad"), release: "3.1.0", devBuilt: built, gitHash: "e02a9b1",
                   running: [.release, .dev]),
            AppRow(sample: app("Weather Bar", "weatherbar"), release: "0.9.2", devBuilt: nil, gitHash: nil,
                   running: []),
        ])
        let mb: UInt64 = 1024 * 1024
        let colima = ServiceDefinition(id: "colima", name: "Colima (Docker VM)", stop: "colima stop")
        let database = ServiceDefinition(id: "db", name: "Shop database", container: "shop-postgres")
        let api = ServiceDefinition(id: "api", name: "Shop API", port: 3000)
        let simulators = ServiceDefinition(id: "simulators", name: "iOS Simulators", start: "open -a Simulator")
        controller.services.showSample([
            ServiceRow(id: "c", kind: .configured(colima), name: colima.name, running: true, memory: 2_150 * mb),
            ServiceRow(id: "d", kind: .configured(database), name: database.name, detail: "shop-postgres",
                       running: true, memory: 96 * mb, memoryInVM: true),
            ServiceRow(id: "a", kind: .configured(api), name: api.name, detail: ":3000", running: true,
                       memory: 142 * mb),
            ServiceRow(id: "s", kind: .configured(simulators), name: simulators.name, running: false),
            ServiceRow(id: "n", kind: .server(pid: 0), name: "node", detail: ":5173 · ~/Developer/Website",
                       running: true, memory: 88 * mb),
        ])
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = AppsView(controller: controller, services: controller.services, store: controller.store)
                .background(Color(nsColor: .windowBackgroundColor))
            let hosting = NSHostingView(rootView: view)
            hosting.appearance = NSAppearance(named: appearance)
            let size = hosting.fittingSize
            hosting.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = hosting.appearance
            window.contentView = hosting
            window.orderFront(nil)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            window.orderOut(nil)
            try? bitmap.representation(using: .png, properties: [:])?
                .write(to: folder.appending(path: "popover-\(name).png"))
        }
    }
}
