import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/models/android_desktop_gestures.dart';

void main() {
  test('all layout, session and foreground conditions gate input independently', () {
    for (var mask = 0; mask < 2048; mask++) {
      bool bit(int n) => (mask & (1 << n)) != 0;
      final state = DesktopInputReadiness(
        peerKnown: bit(0), firstFrame: bit(1), canvasReady: bit(2),
        foreground: bit(3), desktopMode: bit(4), routeCurrent: bit(5),
        localUiActive: bit(6), canControl: bit(7), canvasFocused: bit(8),
        captureSupported: bit(9), captureOptedIn: bit(10),
      );
      final ready = (mask & 7) == 7;
      final gestures = (mask & 63) == 63 && !bit(6);
      expect(state.sessionReady, ready, reason: 'ready $mask');
      expect(state.gestures, gestures, reason: 'gestures $mask');
      expect(state.mayRestoreFocus, gestures && bit(7), reason: 'focus $mask');
      expect(state.capture, gestures && bit(7) && bit(8) && bit(9) && bit(10),
          reason: 'capture $mask');
    }
  });
  test('state-only diagnostic history is bounded across reconnects', () {
    final trace = DesktopInputTrace(capacity: 2);
    trace.record('page=1 begin');
    trace.record('page=1 end');
    trace.record('page=2 begin');
    expect(trace.report, isNot(contains('page=1 begin')));
    expect(trace.report, contains('page=1 end'));
    expect(trace.report, contains('page=2 begin'));
    expect(trace.report.split('\n').length, 2);
  });
}
