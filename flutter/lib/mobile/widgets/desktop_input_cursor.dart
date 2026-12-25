import 'package:flutter/services.dart';

/// The native Android cursor provides immediate feedback; only relative mouse
/// mode still needs to hide it. Other mobile platforms keep their old behavior.
MouseCursor mobileControlCursor({
  required bool android,
  required bool relativeMouse,
  required bool keyboardEnabled,
}) {
  if (android && !relativeMouse) return SystemMouseCursors.basic;
  return keyboardEnabled ? SystemMouseCursors.none : MouseCursor.defer;
}

/// Touchscreen and non-Android clients still need a painted remote cursor.
/// With an Android hardware mouse, the existing remote cursor option controls
/// the overlay independently of the visible local Android cursor.
bool paintMobileRemoteCursor({
  required bool canPaint,
  required bool android,
  required bool physicalMouse,
  required bool showRemoteCursor,
}) =>
    canPaint && (!android || !physicalMouse || showRemoteCursor);
