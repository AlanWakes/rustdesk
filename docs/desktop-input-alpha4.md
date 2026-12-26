# RustDesk Controller Only — Alpha 4 diagnostic build

Alpha 4 is based on the tested and permanently signed Alpha 3 (actual Android versionCode 2074). The stable signed Alpha 3 source is retained on `release/alpha3-signed`. Alpha 4 intentionally does **not** change the pointer routing, cursor, scroll or button behavior.

## On-device trace

Open **Settings → Touchpad diagnostics** (Russian: «Настройки → Диагностика тачпада»). Click **Start recording**, go back to the main screen, connect to a remote desktop and reproduce the gestures. Return, choose **Stop**, then **Save report** (Android system document picker) or **Copy**. The saved plain-text report can be attached for analysis; the preview shows only the most recent 120 groups and the exported report includes all retained groups.

The native logger is explicitly opt-in, off by default, and holds data only in process memory until explicit export. It records MotionEvent metadata within the app (including touch-screen events that may be relevant to misclassified touchpad contacts): relative time and contact age, source and tool types, pointer count, action and action button, button mask, Android classification, history count, device source capabilities and dispatch/routing decision. No coordinates, axis movement, pressure, keystrokes, device names/IDs, clipboard/session data or screen content are collected. It does not upload anything. There is no new Android permission or host service. It stops at 3 minutes, coalesces similar adjacent events and retains up to 1024 groups, counting discarded older events. If the app process is terminated, unsaved data is lost. Diagnostic failures never change the input path.

## Suggested capture

1. Start a fresh trace.
2. Connect to a Windows session and make a single tap; pause two seconds.
3. Double tap without holding; pause.
4. Hold one finger as for Samsung's native drag gesture, then move; pause.
5. Double tap and keep the second contact down, then move; pause.
6. Press the physical left button and drag as the known-good comparison; pause.
7. Disconnect, stop, save and share the report. If the trace is too long, capture each gesture separately. Use a non-sensitive test surface.

## Validation

Standalone native trace tests cover disabled recording, coalescing, bounded retention and drop counts, manual stop, expiration and clear. Flutter tests exercise the opt-in controls and export. The existing trackpad/cursor regression tests and all controller-only manifest and certificate checks remain in the signed pipeline. An artifact is only published after successful compilation, tests and signature verification. Future builds use the same permanent signing environment and increasing ARM64 versionCode. The one-time Alpha 3 recovery logic is removed.
