// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Furcenzo

import Foundation

/// Reads the `KEY="value"` lines of a mac-app-kit `app.conf` without running zsh.
public enum AppConf {
    /// Plain assignments only: `KEY="value"`, `KEY='value'` or `KEY=value`, each optionally followed by a comment.
    /// Anything else (comments, empty lines, shell code) is skipped.
    public static func parse(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.drop(while: { $0 == " " || $0 == "\t" })
            guard let equals = line.firstIndex(of: "="), !line.hasPrefix("#") else { continue }
            let key = String(line[..<equals])
            guard let first = key.first, first.isLetter || first == "_",
                  key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { continue }
            values[key] = value(line[line.index(after: equals)...])
        }
        return values
    }

    private static func value(_ rest: Substring) -> String {
        guard let quote = rest.first, quote == "\"" || quote == "'" else {
            return String(rest.prefix(while: { $0 != " " && $0 != "\t" && $0 != "#" }))
        }
        var result = ""
        var escaped = false
        for character in rest.dropFirst() {
            if escaped { result.append(character); escaped = false; continue }
            if character == "\\" && quote == "\"" { escaped = true; continue }
            if character == quote { break }
            result.append(character)
        }
        return result
    }
}
