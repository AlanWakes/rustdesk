# RustDesk Controller Only — Alpha 3

Experimental follow-up to [Alpha 2](desktop-input-alpha2.md). Alpha 2 remains unchanged on `experiment/controller-only`.

## Cursor behavior on Android
- Standard absolute mouse/trackpad control displays the local system cursor immediately.
- The existing **Show remote cursor** session option independently enables the remote cursor overlay for physical mouse input.
- Touchscreen-only interaction still renders the remote control cursor; relative mouse mode still hides the system cursor.
- A cursor embedded in the remote video (for example on certain Wayland hosts) cannot be removed by this overlay switch. The native local cursor is not a copy of the peer's I-beam/resize cursor shape.

## Touchpad behavior
- A classified single-finger virtual-mouse contact without a native button mask is pointer hover, not a timed right click or artificial left press.
- A reported real button press during a contact begins a mouse press; release/cancel ends it. No timer is used to infer button presses.
- Two-finger swipes stay on the existing Flutter pan path; actual touchscreen input is not normalized.
- The routing change is an experimental hypothesis for the reported Samsung DeX long-hold freeze. The exact device event stream is not yet captured. A late two-finger classification starts the pan at the first classified position; the initial unclassified delta is not replayed. A tap-to-drag which never reports a native button press is not synthesized.

For further troubleshooting, optional local metadata-only logs can be enabled using ADB:
```sh
adb shell setprop log.tag.RustDeskTouchpad DEBUG
adb logcat -s RustDeskTouchpad:D
```
Only eligible touchpad action/classification, button mask and route are logged, never coordinates, keystrokes, clipboard contents or connection information. Use `adb shell setprop log.tag.RustDeskTouchpad INFO` to stop these diagnostic logs.

## Acceptance checklist on Samsung DeX
1. Local cursor stays visible within the remote canvas and outside the app; the **Show remote cursor** option toggles the remote overlay.
2. Hover/absolute pointer movement, short tap, physical left/right clicks and physical left drag work.
3. Two-finger vertical/horizontal scrolling still works; system three-finger gestures still work.
4. Hold your finger on the touchpad and move it: pointer movement should continue without a spurious right click. If the device reports a real press during the gesture, the resulting drag should work.
5. On release the peer cursor does not remain frozen or jump to catch up; touchscreen-only mode and physical keyboard continue working.
6. Verify normal install with Play Protect enabled. Controller-only restrictions, package ID and APK manifest checks are unchanged from Alpha 2. CI still uses a runner debug signing key, so an update from Alpha 2 might require uninstalling the old experimental APK if the signatures differ.

CI runs standalone native router tests and Flutter trackpad and cursor tests, builds the ARM64 APK, verifies its signature and manifest and generates SHA-256 checksums. Device behavior must still be verified manually.
