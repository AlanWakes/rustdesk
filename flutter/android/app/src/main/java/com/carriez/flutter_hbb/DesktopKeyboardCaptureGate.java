package com.carriez.flutter_hbb;

/** Fail-closed state gate for the public Android focused-window capture API. */
public final class DesktopKeyboardCaptureGate {
    private boolean requested;
    private boolean resumed;
    private boolean focused;

    public void setRequested(boolean value) { requested = value; }
    public void setResumed(boolean value) { resumed = value; }
    public void setFocused(boolean value) { focused = value; }

    public boolean shouldCapture(boolean supported) {
        return supported && requested && resumed && focused;
    }
}
