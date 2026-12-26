package com.carriez.flutter_hbb;

import java.util.ArrayList;
import java.util.List;

/**
 * Routes virtual-mouse touchpad contacts without inferring button presses from time.
 * A classified, buttonless single-finger contact can become a primary drag on its
 * first MOVE; hover, stationary contacts, real button masks, and pans stay separate.
 * Kept independent of Android APIs so the transitions can be regression-tested.
 */
public final class TouchpadContactRouter {
    public enum Action { DOWN, MOVE, UP, CANCEL }
    public enum Gesture { SINGLE, PAN, OTHER }
    public enum Route { ORIGINAL, HOVER, MOUSE_DOWN, MOUSE_MOVE, MOUSE_UP, MOUSE_CANCEL,
        PAN_DOWN, PAN_MOVE, PAN_UP, PAN_CANCEL,
        DRAG_DOWN, DRAG_MOVE, DRAG_UP, DRAG_CANCEL }
    private enum Mode { IDLE, HOVER, CANDIDATE, MOUSE, PAN, DRAG, ORIGINAL }
    private Mode mode = Mode.IDLE;
    private final boolean allowContactDrag;

    public TouchpadContactRouter(boolean allowContactDrag) {
        this.allowContactDrag = allowContactDrag;
    }

    public boolean isAwaitingDrag() {
        return mode == Mode.CANDIDATE;
    }

    // A multi-pointer event may bypass the single-pointer filter in the activity.
    // Disarm pending or active synthetic drags before handing it to Android.
    public List<Route> interruptForMultitouch() {
        List<Route> result = new ArrayList<>(1);
        if (mode == Mode.CANDIDATE || mode == Mode.DRAG) {
            end(result, true);
            mode = Mode.ORIGINAL;
        }
        return result;
    }

    public List<Route> route(Action action, Gesture gesture, boolean hasButtons) {
        List<Route> result = new ArrayList<>(3);

        if (action == Action.DOWN) {
            end(result, true);
        }

        if (mode == Mode.ORIGINAL || gesture == Gesture.OTHER) {
            if (mode != Mode.ORIGINAL) {
                end(result, true);
                mode = Mode.ORIGINAL;
            }
            result.add(Route.ORIGINAL);
            if (action == Action.UP || action == Action.CANCEL) mode = Mode.IDLE;
            return result;
        }

        if (action == Action.UP || action == Action.CANCEL) {
            if ((mode == Mode.HOVER || mode == Mode.CANDIDATE) && action == Action.UP) {
                result.add(Route.HOVER);
            }
            end(result, action == Action.CANCEL);
            return result;
        }

        if (hasButtons) {
            if (mode == Mode.PAN) end(result, false);
            if (mode == Mode.DRAG) end(result, true);
            if (mode != Mode.MOUSE) {
                // A hardware tap-drag may report its first actual press in MOVE.
                // Synchronize its position before forwarding that real press.
                if (action == Action.MOVE) result.add(Route.HOVER);
                result.add(Route.MOUSE_DOWN);
                mode = Mode.MOUSE;
            } else {
                result.add(Route.MOUSE_MOVE);
            }
        } else if (mode == Mode.PAN || gesture == Gesture.PAN) {
            if (mode == Mode.MOUSE) end(result, false);
            if (mode == Mode.DRAG) end(result, true);
            if (mode != Mode.PAN) {
                result.add(Route.PAN_DOWN);
                mode = Mode.PAN;
            } else {
                result.add(Route.PAN_MOVE);
            }
        } else if (mode == Mode.DRAG) {
            result.add(Route.DRAG_MOVE);
        } else if (mode == Mode.CANDIDATE && action == Action.MOVE) {
            // Replay the contact's initial position as DOWN, then the current MOVE.
            // The activity uses BUTTON_PRIMARY for both of these synthetic routes.
            result.add(Route.DRAG_DOWN);
            result.add(Route.DRAG_MOVE);
            mode = Mode.DRAG;
        } else {
            if (mode == Mode.MOUSE) end(result, false);
            result.add(Route.HOVER);
            mode = allowContactDrag && action == Action.DOWN ? Mode.CANDIDATE : Mode.HOVER;
        }
        return result;
    }

    private void end(List<Route> result, boolean canceled) {
        if (mode == Mode.MOUSE) {
            result.add(canceled ? Route.MOUSE_CANCEL : Route.MOUSE_UP);
        } else if (mode == Mode.PAN) {
            result.add(canceled ? Route.PAN_CANCEL : Route.PAN_UP);
        } else if (mode == Mode.DRAG) {
            result.add(canceled ? Route.DRAG_CANCEL : Route.DRAG_UP);
        }
        mode = Mode.IDLE;
    }
}
