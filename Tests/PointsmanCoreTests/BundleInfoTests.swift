// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation
import Testing
@testable import PointsmanCore

@Suite struct BundleInfoTests {
    private func writeInfo(_ info: [String: Any], to app: URL) throws {
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
    }

    @Test func readsFreshVersionAfterReplacement() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "BundleInfoTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appending(path: "Sample.app")

        try writeInfo(["CFBundleIdentifier": "com.example.sample", "CFBundleName": "Sample",
                       "CFBundleShortVersionString": "0.1.1", "CFBundleVersion": "11"], to: app)
        #expect(BundleInfo(appURL: app) == BundleInfo(bundleID: "com.example.sample", name: "Sample",
                                                      version: "0.1.1", build: "11"))

        // Replace the whole app, like `brew upgrade` does.
        try FileManager.default.removeItem(at: app)
        try writeInfo(["CFBundleIdentifier": "com.example.sample", "CFBundleShortVersionString": "0.3.0",
                       "CFBundleVersion": "30"], to: app)
        let info = BundleInfo(appURL: app)
        #expect(info?.version == "0.3.0")
        #expect(info?.build == "30")
        #expect(info?.name == nil)
    }

    @Test func missingPlistIsNil() {
        #expect(BundleInfo(appURL: URL(fileURLWithPath: "/nonexistent/Nothing.app")) == nil)
    }
}
