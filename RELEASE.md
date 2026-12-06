# Release Control Hand

The stable release is built on GitHub’s hosted macOS runner. GitHub Releases provides the Apple Silicon ZIP, SHA-256 checksum, and signed Sparkle feed. GitHub Pages builds the product site from `docs/` and uses the app’s own hand icon.

- [Stable downloads](https://github.com/EthanSK/control-hand/releases/latest)
- [Stable Sparkle appcast](https://github.com/EthanSK/control-hand/releases/latest/download/appcast.xml)
- [Control Hand website](https://ethansk.github.io/control-hand/)

## Publish

1. Choose a new marketing version and a higher integer build number in `Info.plist`. Run `scripts/test.sh` and `scripts/build.sh` on Apple Silicon. Verify the version in the window and the existing gesture and camera settings.
2. Make sure the repository’s Actions secrets contain the Developer ID certificate and password, Apple account and notarization credential for the signing team, and the stable Sparkle signing key. Keep the same bundle ID and signing team so existing installations can update. Keep all private keys and credentials in the approved credential stores.
3. Dispatch **Publish signed app** from `main`. It checks the version, runs the tests, signs the app with Developer ID, waits for Apple notarization, staples the result, and signs the final ZIP and appcast with Sparkle. It downloads and verifies the draft release assets before making the release latest.
4. Verify the download and appcast from a signed-out client. Verify the checksum, bundle signature, stapled ticket, minimum system version, and version/build in the downloaded app. Verify the **Website** workflow deployed the exact Pages revision and its Download button reaches the stable ZIP.
5. Update a previous signed Control Hand installation through **Check for Updates…**. Confirm the new installed version, login registration, and retained camera selection. When a camera was active for the update, confirm it resumes with the previous settings and delivers fresh frames. When stopped before updating, confirm it stays off.

The public site and release contain the source and release assets only. Test recordings, diagnostic traces, credentials, and local camera configuration stay out of the repository and release.
