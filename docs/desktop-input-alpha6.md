# RustDesk Controller Only — Alpha 6

Alpha 6 starts from the permanently signed, device-tested Alpha 5
(`release/alpha5-signed`, ARM64 APK versionCode 2078). The Alpha 5 native
single-contact drag router is unchanged.

## Three input modes on Android

The existing input-mode toolbar button opens a menu. The new **Keyboard and
touchpad** option is the default for non-Android peers in this fork. The other
two options are **Touch mode** (direct screen input) and **Screen mouse mode**
(the classic touch emulation). They retain the previous saved touch setting
and can be selected without reconnecting. The desktop mode does not display the
classic floating mouse controls. Physical mouse events stay on the pointer
path; the touchscreen recognizers remain mounted and restricted to touch/stylus
devices on Android. Desktop mode uses direct touch as its screen fallback.
Android-peer sessions keep their existing mode.

## Pinch and Ctrl

The new mode handles classified Android 14+ touchpad pinch events separately
from mouse drag and two-finger scroll. The native dispatcher uses the Android
incremental pinch-scale axis (including batched historical samples); if absent,
it uses changes in the two-pointer span. The screen-position anchor and factors
are transient, internal app data, never recorded in diagnostics. The gesture
is forwarded only to the active remote page, which checks the canvas bounds,
focus/overlays and connection state. Local zoom uses the same CanvasModel scaling
function as screen pinch; Ctrl held at gesture start selects ordinary remote
Ctrl+wheel zoom. Each step carries a Ctrl flag without synthesizing persistent
key-down events; release mid-gesture stops it. The remote application determines
what Ctrl+wheel does. Scale direction and sensitivity still need physical device
testing.

Android trackpad/wheel messages now carry the active modifiers per event.
The native Activity reports Ctrl state, and the Flutter keyboard state is also
checked, so a local FocusNode change does not by itself remove Ctrl from messages.
The canvas requests keyboard focus on mouse-down and pan start when appropriate.
Modified pan gestures do not create post-release inertia, and pure Android pans
do not send an extra scale-end message to the peer. The ordinary unmodified pan
route is unchanged.

The optional native diagnostic trace now includes the Ctrl/window-focus booleans
on handled contacts and a pinch route name (begin, axis/span update, no delta,
end). No characters, other keys, coordinates, scale values, device identifiers,
session data or screen contents are recorded.

## Tests

The standalone Java tests cover the existing contact routing, bounded trace,
and pinch span fallback. Flutter regression tests cover the selected touch device
kinds and continued touch scaling after mouse use, incremental wheel detents,
and explicit per-event modifiers. The Android APK and Flutter tests are built in
GitHub Actions with the existing signing environment. The actual Samsung DeX
device test is still required.

## Device check

- Install the signed APK over Alpha 5.
- Open the session toolbar input-mode menu; select each mode in turn without reconnecting.
- Test actual screen taps, drags and pinch while the keyboard is connected;
  disconnect/reconnect the keyboard without restarting and repeat.
- In Keyboard and touchpad mode, test ordinary hover, two-finger scroll, physical
  buttons and Alpha 5's long hold/drag.
- In a remote browser, keep Ctrl held across two or more separate scroll gestures;
  release Ctrl and verify normal scrolling. Retest Ctrl+A/C/V, Shift+arrows, Ctrl+click.
- Pinch/unpinch on the touchpad: local image zoom without Ctrl, remote browser zoom
  with Ctrl. Check the cursor anchor, speed, direction, and that release stops zoom.
- If an issue remains, export a short diagnostic trace focused on that gesture.
