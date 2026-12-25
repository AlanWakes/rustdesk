package com.carriez.flutter_hbb

import android.os.Build
import android.view.InputDevice
import android.view.MotionEvent

internal fun isSingleTouchpadClassification(event: MotionEvent): Boolean =
    Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
        event.classification == MotionEvent.CLASSIFICATION_NONE ||
        event.classification == MotionEvent.CLASSIFICATION_AMBIGUOUS_GESTURE ||
        event.classification == MotionEvent.CLASSIFICATION_DEEP_PRESS

internal fun isVirtualMouseFinger(event: MotionEvent): Boolean =
    event.source == InputDevice.SOURCE_MOUSE &&
        event.pointerCount == 1 &&
        event.getToolType(0) == MotionEvent.TOOL_TYPE_FINGER

internal fun isTouchpadContact(event: MotionEvent): Boolean =
    isVirtualMouseFinger(event) &&
        event.device?.supportsSource(InputDevice.SOURCE_TOUCHPAD) == true

internal fun touchpadGesture(event: MotionEvent): TouchpadContactRouter.Gesture =
    when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            event.classification == MotionEvent.CLASSIFICATION_TWO_FINGER_SWIPE ->
            TouchpadContactRouter.Gesture.PAN
        isSingleTouchpadClassification(event) -> TouchpadContactRouter.Gesture.SINGLE
        else -> TouchpadContactRouter.Gesture.OTHER
    }

internal fun touchpadContactAction(event: MotionEvent): TouchpadContactRouter.Action? =
    when (event.actionMasked) {
        MotionEvent.ACTION_DOWN -> TouchpadContactRouter.Action.DOWN
        MotionEvent.ACTION_MOVE -> TouchpadContactRouter.Action.MOVE
        MotionEvent.ACTION_UP -> TouchpadContactRouter.Action.UP
        MotionEvent.ACTION_CANCEL -> TouchpadContactRouter.Action.CANCEL
        else -> null
    }

// Preserve coordinates and the actual button mask when converting a virtual
// mouse contact to the device kind understood by the Flutter Android embedder.
internal fun touchpadMouseEvent(event: MotionEvent, action: Int, buttons: Int): MotionEvent {
    val pointer = MotionEvent.PointerProperties().apply {
        event.getPointerProperties(0, this)
        toolType = MotionEvent.TOOL_TYPE_MOUSE
    }
    val coordinates = MotionEvent.PointerCoords().apply {
        event.getPointerCoords(0, this)
    }
    return MotionEvent.obtain(
        event.downTime, event.eventTime, action, 1,
        arrayOf(pointer), arrayOf(coordinates), event.metaState,
        buttons,
        event.xPrecision, event.yPrecision, event.deviceId, event.edgeFlags,
        event.source, event.flags
    )
}
