// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Darwin
import Foundation

/// The macOS quarantine flag (`com.apple.quarantine`) that downloads get. Gatekeeper refuses to open a
/// quarantined app that isn't notarized, e.g. one installed from a Homebrew tap or a zip.
public enum Quarantine {
    public static let attribute = "com.apple.quarantine"

    /// Whether the bundle itself carries the flag (Gatekeeper checks the bundle; the files inside get it too).
    public static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, attribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// Arguments for /usr/bin/xattr that remove the flag from the bundle and everything in it.
    public static func removeArguments(appURL: URL) -> [String] {
        ["-dr", attribute, appURL.path]
    }
}

/// What `codesign -dvv` says about an app's signature.
public struct CodeSignature: Sendable, Equatable {
    public var identifier: String?
    /// The certificate chain, signing certificate first (empty for an ad-hoc signature).
    public var authorities: [String] = []
    public var teamID: String?
    public var adhoc = false

    public init(identifier: String? = nil, authorities: [String] = [], teamID: String? = nil, adhoc: Bool = false) {
        self.identifier = identifier
        self.authorities = authorities
        self.teamID = teamID
        self.adhoc = adhoc
    }

    /// Parses the `key=value` lines `codesign -dvv` writes to standard error.
    public init(codesignOutput: String) {
        for line in codesignOutput.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals]
            let value = String(line[line.index(after: equals)...])
            switch key {
            case "Identifier": identifier = value
            case "Authority": authorities.append(value)
            case "TeamIdentifier": teamID = value == "not set" ? nil : value
            case "Signature": if value == "adhoc" { adhoc = true }
            default: break
            }
        }
    }

    /// Who signed it: the signing certificate's name, nil for an ad-hoc signature.
    public var signer: String? { authorities.first }
}
