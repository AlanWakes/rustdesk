package com.carriez.flutter_hbb;

public final class TouchpadPinchSpanTest {
    private static void expect(double actual, double expected) {
        if (Math.abs(actual - expected) > 1e-9 || Double.isNaN(actual)) {
            throw new AssertionError("Expected " + expected + ", got " + actual);
        }
    }

    public static void main(String[] args) {
        TouchpadPinchSpan span = new TouchpadPinchSpan();
        expect(span.update(0, 0, 100, 0), 1.0);
        expect(span.update(10, 20, 130, 20), 1.2); // spread, with translation
        expect(span.update(10, 20, 10, 116), 0.8); // pinch, with rotation
        expect(span.update(10, 20, 10, 116), 1.0);
        expect(span.update(0, 0, 0, 0), 1.0);
        expect(span.update(0, 0, 25, 0), 1.0);
        expect(span.update(0, 0, 1000, 0), 1.0); // discontinuity rebases
        expect(span.update(0, 0, 1100, 0), 1.1);
        span.reset();
        expect(span.update(0, 0, 20, 0), 1.0);
        expect(span.update(Double.NaN, 0, 20, 0), 1.0);
        expect(span.update(0, 0, 30, 0), 1.0);
        System.out.println("Touchpad pinch span: all checks passed");
    }
}
