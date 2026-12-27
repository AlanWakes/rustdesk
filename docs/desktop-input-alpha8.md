# Alpha 8 — focused-window keyboard capture

The signed, tablet-tested Alpha 7 (2081) is retained in release/alpha7-signed.
Alpha 8 opts into the Android 16.1 (36.1) public CAPTURE_KEYBOARD permission
(normal protection level) and WindowManager.LayoutParams.setKeyboardCaptureEnabled
only in a focused, resumed, interactive remote desktop window. The public method
is resolved by name to preserve the 36.0 compile SDK and older-device support.
There is no accessibility service, root, global keyboard monitoring or Samsung
hidden API. Android may reserve some keys; supported combinations require device
testing. The existing RustDesk keyboard path does the forwarding. In-memory HID
identities are used only for key-up cleanup, not recorded or exported.

Enable **Capture system keyboard shortcuts** from the input-mode menu while
using Keyboard and touchpad. It is off for each new remote page; it is suspended
when the canvas loses focus, a local dialog/menu or keyboard is active, the session
is connecting or view-only, or the app goes to the background. Switching out of
desktop mode releases capture. Long press Escape or leave the window to return
to Android's normal keyboard behavior. Older systems show capture unavailable.

Test individual Cmd and Cmd+E/R/D; Alt+Tab/F4; switch away while a modifier is
held, disable via the menu, reconnect, change modes and open a local dialog.
Avoid testing Win+L or Alt+F4 on important unsaved content. The exact behavior
of Samsung DeX (including which shortcuts remain reserved) is not yet verified.

Alpha 7 had one failure of scrolling at first connection, which recovered on
reconnect, and Alpha 6 had one initial pinch failure. Alpha 8 preloads the Android
wheel factor and resets wheel/gesture bookkeeping on connection readiness. This is
a targeted mitigation, not a proven diagnosis. If the fault recurs, collect the
existing touchpad trace before reconnecting: scroll vertically/horizontally, pinch,
then reconnect and repeat. No key contents are included in that trace.
