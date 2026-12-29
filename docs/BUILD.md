# Build, test, and release

## Requirements

- macOS 14 or later. macOS 27 is the primary target; compatibility with every macOS 14+ release has not been verified yet.
- Apple Silicon (arm64). `build-app.sh` builds an arm64 app with the currently selected Xcode toolchain and does not change the SDK.
- Select an Xcode toolchain with Swift 6.2 or later through `xcode-select`. All four targets use Swift 6 language mode.
- Network access on the first build so SwiftPM can fetch the Sparkle 2.9.6 dependency (and for publishing with `gh`).
- For publishing updates, the local Sparkle signing key `cn.webhub.updates` in the Keychain. Back it up: losing it prevents signing updates for existing installations.

## Build the app

Run `sh scripts/build-app.sh` in the project directory to create `dist/DockHover.app`. After packaging, if DockHover is running, the script quits the old instance and reopens the new app automatically.

The build reads `CFBundleShortVersionString` from `Resources/Info.plist`. Set `DOCKHOVER_VERSION` to override it for a build. Increment the minor version for features and the patch version for fixes. Packaging requires matching English and Chinese resources in the SwiftPM bundle.

## Install and run

Double-click the app to launch it, or move it to Applications. DockHover does not occupy a Dock icon; its entry point is in the menu bar. The first launch opens the permissions pane. After granting access, hover a running app in the Dock to preview its windows. The preview also works while the settings window stays open. If screen recording does not take effect immediately, quit and reopen DockHover.

## Test

Run `sh scripts/test.sh` for Swift Testing. The tests do not request permissions, control other apps, or capture the screen.

## Diagnostics

Diagnostics are available with `dist/DockHover.app/Contents/MacOS/DockHover --diagnose`. The command reports the system version and permission status, and never prints window titles, screenshots, or user data.

## Signing and distribution

Bundles use a fixed ad hoc designated requirement so app updates keep the same macOS identity, and they are not Developer ID signed or notarized. They are intended for local development and testing.

## Release checklist

1. Update both `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` to `X.Y.Z`.
2. Run `sh scripts/test.sh` and confirm all tests pass.
3. Run `sh scripts/build-app.sh`; verify `dist/DockHover.app/Contents/Info.plist` reports `X.Y.Z`.
4. Commit the version bump as `Release DockHover X.Y.Z`.
5. Create an annotated tag: `git tag -a vX.Y.Z -m "Release DockHover X.Y.Z"`.
6. Push the commit and tag: `git push origin main` and `git push origin vX.Y.Z`.
7. Write the release notes to `release-notes/X.Y.Z.md`, with English and Simplified Chinese sections marked by `【English】` and `【简体中文】` (English first). Use `{{RELEASE_URL}}` where a link to the release page should appear; the script substitutes `https://github.com/luckalphie/DockHover/releases/tag/vX.Y.Z`. Run `sh scripts/prepare-update.sh`. It fails if `dist/update-X.Y.Z` already exists. The script creates `DockHover-X.Y.Z.zip` and a signed `appcast.xml` in `dist/update-X.Y.Z/`, embedding the Markdown notes into the appcast so Sparkle shows them in the update dialog; the app filters the embedded sections down to its current language. The app reads `appcast.xml` from the latest GitHub Release; automatic checks stay disabled, and **Check for Updates…** starts a manual check.
8. Create the GitHub Release and upload both assets:

   ```sh
   gh release create vX.Y.Z \
     --title "DockHover X.Y.Z" \
     --notes-file <release-notes.md> \
     dist/update-X.Y.Z/DockHover-X.Y.Z.zip \
     dist/update-X.Y.Z/appcast.xml
   ```

   Use the same file for `<release-notes.md>`.
9. Verify the release page lists `DockHover-X.Y.Z.zip` and `appcast.xml`, and that the `enclosure` URL in `appcast.xml` points to `https://github.com/luckalphie/DockHover/releases/download/vX.Y.Z/DockHover-X.Y.Z.zip` with a `sparkle:edSignature`, and that `description sparkle:format="markdown"` contains the release notes.
