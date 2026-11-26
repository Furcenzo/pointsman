// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import AppKit
import SwiftUI

@main
struct PointsmanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = Controller()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let folder = ProcessInfo.processInfo.environment["POINTSMAN_SNAPSHOT"] {
            Snapshot.render(controller: controller, to: URL(fileURLWithPath: folder))
            NSApp.terminate(nil)
            return
        }
        controller.start()
    }
}
