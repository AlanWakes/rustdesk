package com.carriez.flutter_hbb

import android.os.Build
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent

/**
 * Experimental, explicit opt-in trace. Only MotionEvent metadata is read.
 * Do not add positions, axes, pressure, device identifiers or key events here.
 */
internal object TouchpadDiagnostics {
    const val CHANNEL = "rustdesk/desktop_input_diagnostics"
    private val buffer = TouchpadTraceBuffer(1024, 180_000)

    fun start(): Map<String, Any> {
        buffer.start(SystemClock.uptimeMillis())
        return snapshot()
    }

    fun stop(): Map<String, Any> {
        buffer.stop(SystemClock.uptimeMillis())
        return snapshot()
    }

    fun clear(): Map<String, Any> {
        buffer.clear()
        return snapshot()
    }

    fun isRecording(): Boolean = buffer.isRecording(SystemClock.uptimeMillis())

    fun snapshot(): Map<String, Any> = buffer.snapshot(SystemClock.uptimeMillis(), 120)

    fun report(): String = buffer.snapshot(SystemClock.uptimeMillis(), Int.MAX_VALUE)["report"] as String

    fun record(event: MotionEvent, dispatch: String, route: () -> String) {
        val now = SystemClock.uptimeMillis()
        if (!buffer.isRecording(now)) return

        try {
            recordMetadata(event, dispatch, route, now)
        } catch (_: RuntimeException) {
            // Diagnostic errors must never interrupt normal input dispatch.
        }
    }

    private fun recordMetadata(event: MotionEvent, dispatch: String, route: () -> String, now: Long) {
        // Keep the raw classification and button masks, even when the event does
        // not satisfy the touchpad normalization filter. This distinguishes
        // native mouse actions from virtual touches and late hardware presses.
        val classification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
            event.classification else -1
        val actionButton = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
            event.actionButton else -1
        val tools = (0 until minOf(event.pointerCount, 8)).joinToString(",") { i ->
            when (val tool = event.getToolType(i)) {
                MotionEvent.TOOL_TYPE_FINGER -> "FINGER"
                MotionEvent.TOOL_TYPE_MOUSE -> "MOUSE"
                MotionEvent.TOOL_TYPE_STYLUS -> "STYLUS"
                MotionEvent.TOOL_TYPE_ERASER -> "ERASER"
                else -> "OTHER($tool)"
            }
        }
        val device = event.device
        val supportsTouchpad = device?.supportsSource(InputDevice.SOURCE_TOUCHPAD) == true
        val supportsMouse = device?.supportsSource(InputDevice.SOURCE_MOUSE) == true
        val age = event.eventTime - event.downTime
        val contactAge = if (event.downTime > 0 && age in 0L..180_000L) age else -1L
        val fields = "dispatch=$dispatch action=${MotionEvent.actionToString(event.actionMasked)}" +
            " source=0x${Integer.toHexString(event.source)} pointers=${event.pointerCount}" +
            " index=${event.actionIndex} tools=[$tools]" +
            " touchpad=$supportsTouchpad mouse=$supportsMouse" +
            " buttons=0x${Integer.toHexString(event.buttonState)}" +
            " actionButton=${if (actionButton < 0) "n/a" else "0x" + Integer.toHexString(actionButton)}" +
            " classification=$classification history=${event.historySize}" +
            " route=${route()}"
        buffer.record(now, contactAge, fields)
    }
}
