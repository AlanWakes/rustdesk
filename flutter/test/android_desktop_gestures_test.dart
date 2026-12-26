import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/models/android_desktop_gestures.dart';

void main() {
  test('pinch accumulates small motion into wheel steps in both directions', () {
    final zoom = DesktopPinchZoom();
    int total = 0;
    for (var i = 0; i < 12; i++) {
      total += zoom.wheelSteps(1.02);
    }
    expect(total, 2);
    zoom.reset();
    total = 0;
    for (var i = 0; i < 12; i++) {
      total += zoom.wheelSteps(1 / 1.02);
    }
    expect(total, -2);
    zoom.reset();
    expect(zoom.wheelSteps(1.0), 0);
    expect(zoom.wheelSteps(double.nan), 0);
    expect(zoom.wheelSteps(0), 0);
    expect(zoom.wheelSteps(4), 6);
    zoom.reset();
    expect(zoom.wheelSteps(0.25), -6);
  });

  test('every modified scroll explicitly carries Ctrl and release omits it', () {
    for (var i = 0; i < 2; i++) {
      expect(androidDesktopScroll(type: 'trackpad', x: 0, y: 3, ctrl: true),
          {'type': 'trackpad', 'x': '0', 'y': '3', 'ctrl': 'true'});
    }
    expect(androidDesktopScroll(type: 'trackpad', x: 0, y: 3),
        {'type': 'trackpad', 'x': '0', 'y': '3'});
    expect(androidDesktopScroll(type: 'wheel', x: 0, y: -2, ctrl: true,
        shift: true), {
      'type': 'wheel', 'x': '0', 'y': '-2', 'ctrl': 'true', 'shift': 'true'
    });
  });
}
