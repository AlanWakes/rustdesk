import 'dart:math' as math;

/// Converts incremental pinch factors into conventional wheel detents.
/// Keep the fractional remainder so tiny high-frequency updates do not vanish.
class DesktopPinchZoom {
  double _remainder = 0;

  void reset() => _remainder = 0;

  int wheelSteps(double ratio) {
    if (!ratio.isFinite || ratio <= 0) return 0;
    _remainder += math.log(ratio.clamp(0.25, 4.0)) / math.log(1.12);
    final whole = _remainder.truncate();
    // Bound bursts to avoid unexpectedly huge zoom steps.
    final result = whole.clamp(-6, 6).toInt();
    _remainder -= whole;
    return result;
  }
}

/// Capture is an opt-in for the current interactive remote session, not the app.
bool shouldCaptureDesktopKeyboard({
  required bool supported,
  required bool optedIn,
  required bool desktopMode,
  required bool sessionReady,
  required bool canControl,
  required bool appResumed,
  required bool routeCurrent,
  required bool canvasFocused,
  required bool localUiActive,
}) =>
    supported && optedIn && desktopMode && sessionReady && canControl &&
    appResumed && routeCurrent && canvasFocused && !localUiActive;

/// Holds only currently pressed USB HID usages while capture is enabled.
class DesktopCapturedKeys {
  final Set<int> _held = <int>{};

  void press(int key) { _held.add(key); }
  void release(int key) { _held.remove(key); }

  List<int> takeOrdinary() {
    final ordinary = _held.where((key) => key < 0xe0 || key > 0xe7).toList();
    _held.removeAll(ordinary);
    return ordinary;
  }

  List<int> takeRemaining() {
    final remaining = _held.toList();
    _held.clear();
    return remaining;
  }
}

/// RustDesk's mouse protocol uses presence of string-valued modifier fields.
Map<String, String> androidDesktopScroll({
  required String type,
  required int x,
  required int y,
  bool ctrl = false,
  bool shift = false,
  bool alt = false,
  bool command = false,
}) => {
      'type': type,
      'x': '$x',
      'y': '$y',
      if (ctrl) 'ctrl': 'true',
      if (shift) 'shift': 'true',
      if (alt) 'alt': 'true',
      if (command) 'command': 'true',
    };
