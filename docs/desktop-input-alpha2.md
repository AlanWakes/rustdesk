# RustDesk Controller Only — Alpha 2

Based on the [Alpha 1](desktop-input-alpha1.md) experiment, upstream RustDesk 1.5.5 and Kaze-2715's touchpad fix (PR #17431). The original Alpha 1 stays on `experiment/1.5.5-touchpad`.

This is a least-privilege Android controlling client. It cannot offer the tablet for remote control. It does not merely hide the host controls: the Android receiving service, AccessibilityService, screen projection activity, floating host window, boot receiver, microphone and playback-capture code and their JNI call sites have been removed from the Android app. The core rendezvous start path is guarded for Android; incoming registration, direct listener and LAN listener are not started, regardless of the user option. The Flutter UI reports outgoing-only mode, and host-service requests are refused.

## Preserved

- Outgoing remote desktop connections, physical touchpad, keyboard and touchscreen.
- Remote audio playback, text chat, clipboard and document/file transfer. Local microphone and two-way voice calls are not provided in this first controller-only test.
- Existing server configuration options and protocol compatibility; no changes to encryption or authentication.
- Same experimental package ID as Alpha 1 (`com.carriez.flutter_hbb.desktopinput`), distinct from the original RustDesk. The label is `RustDesk Controller Only`. Android signing still uses the debug key from the CI runner; separate CI keys may require replacing a prior experimental installation.

## Build and verification

The ARM64 workflow on `experiment/controller-only` compiles the patched code, runs the trackpad regression tests, verifies the APK signature and package identity, and inspects the final merged AndroidManifest.xml. It fails if the package declares the host-specific permissions or components listed in the workflow. Artifacts include the APK, a SHA-256 checksum, badging and manifest inspection. The APK is an experimental test build, not an official release or a Google-reviewed binary. Do not disable or bypass Play Protect. If it is still blocked, investigate the remaining permissions and use the developer review/appeal channel.

## Acceptance

1. Confirm normal installation with device protections enabled.
2. Connect to your own Windows machine and verify the Alpha 1 input checklist: hover/absolute pointer, tap, right click, drag, two-finger scroll, touchscreen, keyboard and three-finger system gestures.
3. Verify remote audio playback, text chat, file transfers and clipboard.
4. Confirm no Share Screen, Android host controls or AccessibilityService appear; confirm it cannot be connected to as a receiving device.
5. Check that the normal RustDesk app remains intact.
