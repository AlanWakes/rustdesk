package com.carriez.flutter_hbb

import android.view.InputDevice
import android.view.MotionEvent

internal fun normalizeTouchpadHover(event: MotionEvent): MotionEvent? {
    if (event.actionMasked != MotionEvent.ACTION_HOVER_MOVE ||
        event.source != InputDevice.SOURCE_MOUSE ||
        event.buttonState != 0 ||
        event.pointerCount != 1 ||
        event.getToolType(0) != MotionEvent.TOOL_TYPE_FINGER
    ) return null

    // A held finger can be classified as ambiguous or deep press. Without an
    // actual button mask it is still pointer motion, not a click or scroll.
    if (!isSingleTouchpadClassification(event)) return null

    return touchpadMouseEvent(event, event.action, 0)
}
