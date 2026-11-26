// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation

/// The Info.plist of an app bundle on disk, read fresh on every call.
///
/// `Bundle(url:)` is cached by path for the life of the process, including its info dictionary, so after an app
/// is replaced (e.g. `brew upgrade`) it keeps returning the old version. Reading the file directly avoids that.
public struct BundleInfo: Sendable, Equatable {
    public var bundleID: String?
    public var name: String?
    public var version: String?
    public var build: String?

    public init(bundleID: String? = nil, name: String? = nil, version: String? = nil, build: String? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.build = build
    }

    /// Reads `<app>/Contents/Info.plist` (nil when it is missing or not a property list).
    public init?(appURL: URL) {
        let plist = appURL.appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        bundleID = info["CFBundleIdentifier"] as? String
        name = info["CFBundleName"] as? String
        version = info["CFBundleShortVersionString"] as? String
        build = info["CFBundleVersion"] as? String
    }
}
