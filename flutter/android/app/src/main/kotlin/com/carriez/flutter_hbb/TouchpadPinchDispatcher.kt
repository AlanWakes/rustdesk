package com.carriez.flutter_hbb

import android.os.Build
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent

internal const val DESKTOP_GESTURES_CHANNEL = "rustdesk/desktop_input_gestures"

internal fun nativeControlPressed(event: MotionEvent): Boolean =
    (event.metaState and (KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON or
        KeyEvent.META_CTRL_RIGHT_ON)) != 0

/**
 * Android reports touchpad pinch as classified mouse-source, two-finger contact
 * events. Do not send these to the normal Flutter mouse or pan path. The Dart
 * canvas decides whether a gesture is local or remote and where it is allowed.
 */
internal class TouchpadPinchDispatcher(
    private val viewOrigin: () -> IntArray,
    private val emit: (String, Map<String, Any>) -> Unit
) {
    private data class Gesture(val span: TouchpadPinchSpan = TouchpadPinchSpan(),
                               var finished: Boolean = false)

    private val gestures = mutableMapOf<Int, Gesture>()
    var enabled = false
        private set
    var lastRoute = "PINCH"
        private set

    fun resetForSession() {
        // A new page cannot inherit a cancelled tail from the previous page.
        enabled = false
        gestures.clear()
        lastRoute = "PINCH"
    }

    fun setActive(active: Boolean) {
        enabled = active
        if (!active) cancelAll()
    }

    fun cancelAll() {
        for (gesture in gestures.values) finish(gesture)
        // Keep consuming tails of interrupted streams until their UP or CANCEL.
    }

    private fun finish(gesture: Gesture) {
        if (!gesture.finished) {
            gesture.finished = true
            gesture.span.reset()
            emit("end", emptyMap())
        }
    }

    private fun isPinch(event: MotionEvent): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            event.source == InputDevice.SOURCE_MOUSE &&
            event.buttonState == 0 &&
            event.device?.supportsSource(InputDevice.SOURCE_TOUCHPAD) == true &&
            event.classification == MotionEvent.CLASSIFICATION_PINCH &&
            event.pointerCount >= 1 && event.getToolType(0) == MotionEvent.TOOL_TYPE_FINGER

    /** Returns true only for a recognized pinch stream or its remaining tail. */
    fun handle(event: MotionEvent, focused: Boolean,
               cancelExistingContact: () -> Unit): Boolean {
        if (event.source != InputDevice.SOURCE_MOUSE) return false
        lastRoute = "PINCH"
        val deviceId = event.deviceId
        val action = event.actionMasked
        if (action == MotionEvent.ACTION_DOWN) {
            gestures.remove(deviceId)?.let { finish(it) }
        }
        var gesture = gestures[deviceId]
        if (gesture == null) {
            if (!enabled || !focused || !isPinch(event) ||
                action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL ||
                action == MotionEvent.ACTION_POINTER_UP) return false
            // Only one pinch can own the canvas at once. End any previous stream.
            cancelAll()
            cancelExistingContact()
            gesture = Gesture()
            gestures[deviceId] = gesture
            val origin = viewOrigin()
            lastRoute = "PINCH_BEGIN"
            emit("begin", mapOf("x" to (event.rawX - origin[0]).toDouble(),
                "y" to (event.rawY - origin[1]).toDouble(),
                "ctrl" to nativeControlPressed(event)))
        }
        if (!enabled || !focused || event.buttonState != 0) finish(gesture)
        when (action) {
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                finish(gesture)
                lastRoute = "PINCH_END"
                gestures.remove(deviceId)
            }
            MotionEvent.ACTION_POINTER_UP -> finish(gesture)
            MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_MOVE -> {
                if (!gesture.finished && event.pointerCount <= 2) {
                    // Android 14+ provides relative pinch factors on pointer 0.
                    // Combine all batched samples; fall back to the pointer span
                    // only if this device reports no pinch axis.
                    val fallback = if (event.pointerCount == 2) gesture.span.update(
                        event.getX(0).toDouble(), event.getY(0).toDouble(),
                        event.getX(1).toDouble(), event.getY(1).toDouble()) else 1.0
                    var ratio = 1.0
                    var hasAxis = false
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
                        action == MotionEvent.ACTION_MOVE) {
                        val axis = MotionEvent.AXIS_GESTURE_PINCH_SCALE_FACTOR
                        for (i in 0 until event.historySize) {
                            val factor = event.getHistoricalAxisValue(axis, 0, i).toDouble()
                            if (factor > 0 && factor.isFinite()) {
                                hasAxis = true
                                if (factor in 0.5..2.0) ratio *= factor
                            }
                        }
                        val factor = event.getAxisValue(axis, 0).toDouble()
                        if (factor > 0 && factor.isFinite()) {
                            hasAxis = true
                            if (factor in 0.5..2.0) ratio *= factor
                        }
                    }
                    if (!hasAxis) ratio = fallback
                    if (ratio.isFinite() && ratio != 1.0) {
                        lastRoute = if (hasAxis) "PINCH_UPDATE_AXIS" else "PINCH_UPDATE_SPAN"
                        emit("update", mapOf("ratio" to ratio.coerceIn(0.25, 4.0),
                            "ctrl" to nativeControlPressed(event)))
                    } else if (action == MotionEvent.ACTION_MOVE) {
                        lastRoute = "PINCH_NO_DELTA"
                    }
                } else if (event.pointerCount > 2) {
                    finish(gesture)
                }
            }
        }
        return true
    }
}
