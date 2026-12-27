package com.carriez.flutter_hbb;

/** Native owner of the currently configured Flutter remote page. */
public final class DesktopInputSessionState {
    private long generation = 0;
    private long revision = 0;
    private boolean open;
    private boolean gestures;
    private boolean capture;
    private boolean requestFocus;

    public boolean begin(long nextGeneration) {
        if (open && nextGeneration == generation) return true;
        if (nextGeneration <= generation) return false;
        generation = nextGeneration;
        revision = 0;
        open = true;
        gestures = capture = requestFocus = false;
        return true;
    }

    public boolean configure(long owner, long nextRevision, boolean gestures,
                             boolean capture, boolean requestFocus) {
        if (!open || owner != generation || nextRevision <= revision) return false;
        revision = nextRevision;
        this.gestures = gestures;
        this.capture = capture && gestures;
        this.requestFocus = requestFocus && gestures;
        return true;
    }

    public boolean end(long owner) {
        if (!open || owner != generation) return false;
        open = false;
        gestures = capture = requestFocus = false;
        return true;
    }

    public long generation() { return generation; }
    public long revision() { return revision; }
    public boolean isOpen() { return open; }
    public boolean gesturesRequested() { return open && gestures; }
    public boolean captureRequested() { return open && capture; }
    public boolean focusRequested() { return open && requestFocus; }
}
