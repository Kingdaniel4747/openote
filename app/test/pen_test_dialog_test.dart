import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/pen_test_dialog.dart';

class _NoopRepo implements Repository {
  @override
  final notebooksChanged = ChangeNotifier();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('what the pen and touch test reports (D12)', () {
    test('a pen with its side button erases', () {
      final d = describePointer(
          const PointerDownEvent(
              kind: PointerDeviceKind.stylus, buttons: kPrimaryStylusButton),
          erases: true,
          touchDrawing: TouchDrawing.auto);
      expect(d.device, 'Pen');
      expect(d.buttons, 'Side button pressed');
      expect(d.action, 'Erases');
    });

    test('a finger moves the page unless set to always draw', () {
      const down = PointerDownEvent(kind: PointerDeviceKind.touch);
      expect(
          describePointer(down, erases: false, touchDrawing: TouchDrawing.auto)
              .action,
          'Moves the page');
      expect(
          describePointer(down,
                  erases: false, touchDrawing: TouchDrawing.always)
              .action,
          'Draws (one finger)');
    });

    test('the middle mouse button moves the page', () {
      final d = describePointer(
          const PointerDownEvent(
              kind: PointerDeviceKind.mouse, buttons: kMiddleMouseButton),
          erases: false,
          touchDrawing: TouchDrawing.auto);
      expect(d.buttons, 'Middle button');
      expect(d.action, 'Moves the page');
    });

    testWidgets('the dialog shows what touched its area', (t) async {
      final repo = _NoopRepo();
      final app = AppState(repo);
      addTearDown(() {
        app.cancelPendingSave();
        app.dispose();
        repo.notebooksChanged.dispose();
      });
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPenTestDialog(context, app),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      final area = t.getCenter(find.byKey(const ValueKey('pen-test-area')));
      final g = await t.startGesture(area, kind: PointerDeviceKind.touch);
      await t.pump();
      expect(find.text('Finger'), findsOneWidget);
      expect(find.text('Moves the page'), findsOneWidget);
      await g.up();
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
    });
  });
}
