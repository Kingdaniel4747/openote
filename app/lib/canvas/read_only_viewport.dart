import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';

import 'canvas_controller.dart';

/// The page in the browser view: it can be scrolled and zoomed, never edited.
///
/// Every pointer stops here, so no block, stroke or text field below ever sees
/// one. Dragging (mouse, finger or pen) moves the page; two fingers pinch to
/// zoom. The mouse wheel and trackpad gestures are handled by the canvas'
/// own outer listener, which still receives them.
class ReadOnlyViewport extends StatefulWidget {
  const ReadOnlyViewport(
      {super.key, required this.controller, required this.child});

  final CanvasController controller;
  final Widget child;

  @override
  State<ReadOnlyViewport> createState() => _ReadOnlyViewportState();
}

class _ReadOnlyViewportState extends State<ReadOnlyViewport> {
  final _points = <int, Offset>{};

  void _move(PointerMoveEvent e) {
    final before = _points[e.pointer];
    if (before == null) return;
    if (_points.length == 1) {
      if (e.kind == PointerDeviceKind.mouse && e.buttons == 0) return;
      widget.controller.panBy(e.localPosition - before);
    } else if (_points.length == 2) {
      final other = _points.entries.firstWhere((p) => p.key != e.pointer).value;
      final oldDist = (before - other).distance;
      final newDist = (e.localPosition - other).distance;
      final oldFocal = (before + other) / 2, newFocal = (e.localPosition + other) / 2;
      widget.controller.panBy(newFocal - oldFocal);
      if (oldDist > 1) widget.controller.zoomAt(newFocal, newDist / oldDist);
    }
    _points[e.pointer] = e.localPosition;
  }

  void _up(PointerEvent e) {
    _points.remove(e.pointer);
    if (_points.isEmpty) widget.controller.release(Offset.zero);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _points[e.pointer] = e.localPosition,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: AbsorbPointer(child: widget.child),
      );
}
