#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Furcenzo
#
# Regenerates the README screenshots in Assets/screenshots/. The app draws its popover itself with sample apps and
# services (POINTSMAN_SNAPSHOT), so none of this Mac's apps, projects or processes end up in the pictures.
#   ./scripts/screenshots.sh [en|sk]
set -euo pipefail
cd "$(dirname "$0")/.."

LANGUAGE="${1:-en}"
./scripts/build-app.sh >/dev/null
OUT="Assets/screenshots"
[[ "$LANGUAGE" == en ]] || OUT="$OUT/$LANGUAGE"
env POINTSMAN_SNAPSHOT="$PWD/$OUT" "build/Pointsman Dev.app/Contents/MacOS/Pointsman" -AppleLanguages "($LANGUAGE)" -AppleLocale "$([[ $LANGUAGE == sk ]] && echo sk_SK || echo en_US)" \
    >/dev/null 2>&1
ls "$OUT"/popover-*.png
