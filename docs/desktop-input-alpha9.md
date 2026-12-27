# Alpha 9 — first-connection stability and diagnostics

Alpha 8 (2082) is retained in release/alpha8-signed. On the tested Samsung
tablet, Cmd and Alt+Tab were initially not forwarded but worked after closing
and reopening the remote session without restarting the app. Cmd+D still opens
the local DeX desktop. Alpha 7 and Alpha 6 had similar one-off scroll/pinch
problems. This release does not change reserved shortcuts or add capabilities.

## Changes
* A single Flutter readiness decision waits for peer info, a first frame and
  a laid-out canvas, and considers app/route focus, actual RustDesk overlay
  dialogs, selected input mode and permissions. Native gesture and keyboard
  capture requests are sent together and acknowledged.
* Native configuration and callbacks carry a page generation; older pages or
  stale configuration revisions cannot overwrite the current session. Reset
  native contact and pinch state at page changes. Reapply on window lifecycle.
* Register the first-image callback before starting the FFI session, avoid a
  late loading dialog covering an already-connected canvas, and recover focus
  on actual readiness, menu/dialog close, resume, and pointer activity.
* Serialize successive Android remote pages against the preceding page's
  teardown, and close the shared mobile transport once, not twice. This does
  not change the permanent signature or local Android security restrictions.

## Diagnostics
From the input-mode menu choose **Input state diagnostics**. Copy the report
before reconnecting if a problem occurs, then repeat after reconnecting.
The bounded in-memory state history retains recent page generations and native
acknowledgements. It includes aggregate scroll/pan/pinch and Meta/Alt event
counts, focus/readiness booleans and API availability, not characters, key
sequences, scan codes, cursor coordinates, peer identifiers or passwords.
The native capture flag records whether the public API request was applied;
it is not a guarantee the system forwards every key.

## Device tests
Cold-start the app, connect once, enable opt-in keyboard capture and test Cmd,
Alt+Tab, vertical/horizontal scroll and both pinch variants. Do not reconnect
before taking a diagnostic snapshot if a feature fails. Check local dialog and
DeX focus recovery, mode switches, fast reconnect, and no stuck modifiers.
Keep Cmd+D local. The observed first-connection symptoms are not yet proven
resolved; distinguish state bugs from system-reserved keys.
