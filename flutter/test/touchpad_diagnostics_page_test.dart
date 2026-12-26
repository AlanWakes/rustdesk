import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/pages/touchpad_diagnostics_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('diagnostics is opt-in and exports only after stop', (tester) async {
    const channel = MethodChannel('rustdesk/desktop_input_diagnostics');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var recording = false;
    var count = 0;
    var saved = false;
    final calls = <String>[];

    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'start':
          recording = true;
          count = 0;
          break;
        case 'stop':
          recording = false;
          count = 8;
          break;
        case 'clear':
          count = 0;
          break;
        case 'save':
          expect(recording, false);
          saved = true;
          return true;
      }
      return <String, dynamic>{
        'recording': recording,
        'reason': recording ? 'recording' : 'manual',
        'totalEvents': count,
        'droppedEvents': 0,
        'elapsedMs': 0,
        'groups': count,
        'report': 'trace',
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const MaterialApp(home: TouchpadDiagnosticsPage()));
    await tester.pumpAndSettle();
    expect(calls, ['snapshot']);
    expect(find.text('Start recording'), findsOneWidget);
    final save = find.ancestor(
      of: find.text('Save report'),
      matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
    );
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);

    await tester.tap(find.text('Start recording'));
    await tester.pumpAndSettle();
    expect(recording, true);
    expect(find.text('Stop'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);

    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(recording, false);
    expect(find.text('Events: 8 · Dropped: 0'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved, true);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
