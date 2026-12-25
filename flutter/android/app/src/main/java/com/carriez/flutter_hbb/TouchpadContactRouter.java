package com.carriez.flutter_hbb;

import java.util.ArrayList;
import java.util.List;

/**
 * Routes a single virtual-mouse touchpad contact. It never interprets elapsed time
 * as a button press: only a nonzero Android button mask can start a mouse drag.
 * Kept independent of Android APIs so the transitions can be regression-tested.
 */
public final class TouchpadContactRouter {
    public enum Action { DOWN, MOVE, UP, CANCEL }
    public enum Gesture { SINGLE, PAN, OTHER }
    public enum Route { ORIGINAL, HOVER, MOUSE_DOWN, MOUSE_MOVE, MOUSE_UP, MOUSE_CANCEL,
        PAN_DOWN, PAN_MOVE, PAN_UP, PAN_CANCEL }
    private enum Mode { IDLE, HOVER, MOUSE, PAN, ORIGINAL }
    private Mode mode = Mode.IDLE;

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
            if (mode == Mode.HOVER && action == Action.UP) {
                result.add(Route.HOVER);
            }
            end(result, action == Action.CANCEL);
            return result;
        }

        if (hasButtons) {
            if (mode == Mode.PAN) end(result, false);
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
            if (mode != Mode.PAN) {
                result.add(Route.PAN_DOWN);
                mode = Mode.PAN;
            } else {
                result.add(Route.PAN_MOVE);
            }
        } else {
            if (mode == Mode.MOUSE) end(result, false);
            result.add(Route.HOVER);
            mode = Mode.HOVER;
        }
        return result;
    }

    private void end(List<Route> result, boolean canceled) {
        if (mode == Mode.MOUSE) {
            result.add(canceled ? Route.MOUSE_CANCEL : Route.MOUSE_UP);
        } else if (mode == Mode.PAN) {
            result.add(canceled ? Route.PAN_CANCEL : Route.PAN_UP);
        }
        mode = Mode.IDLE;
    }
}
