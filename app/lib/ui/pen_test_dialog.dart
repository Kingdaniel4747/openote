import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../canvas/windows_pen_buttons.dart';
import '../l10n/app_strings.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'onote_dialog.dart';

/// Settings ▸ Pen and touch test (D12): shows what the pen, a finger and the
/// buttons report, and what a page makes of it with a drawing tool in hand.
/// So a report about input can be answered with what the device really sends.
Future<void> showPenTestDialog(BuildContext context, AppState app) =>
    showOnoteDialog<void>(
      context: context,
      builder: (_) => _PenTestDialog(app: app),
    );

/// What one pointer event is, in words: the device, its buttons, and what a
/// page does with it while a drawing tool is selected. Pure, so it is tested
/// without a pen.
({String device, String buttons, String action}) describePointer(
  PointerEvent e, {
  required bool erases,
  required TouchDrawing touchDrawing,
}) {
  switch (e.kind) {
    case PointerDeviceKind.stylus:
    case PointerDeviceKind.invertedStylus:
      final side = (e.buttons & kPrimaryStylusButton) != 0 ||
          (e.buttons & kSecondaryStylusButton) != 0;
      return (
        device: e.kind == PointerDeviceKind.invertedStylus
            ? 'Pen (back end)'
            : 'Pen',
        buttons: side ? 'Side button pressed' : 'No button',
        action: e is PointerHoverEvent
            ? (erases ? 'Hovering, will erase' : 'Hovering')
            : erases
                ? 'Erases'
                : 'Writes',
      );
    case PointerDeviceKind.touch:
      return (
        device: 'Finger',
        buttons: 'No button',
        action: touchDrawing == TouchDrawing.always
            ? 'Draws (one finger)'
            : 'Moves the page',
      );
    case PointerDeviceKind.mouse:
      final middle = (e.buttons & kMiddleMouseButton) != 0;
      final right = (e.buttons & kSecondaryMouseButton) != 0;
      return (
        device: 'Mouse',
        buttons: middle
            ? 'Middle button'
            : right
                ? 'Right button'
                : (e.buttons & kPrimaryMouseButton) != 0
                    ? 'Left button'
                    : 'No button',
        action: middle
            ? 'Moves the page'
            : right
                ? 'Opens the menu'
                : (e.buttons & kPrimaryMouseButton) != 0
                    ? 'Writes'
                    : 'Nothing',
      );
    default:
      return (
        device: 'Trackpad',
        buttons: 'No button',
        action: 'Moves the page'
      );
  }
}

class _PenTestDialog extends StatefulWidget {
  const _PenTestDialog({required this.app});
  final AppState app;

  @override
  State<_PenTestDialog> createState() => _PenTestDialogState();
}

class _PenTestDialogState extends State<_PenTestDialog> {
  final _pen = WindowsPenButtons();
  PointerEvent? _last;

  @override
  void initState() {
    super.initState();
    _pen.attach();
    _pen.addListener(_refresh);
  }

  @override
  void dispose() {
    _pen.removeListener(_refresh);
    _pen.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  void _show(PointerEvent e) => setState(() => _last = e);

  @override
  Widget build(BuildContext context) {
    final e = _last;
    final d = e == null
        ? null
        : describePointer(e,
            erases: _pen.erases(e), touchDrawing: widget.app.touchDrawing);
    final pressure = e != null &&
            (e.kind == PointerDeviceKind.stylus ||
                e.kind == PointerDeviceKind.invertedStylus) &&
            e is! PointerHoverEvent &&
            e.pressureMax > 0
        ? '${(e.pressure / e.pressureMax * 100).round()} %'
        : '–';
    final scheme = Theme.of(context).colorScheme;
    Widget line(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: OnoteSpace.x2),
          child: Row(children: [
            SizedBox(width: 120, child: AppText(label, style: OnoteType.small)),
            Expanded(child: AppText(value, style: OnoteType.uiStrong)),
          ]),
        );
    return AlertDialog(
      title: Text(tr(context, 'Pen and touch test')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppText(
                'Touch, write or press a button in the box. '
                'Nothing is saved.',
                style: OnoteType.small),
            const SizedBox(height: OnoteSpace.x4),
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _show,
              onPointerMove: _show,
              onPointerHover: _show,
              onPointerUp: _show,
              child: Container(
                key: const ValueKey('pen-test-area'),
                height: 180,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: OnoteRadius.lgAll,
                  border: Border.all(color: scheme.outlineVariant),
                ),
              ),
            ),
            const SizedBox(height: OnoteSpace.x4),
            line('Device', d?.device ?? '–'),
            line('Buttons', d?.buttons ?? '–'),
            line('Pressure', pressure),
            line('On a page', d?.action ?? '–'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr(context, 'Close')),
        ),
      ],
    );
  }
}
