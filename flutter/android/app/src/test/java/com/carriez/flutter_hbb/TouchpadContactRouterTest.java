package com.carriez.flutter_hbb;

import java.util.Arrays;
import java.util.List;
import static com.carriez.flutter_hbb.TouchpadContactRouter.Action.*;
import static com.carriez.flutter_hbb.TouchpadContactRouter.Gesture.*;
import static com.carriez.flutter_hbb.TouchpadContactRouter.Route.*;

/** Standalone JDK regression checks; no device, Android runtime or dependencies required. */
public final class TouchpadContactRouterTest {
    private static void expect(List<TouchpadContactRouter.Route> actual,
                               TouchpadContactRouter.Route... expected) {
        if (!actual.equals(Arrays.asList(expected))) {
            throw new AssertionError("Expected " + Arrays.toString(expected) + ", got " + actual);
        }
    }

    public static void main(String[] args) {
        TouchpadContactRouter r = new TouchpadContactRouter(true);
        // A contact with no MOVE never generates a click or timer-based press.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        if (!r.isAwaitingDrag()) throw new AssertionError("Missing drag candidate");
        expect(r.route(UP, SINGLE, false), HOVER);
        // Explicit buttonless contact followed by MOVE is Samsung's drag.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, false), DRAG_DOWN, DRAG_MOVE);
        if (r.isAwaitingDrag()) throw new AssertionError("Candidate not consumed");
        expect(r.route(MOVE, SINGLE, false), DRAG_MOVE);
        expect(r.route(UP, SINGLE, false), DRAG_UP);
        // No synthetic drag without a matching DOWN.
        expect(r.route(MOVE, SINGLE, false), HOVER);
        expect(r.route(UP, SINGLE, false), HOVER);
        // Older Android versions without reliable PAN classification keep Alpha 4 behavior.
        TouchpadContactRouter legacy = new TouchpadContactRouter(false);
        expect(legacy.route(DOWN, SINGLE, false), HOVER);
        if (legacy.isAwaitingDrag()) throw new AssertionError("Legacy candidate");
        expect(legacy.route(MOVE, SINGLE, false), HOVER);
        expect(legacy.route(UP, SINGLE, false), HOVER);
        // Click-and-drag and right click share the same real button-mask route.
        expect(r.route(DOWN, SINGLE, true), MOUSE_DOWN);
        expect(r.route(MOVE, SINGLE, true), MOUSE_MOVE);
        expect(r.route(UP, SINGLE, false), MOUSE_UP);
        expect(r.route(DOWN, SINGLE, true), MOUSE_DOWN);
        expect(r.route(UP, SINGLE, true), MOUSE_UP);
        // A late hardware press (tap-to-drag) produces one down and one up.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, true), HOVER, MOUSE_DOWN);
        expect(r.route(MOVE, SINGLE, true), MOUSE_MOVE);
        expect(r.route(MOVE, SINGLE, false), MOUSE_UP, HOVER);
        expect(r.route(UP, SINGLE, false), HOVER);
        // Two-finger pan remains a buttonless mouse stream for Flutter.
        expect(r.route(DOWN, PAN, false), PAN_DOWN);
        expect(r.route(MOVE, PAN, false), PAN_MOVE);
        expect(r.route(MOVE, SINGLE, false), PAN_MOVE);
        expect(r.route(UP, SINGLE, false), PAN_UP);
        // Android can classify a gesture after initial contact.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, PAN, false), PAN_DOWN);
        expect(r.route(MOVE, PAN, false), PAN_MOVE);
        expect(r.route(UP, SINGLE, false), PAN_UP);
        // Cancel or a new contact must release any forwarded stream.
        expect(r.route(DOWN, SINGLE, true), MOUSE_DOWN);
        expect(r.route(CANCEL, SINGLE, true), MOUSE_CANCEL);
        expect(r.route(DOWN, SINGLE, true), MOUSE_DOWN);
        expect(r.route(DOWN, SINGLE, false), MOUSE_CANCEL, HOVER);
        expect(r.route(CANCEL, SINGLE, false));
        expect(r.route(DOWN, PAN, false), PAN_DOWN);
        expect(r.route(CANCEL, PAN, false), PAN_CANCEL);
        // A delayed reclassification releases the synthetic drag before pan.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, false), DRAG_DOWN, DRAG_MOVE);
        expect(r.route(MOVE, PAN, false), DRAG_CANCEL, PAN_DOWN);
        expect(r.route(MOVE, PAN, false), PAN_MOVE);
        expect(r.route(UP, PAN, false), PAN_UP);
        // A genuine button press takes precedence over the synthetic stream.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, false), DRAG_DOWN, DRAG_MOVE);
        expect(r.route(MOVE, SINGLE, true), DRAG_CANCEL, HOVER, MOUSE_DOWN);
        expect(r.route(MOVE, SINGLE, true), MOUSE_MOVE);
        expect(r.route(MOVE, SINGLE, false), MOUSE_UP, HOVER);
        expect(r.route(MOVE, SINGLE, false), HOVER);
        expect(r.route(UP, SINGLE, false), HOVER);
        // Cancel and a replacement contact must terminate the forwarded drag.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, false), DRAG_DOWN, DRAG_MOVE);
        expect(r.route(CANCEL, SINGLE, false), DRAG_CANCEL);
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, false), DRAG_DOWN, DRAG_MOVE);
        expect(r.route(DOWN, PAN, false), DRAG_CANCEL, PAN_DOWN);
        expect(r.route(UP, PAN, false), PAN_UP);
        // Multitouch may arrive outside the single-pointer router.
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.interruptForMultitouch());
        expect(r.route(MOVE, OTHER, false), ORIGINAL);
        expect(r.route(UP, OTHER, false), ORIGINAL);
        expect(r.route(DOWN, SINGLE, false), HOVER);
        expect(r.route(MOVE, SINGLE, false), DRAG_DOWN, DRAG_MOVE);
        expect(r.interruptForMultitouch(), DRAG_CANCEL);
        expect(r.interruptForMultitouch());
        expect(r.route(UP, OTHER, false), ORIGINAL);
        // Unsupported gestures retain the ordinary Android path.
        expect(r.route(DOWN, OTHER, false), ORIGINAL);
        expect(r.route(MOVE, SINGLE, false), ORIGINAL);
        expect(r.route(UP, OTHER, false), ORIGINAL);
        System.out.println("Touchpad contact routing: all checks passed");
    }
}
