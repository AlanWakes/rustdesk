package com.carriez.flutter_hbb;

import java.util.Map;

public final class TouchpadTraceBufferTest {
    private static void eq(Object actual, Object expected) {
        if (!actual.equals(expected)) throw new AssertionError(actual + " != " + expected);
    }
    private static String report(TouchpadTraceBuffer b, long now, int limit) {
        return (String) b.snapshot(now, limit).get("report");
    }
    private static void contains(String text, String expected) {
        if (!text.contains(expected)) throw new AssertionError("Missing: " + expected);
    }

    public static void main(String[] args) {
        TouchpadTraceBuffer b = new TouchpadTraceBuffer(3, 1000);
        b.record(10, 0, "uncaptured");
        eq(b.snapshot(10, 3).get("totalEvents"), 0L);
        b.start(100);
        b.record(110, 10, "action=DOWN");
        b.record(120, 20, "action=MOVE buttons=0");
        b.record(130, 30, "action=MOVE buttons=0");
        b.record(140, 40, "action=MOVE buttons=1");
        Map<String, Object> snapshot = b.snapshot(141, 3);
        eq(snapshot.get("totalEvents"), 4L);
        eq(snapshot.get("groups"), 3);
        contains((String) snapshot.get("report"), "t=20..30ms n=2 age=20..30ms action=MOVE buttons=0");
        b.record(150, 50, "action=UP");
        eq(b.snapshot(160, 3).get("droppedEvents"), 1L);
        contains(report(b, 160, 1), "Preview: omitted 2 older groups.");
        b.stop(170);
        b.record(180, 0, "uncaptured");
        eq(b.snapshot(180, 3).get("recording"), false);
        eq(b.snapshot(180, 3).get("totalEvents"), 5L);
        eq(b.snapshot(180, 3).get("reason"), "manual");
        b.start(1000);
        b.record(1010, 0, "hover");
        b.record(1410, 0, "hover"); // same event after a pause must make a new group
        eq(b.snapshot(1410, 3).get("groups"), 2);
        b.record(2000, 0, "timeout");
        eq(b.snapshot(2001, 3).get("recording"), false);
        eq(b.snapshot(2001, 3).get("reason"), "timeout");
        eq(b.snapshot(2001, 3).get("totalEvents"), 2L);
        b.clear();
        eq(b.snapshot(2001, 3).get("totalEvents"), 0L);
        eq(b.snapshot(2001, 3).get("groups"), 0);
        eq(b.snapshot(2001, 3).get("reason"), "idle");
        System.out.println("Touchpad trace: all checks passed");
    }
}
