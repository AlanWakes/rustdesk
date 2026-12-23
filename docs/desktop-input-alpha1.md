# RustDesk Desktop Input — alpha 1

Experimental Android controlling client, based on RustDesk 1.5.5
(`c8fcee54fa301850cbe22190e0c2dc38ba4f67bf`).

## Scope

- Keep the remote desktop protocol, server, and Windows client unchanged.
- Improve physical mouse/keyboard-cover touchpad input without disabling touchscreen
  input or Android/DeX system gestures.
- Preserve the original RustDesk installation. Experimental application ID:
  `com.carriez.flutter_hbb.desktopinput`.
- ARM64 only for this initial build.

## Attribution and changes

The touchpad changes come from [RustDesk PR #17431](https://github.com/rustdesk/rustdesk/pull/17431)
(Kaze-2715, head `6a8d291b20128f729aec461c44ecae9972ea89eb`), which includes the core hover/press
normalization from [#17423](https://github.com/rustdesk/rustdesk/pull/17423).
The patch is applied to the 1.5.5 tag rather than replacing files wholesale with
the PR branch. Upstream changes already present in 1.5.5 are preserved. Original
RustDesk license and notices remain in effect.

The test workflow is adapted from upstream's `flutter-build.yml` and
`bridge.yml`. It builds only the Android ARM64 app, runs the PR's Flutter
regression test and uploads a test artifact with SHA-256 and package metadata.
No official signing secrets, release publishing, protocol changes, or server
configuration changes are included. Alpha 1 uses the CI debug signature;
a separate installation may need removal before installing a future build
signed with a different key.

## Building

Use branch `experiment/1.5.5-touchpad`. GitHub Actions must be enabled in the fork.
A push to this branch triggers **Experimental Android ARM64**. If Actions were
disabled during the first push, enable them and push a subsequent commit.
Download artifact `rustdesk-desktop-input-alpha1-arm64` after a successful run.
This build is a test client, not an official release.

## Device acceptance checklist

Initial target: Samsung Galaxy Tab S12+, Samsung keyboard cover with touchpad,
Android 17 / One UI 9.0, Samsung DeX, controlling Windows.

- [ ] Cursor follows one-finger hover without pressing the touchpad.
- [ ] One-finger tap and physical left button work correctly.
- [ ] Physical right button opens the Windows context menu (not yet confirmed).
- [ ] Physical left drag selects text and moves windows, and releases correctly.
- [ ] Touchpad tap-to-drag selects text without sending unintended right click.
- [ ] Two-finger scrolling works vertically and horizontally.
- [ ] Screen touch input and three-finger system gestures remain usable.
- [ ] Keyboard and common Windows shortcuts work as before.
- [ ] Switching apps, focus loss and reconnection do not leave buttons stuck.
- [ ] Windowed and fullscreen DeX, scaled view, and session edges work correctly.

The PR author reported real-device tests on Galaxy Tab S9+ / Android 16.
Alpha 1 has not yet been built or tested on the target device. The patch depends
on how the device reports input source, tool type and two-finger gesture classification;
it may not resolve right-click or all gestures. Collect on-device diagnostics if
any checklist item fails. Install the APK only after verifying the build status,
package ID and SHA-256. Do not remove the original RustDesk.
