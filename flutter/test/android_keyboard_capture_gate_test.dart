import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/models/android_desktop_gestures.dart';

void main() {
  test('system keyboard capture only when all session gates allow it', () {
    for (var mask = 0; mask < 512; mask++) {
      bool bit(int n) => (mask & (1 << n)) != 0;
      expect(shouldCaptureDesktopKeyboard(
        supported: bit(0),
        optedIn: bit(1),
        desktopMode: bit(2),
        sessionReady: bit(3),
        canControl: bit(4),
        appResumed: bit(5),
        routeCurrent: bit(6),
        canvasFocused: bit(7),
        localUiActive: bit(8),
      ), mask == 255, reason: 'state mask $mask');
    }
  });

  test('focus loss releases ordinary keys before remaining modifiers', () {
    final keys = DesktopCapturedKeys();
    keys.press(0xe3); // left GUI
    keys.press(0x08); // E
    keys.press(0x08); // repeat
    keys.press(0xe0); // Ctrl
    keys.release(0xe0);
    expect(keys.takeOrdinary(), [0x08]);
    expect(keys.takeRemaining(), [0xe3]);
    expect(keys.takeRemaining(), isEmpty);
    keys.press(0xe7);
    keys.release(0xe7);
    expect(keys.takeRemaining(), isEmpty);
  });
}
