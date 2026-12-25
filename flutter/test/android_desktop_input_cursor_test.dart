import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/widgets/desktop_input_cursor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android absolute mouse uses the visible local cursor', () {
    expect(
        mobileControlCursor(
            android: true, relativeMouse: false, keyboardEnabled: true),
        SystemMouseCursors.basic);
    expect(
        mobileControlCursor(
            android: true, relativeMouse: true, keyboardEnabled: true),
        SystemMouseCursors.none);
    expect(
        mobileControlCursor(
            android: false, relativeMouse: false, keyboardEnabled: true),
        SystemMouseCursors.none);
  });

  test('remote cursor toggle affects Android physical input, not touch', () {
    bool paint({
      bool canPaint = true,
      bool android = true,
      bool physical = true,
      bool showRemote = false,
    }) =>
        paintMobileRemoteCursor(
            canPaint: canPaint,
            android: android,
            physicalMouse: physical,
            showRemoteCursor: showRemote);

    expect(paint(), isFalse);
    expect(paint(showRemote: true), isTrue);
    expect(paint(physical: false), isTrue);
    expect(paint(android: false), isTrue);
    expect(paint(canPaint: false, showRemote: true), isFalse);
  });
}
