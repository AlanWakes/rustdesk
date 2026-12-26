package com.carriez.flutter_hbb;

/** Incremental distance ratio for a two-pointer pinch. Coordinates are never retained. */
public final class TouchpadPinchSpan {
    private double previous = 0;

    public void reset() {
        previous = 0;
    }

    public double update(double x1, double y1, double x2, double y2) {
        double span = Math.hypot(x2 - x1, y2 - y1);
        if (Double.isNaN(span) || Double.isInfinite(span) || span < 1.0) {
            reset();
            return 1.0;
        }
        double ratio = previous > 0 ? span / previous : 1.0;
        previous = span;
        // Drop discontinuities when Android changes the synthetic pointer pair.
        return ratio >= 0.5 && ratio <= 2.0 ? ratio : 1.0;
    }
}
