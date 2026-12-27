package com.carriez.flutter_hbb;

public final class DesktopKeyboardCaptureGateTest {
    private static void expect(boolean actual, boolean expected) {
        if (actual != expected) throw new AssertionError("expected " + expected + ", got " + actual);
    }
    public static void main(String[] args) {
        DesktopKeyboardCaptureGate gate = new DesktopKeyboardCaptureGate();
        for (int mask = 0; mask < 16; mask++) {
            gate.setRequested((mask & 1) != 0);
            gate.setResumed((mask & 2) != 0);
            gate.setFocused((mask & 4) != 0);
            expect(gate.shouldCapture((mask & 8) != 0), mask == 15);
        }
        gate.setFocused(false);
        expect(gate.shouldCapture(true), false);
        gate.setFocused(true);
        expect(gate.shouldCapture(true), true);
        gate.setResumed(false);
        expect(gate.shouldCapture(true), false);
        gate.setRequested(false);
        gate.setResumed(true);
        expect(gate.shouldCapture(true), false);
        System.out.println("Desktop keyboard capture gate: all checks passed");
    }
}
