package com.carriez.flutter_hbb;

import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Bounded, process-memory-only trace of sanitized input metadata. Adjacent
 * identical events are coalesced with their time range and count.
 */
public final class TouchpadTraceBuffer {
    private static final long COALESCE_GAP_MS = 250;
    private final int capacity;
    private final long maxDurationMs;
    private final ArrayDeque<Entry> entries = new ArrayDeque<>();
    private boolean recording;
    private long startMs;
    private long stoppedMs;
    private long totalEvents;
    private long droppedEvents;
    private String stopReason = "idle";

    public TouchpadTraceBuffer(int capacity, long maxDurationMs) {
        if (capacity < 1 || maxDurationMs < 1) throw new IllegalArgumentException();
        this.capacity = capacity;
        this.maxDurationMs = maxDurationMs;
    }

    public synchronized void start(long nowMs) {
        clear();
        startMs = nowMs;
        stoppedMs = nowMs;
        recording = true;
        stopReason = "recording";
    }

    public synchronized void clear() {
        entries.clear();
        recording = false;
        startMs = 0;
        stoppedMs = 0;
        totalEvents = 0;
        droppedEvents = 0;
        stopReason = "idle";
    }

    public synchronized boolean isRecording(long nowMs) {
        if (recording && nowMs - startMs >= maxDurationMs) {
            recording = false;
            stoppedMs = startMs + maxDurationMs;
            stopReason = "timeout";
        }
        return recording;
    }

    public synchronized void stop(long nowMs) {
        if (isRecording(nowMs)) {
            recording = false;
            stoppedMs = Math.max(startMs, nowMs);
            stopReason = "manual";
        }
    }

    public synchronized void record(long nowMs, long contactAgeMs, String fields) {
        if (!isRecording(nowMs)) return;
        long relative = Math.max(0, nowMs - startMs);
        Entry last = entries.peekLast();
        totalEvents++;
        if (last != null && last.fields.equals(fields) &&
                relative >= last.lastMs && relative - last.lastMs <= COALESCE_GAP_MS) {
            last.lastMs = relative;
            last.lastAge = contactAgeMs;
            last.count++;
            return;
        }
        if (entries.size() == capacity) {
            droppedEvents += entries.removeFirst().count;
        }
        entries.addLast(new Entry(relative, contactAgeMs, fields));
    }

    /** Returns a consistent snapshot and either a bounded preview or the full report. */
    public synchronized Map<String, Object> snapshot(long nowMs, int previewLimit) {
        isRecording(nowMs);
        long elapsed = stopReason.equals("idle") ? 0 :
                Math.max(0, (recording ? nowMs : stoppedMs) - startMs);
        int skip = Math.max(0, entries.size() - Math.max(1, previewLimit));
        StringBuilder report = new StringBuilder();
        report.append("RustDesk Desktop Input - Android touchpad trace v1\n")
                .append("status=").append(stopReason)
                .append(" elapsedMs=").append(elapsed)
                .append(" received=").append(totalEvents)
                .append(" retained=").append(totalEvents - droppedEvents)
                .append(" dropped=").append(droppedEvents)
                .append(" groups=").append(entries.size()).append('\n')
                .append("Times are relative; no coordinates, gesture distances, pressure, ")
                .append("keystrokes, device IDs, session data or screen content.\n");
        if (skip > 0) report.append("Preview: omitted ").append(skip).append(" older groups.\n");
        int index = 0;
        for (Entry entry : entries) {
            if (index++ < skip) continue;
            report.append("t=").append(entry.firstMs);
            if (entry.lastMs != entry.firstMs) report.append("..").append(entry.lastMs);
            report.append("ms n=").append(entry.count)
                    .append(" age=").append(entry.firstAge);
            if (entry.lastAge != entry.firstAge) report.append("..").append(entry.lastAge);
            report.append("ms ").append(entry.fields).append('\n');
        }
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("recording", recording);
        result.put("reason", stopReason);
        result.put("totalEvents", totalEvents);
        result.put("droppedEvents", droppedEvents);
        result.put("elapsedMs", elapsed);
        result.put("groups", entries.size());
        result.put("report", report.toString());
        return result;
    }

    private static final class Entry {
        final long firstMs;
        final long firstAge;
        final String fields;
        long lastMs;
        long lastAge;
        long count = 1;

        Entry(long timeMs, long contactAgeMs, String fields) {
            this.firstMs = this.lastMs = timeMs;
            this.firstAge = this.lastAge = contactAgeMs;
            this.fields = fields;
        }
    }
}
