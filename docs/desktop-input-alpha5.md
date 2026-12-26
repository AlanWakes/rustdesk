# RustDesk Controller Only — Alpha 5 contact drag

Based on signed Alpha 4 (`1.5.5-alpha4`, installed ARM64 versionCode 2077).
The Alpha 4 diagnostics, local cursor, remote-cursor toggle, existing physical mouse
buttons, and two-finger scroll remain in place.

## Contact drag

On Android 14 and later, a virtual mouse contact from a device advertising
SOURCE_TOUCHPAD with no pressed buttons and a single-finger classification is
a drag candidate. A contact DOWN alone is hover; the first classified single-finger
MOVE forwards a primary mouse DOWN at the original contact position, then the MOVE.
Subsequent MOVEs retain the primary mask until UP or CANCEL. No elapsed-time
threshold, timer, or inference from ordinary hover is used. If the gesture is
reclassified as a pan, a physical button press, or unsupported multitouch, the
synthetic drag is canceled before the other path is taken. Older Android keeps
the Alpha 4 behavior because classification of two-finger swipes is unavailable.

The contact origin is kept as a transient MotionEvent only until forwarding or
discarding the candidate, not recorded or exported by diagnostics. Diagnostic
route names now include DRAG_DOWN/MOVE/UP/CANCEL.

## Evidence and validation

Two opt-in tablet traces with no dropped events contained six buttonless
single-contact DOWN/MOVE/UP streams; their 771 MOVE events become primary drags.
The second trace contained 2128 classified pan MOVE events and 128 two-pointer
pinch MOVE events. Replaying both traces through the pure Java router yielded
six matched drag DOWN/UP pairs, preserved pan routes and did not turn pinch into
a drag. Standalone router regression checks cover no-motion contacts, late
classification, physical buttons, cancellation and legacy Android. The traces
themselves are private and are not included in this repository.

Pinch-to-zoom is **not** implemented in this build. Decide whether it should
scale the local remote-desktop canvas or emulate zoom on the controlled computer
before changing that gesture.

## Device test

- Update the installed signed Alpha 4 without uninstalling it.
- Long hold then move, double tap then hold and move; release and check the remote button.
- Test ordinary hover, taps, right click, physical left drag, vertical/horizontal
  two-finger scroll, screen touch, cursor toggle, and leaving the DeX app window.
- If any issue occurs, export a short report from the existing diagnostic settings.
