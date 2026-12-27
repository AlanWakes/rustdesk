package com.carriez.flutter_hbb;

public final class DesktopInputSessionStateTest {
    private static void expect(boolean condition) {
        if (!condition) throw new AssertionError("desktop input session invariant failed");
    }
    public static void main(String[] args) {
        DesktopInputSessionState s = new DesktopInputSessionState();
        expect(!s.configure(1, 1, true, true, true));
        expect(s.begin(1));
        expect(!s.gesturesRequested() && !s.captureRequested());
        expect(s.configure(1, 1, true, true, true));
        expect(s.gesturesRequested() && s.captureRequested() && s.focusRequested());
        expect(!s.configure(1, 1, false, false, false));
        expect(s.captureRequested());
        expect(s.begin(1)); // idempotent retry, does not reset the active page
        expect(s.captureRequested());
        expect(s.configure(1, 2, false, true, true));
        expect(!s.gesturesRequested() && !s.captureRequested() && !s.focusRequested());
        expect(s.begin(2));
        expect(!s.configure(1, 99, true, true, true));
        expect(!s.end(1));
        expect(s.configure(2, 1, true, false, true));
        expect(s.gesturesRequested() && !s.captureRequested());
        expect(s.end(2));
        expect(!s.gesturesRequested() && !s.captureRequested());
        expect(!s.begin(2) && !s.configure(2, 2, true, true, true));
        expect(s.begin(3));
        expect(!s.captureRequested() && s.revision() == 0);
        System.out.println("Desktop input session ownership: all checks passed");
    }
}
