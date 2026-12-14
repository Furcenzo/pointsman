# Changelog

User-facing changes in each release. `scripts/release.sh <version> --publish` copies the section of that
version into the GitHub Release notes, so add a section before publishing.

## Unreleased

- Apps that macOS has quarantined (downloaded, not notarized, so Gatekeeper won't open them) are marked in the
  list; *Remove Quarantine and Open* checks the code signature, removes the quarantine and starts the app in
  one click.

## 0.1.1

- The release version shown for an app is now read fresh from disk, so it is correct right after the app
  is updated (e.g. `brew upgrade`) without restarting Pointsman.

## 0.1.0

- First version: a menu bar list of your apps with Release/Dev status and one-click switching between the
  installed release and the development build.
- Apps from mac-app-kit projects in the project folders you choose, and any other app added in Settings
  (with the newest Xcode build from DerivedData as its development build).
- Confirm Before Quitting per app; Reset Release/Dev Permissions.
- Dev Services: Colima, OrbStack, Docker containers, local servers and iOS simulators with their state and
  memory; start and a clean stop. Your own services in Settings.
