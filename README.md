# Pointsman

<img src="Assets/AppIcon.png" alt="Pointsman icon" width="128" align="right">

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

A menu bar app for developers of Mac apps. It shows which of your apps run as the **installed release** and which
as the **development build**, and switches between them with one click. It also shows the development services
that eat memory in the background – the Docker VM, containers, local servers, iOS simulators – and stops them
cleanly.

Available in English and Slovak (follows the macOS language setting).

<p align="center">
  <img src="Assets/screenshots/popover-light.png" alt="Pointsman with four sample apps and their development services" width="49%">
  <img src="Assets/screenshots/popover-dark.png" alt="The same in dark mode" width="49%">
</p>

The screenshots show sample apps and services; they are drawn by the app itself (`scripts/screenshots.sh`).

## Features

- **Release or Dev at a glance** – a coloured dot and label per app (Release, Dev, Both), the release version,
  when the development build was built and the project's git commit. The menu bar icon gets a dot while a
  development build runs.
- **One-click switch** – quits the running build (asks before force quitting) and starts the other one.
  Also: start either build, quit, show in Finder, *Build* (opens the Terminal with the project's build command).
- **Confirm Before Quitting** per app, for apps whose windows hold work you don't want to lose.
- **Reset Permissions** – quits the app, resets its privacy permissions (`tccutil reset`), opens System Settings
  and starts it again: the fix when macOS keeps a permission that no longer matches the signature of a new build.
- **Remove Quarantine and Open** – an app that isn't notarized (e.g. installed from a Homebrew tap) gets the
  macOS quarantine flag and Gatekeeper refuses to open it. The app's row says so, and one click checks its code
  signature (`codesign --verify`, the signer is in the button's tooltip), removes the flag
  (`xattr -dr com.apple.quarantine`, your own user only, never with sudo) and opens it. Only for the apps in the
  list, and nothing changes when the signature isn't valid.
- **Dev Services** – what runs and how much memory it takes: Colima, OrbStack, Docker containers, local servers
  (node, python… listening on a port) and iOS simulators. *Stop* uses the service's own stop command, `docker stop`
  or SIGTERM, stops what needs the service first and the Docker VM after its last container; a force quit
  (SIGKILL) only after asking. Your own services (a database container, an API server) are added in Settings.
- Pointsman can switch itself too: it starts the other build first, then quits.
- No Accessibility permission, no network access, nothing runs with `sudo`.

## Which apps it finds

**Project folders** (Settings → General): Pointsman reads `app.conf` of projects that use
[mac-app-kit](https://github.com/Furcenzo/mac-app-kit) – a folder with an `app.conf`, or a folder whose subfolders
have one. From it:

- release = the app with `BUNDLE_ID` that macOS knows outside the project (`/Applications` first),
- development build = `build/<APP_NAME> Dev.app` with the bundle ID `<BUNDLE_ID>.dev`
  (or `<DEV_INSTALL_DIR>/<APP_NAME> Dev.app` when `app.conf` sets `DEV_INSTALL_DIR`),
- *Build* runs `./scripts/run.sh` in the project; with `RUN_QUITS_INSTALLED=1` the two builds never run together.

**Any other app** (Settings → Apps → +): choose the installed app, then optionally the development build, a
different bundle ID of the development build, the project folder and its build command. Without a development
build path Pointsman uses the newest Xcode build with that bundle ID in DerivedData – handy for an Xcode project
whose Debug build has the same bundle ID as the release.

## Dev services

Settings → Services lists them. Each service may have:

| Field | Meaning |
| --- | --- |
| Check | Shell command, exit status 0 = running |
| Start, Stop | Shell commands (*Start in Terminal* for a server that runs in the foreground) |
| Port | A server listening on it: running, memory and stop (SIGTERM) without any command |
| Container | A Docker container: running, memory (`docker stats`) and `docker stop` without any command |
| Processes | `pgrep -f` pattern of its processes, for the memory |
| Needs | Another service started before this one and stopped after it when its *In use* check fails |
| Available | Exit status 0 = installed on this Mac; otherwise the service is not listed |

Commands run with `zsh -lc` as you, in the service's folder. Example: a project database in Colima – Container
`shop-postgres`, Start `docker compose up -d --wait`, Stop `docker compose down`, Folder the project,
Needs *Colima*. The settings are stored in `~/Library/Application Support/Pointsman/` (`services.json`,
`extra-apps.json`) and can also be edited there.

## Download

Install it with [Homebrew](https://brew.sh): `brew install --cask furcenzo/tap/pointsman`, or download the zip
from [Releases](https://github.com/Furcenzo/pointsman/releases) and move `Pointsman.app` to **/Applications**.
The app is not notarized by Apple: on the first launch open **System Settings → Privacy & Security** and click
**Open Anyway**. Requires macOS 15 or later.

## Building

Requires Xcode 16 or later (or the Swift 6 toolchain).

```sh
swift build && swift test
./scripts/build-app.sh      # "build/Pointsman Dev.app"
./scripts/run.sh [sk|en]    # build and start it
./scripts/screenshots.sh    # README screenshots with sample data
```

`scripts/` comes from [mac-app-kit](https://github.com/Furcenzo/mac-app-kit), the shared scripts of the
author's Mac apps; the settings of this app are in `app.conf`.

## Contributing

Issues and pull requests are welcome.

## License

GPL-3.0-or-later – see [LICENSE](LICENSE). Copyright (C) 2026 Furcenzo.
