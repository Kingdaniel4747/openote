import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'page_canvas.dart' show spacePanHeld;
import 'package:flutter/services.dart';
import '../l10n/app_strings.dart';

import '../editor/board_block_view.dart';
import '../editor/code_block_view.dart';
import '../editor/file_block_view.dart';
import '../editor/flashcard_block_view.dart';
import '../editor/graph_block_view.dart';
import '../editor/substitute_block_view.dart';
import '../editor/image_block_view.dart';
import '../editor/math_block_view.dart';
import '../editor/table_block_view.dart';
import '../editor/text_block_view.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import '../theme/onote_theme.dart';
import '../theme/tokens.dart';
import '../ui/interface_scale.dart';
import '../ui/color_picker.dart';
import '../ui/context_menus.dart';
import '../ui/windows_window_frame.dart';
import 'canvas_controller.dart';
import 'portal_view.dart';

/// Selection chrome + move/resize for one block; dispatches content by type.
/// Interaction (F-4 fix): single tap on text/code/math enters editing
/// directly (OneNote behavior); drag moves (all selected move together);
/// Ctrl/Shift-click adds to the selection.
class BlockView extends StatefulWidget {
  const BlockView({
    super.key,
    required this.block,
    required this.app,
    required this.controller,
  });
  final Block block;
  final AppState app;
  final CanvasController controller;

  @override
  State<BlockView> createState() => _BlockViewState();
}

/// Where an auto-width text box must stop growing, in page units — a little
/// short of the viewport's right edge — or null when the ordinary growth
/// clamp ([TextBlockView.maxAutoW]) is reached first and the edge never
/// comes into it.
///
/// Floored at [TextBlockView.minAutoW]: a box created hard against the edge
/// still gets a usable width and pokes past rather than collapsing to a
/// sliver, which is the lesser of the two wrongs.
double? autoWidthEdgeCap({
  required double blockX,
  required double viewportRightPage,
  double buffer = 24,
}) {
  final room = viewportRightPage - buffer - blockX;
  if (room >= TextBlockView.maxAutoW) return null;
  return room < TextBlockView.minAutoW ? TextBlockView.minAutoW : room;
}

/// Screen-space chrome reserved AROUND the block's content, in page units.
///
/// Reserved rather than overflowed, and that is the whole trick.
/// `RenderBox.hitTest` rejects anything outside a box's own size — `Clip.none`
/// affects painting only — so the old chrome, drawn at negative offsets, was
/// mostly unclickable: of a 10px resize handle at `right: -6` only 4px could be
/// grabbed, and the duplicate/delete buttons at `top: -16` sat on top of the
/// block's own first line of text and stole clicks from it. Padding the render
/// box means every piece of chrome has a non-negative offset and is fully
/// hit-testable, while the content still paints at exactly (b.x, b.y).
const double _kChromePad = 8;
const double _kCornerHandle = 14;
const double _kEdgeHitHalfWidth = 7;
const double _kRotateRingWidth = 14;
const double _kRotatePad = _kCornerHandle + _kRotateRingWidth;
const double _kRotateRadius = _kCornerHandle / 2 + _kRotateRingWidth;

class _RotateRingClip extends CustomClipper<Path> {
  const _RotateRingClip();

  @override
  Path getClip(Size size) {
    final center = size.center(Offset.zero);
    final corner = center - const Offset(_kCornerHandle / 2, _kCornerHandle / 2);
    return Path.combine(
      PathOperation.difference,
      Path()..addOval(Offset.zero & size),
      Path()
        ..addRect(Rect.fromCenter(
            center: center, width: _kCornerHandle, height: _kCornerHandle))
        ..addRect(Offset.zero & Size(corner.dx, corner.dy)),
    );
  }

  @override
  bool shouldReclip(_RotateRingClip oldClipper) => false;
}

/// Height of the move bar — the strip above the content that is the ONLY place
/// a drag moves the container. OneNote's model, and the reason for it is that
/// a click-drag inside a text box means "select this text" to everyone who has
/// ever used a text box.
const double _kBarH = 30;

const double _kBoxRadius = 12;

/// The move bar as the top of the box: its fill, and the box's own outline
/// continued round its top corners, with no line between bar and box.
class _BarPainter extends CustomPainter {
  _BarPainter({required this.frame, required this.width, required this.fill});
  final Color frame;
  final double width;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    const r = _kBoxRadius;
    final body = RRect.fromRectAndCorners(Offset.zero & size,
        topLeft: const Radius.circular(r), topRight: const Radius.circular(r));
    canvas.drawRRect(body, Paint()..color = fill);
    if (frame.a == 0) return;
    // Inside the edge by half the stroke, as `Border.all` draws the box's.
    final h = width / 2;
    final ri = r - h;
    final edge = Path()
      ..moveTo(h, size.height)
      ..lineTo(h, r)
      ..arcToPoint(Offset(r, h), radius: Radius.circular(ri))
      ..lineTo(size.width - r, h)
      ..arcToPoint(Offset(size.width - h, r), radius: Radius.circular(ri))
      ..lineTo(size.width - h, size.height);
    canvas.drawPath(
        edge,
        Paint()
          ..color = frame
          ..style = PaintingStyle.stroke
          ..strokeWidth = width);
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.frame != frame || old.width != width || old.fill != fill;
}

class _BlockViewState extends State<BlockView> {
  bool _hoverBody = false;
  bool get _hover => _hoverBody;
  bool _dragUndoPushed = false;
  bool _resizeUndoPushed = false;
  Offset? _rotationHover;
  double? _rotationPointerAngle;
  double _rotationRawDegrees = 0;
  double? _rotationSnapDegrees;
  double? _rotationInitialAxis;
  final _mediaKey = GlobalKey();
  Offset get _rotationCenter {
    final box = _mediaKey.currentContext!.findRenderObject() as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  void _rotateStart(DragStartDetails details) {
    app.pushUndo();
    _rotationRawDegrees = b.rotation;
    _rotationSnapDegrees = null;
    _rotationInitialAxis = b.rotation % 90 == 0 ? b.rotation % 360 : null;
    final delta = details.globalPosition - _rotationCenter;
    _rotationPointerAngle = math.atan2(delta.dy, delta.dx);
  }

  void _rotateEnd() {
    _rotationPointerAngle = null;
    _handleGrabbed = false;
  }

  void _rotateUpdate(DragUpdateDetails details) {
    if (_rotationPointerAngle == null) return;
    final delta = details.globalPosition - _rotationCenter;
    final angle = math.atan2(delta.dy, delta.dx);
    final change = angle - _rotationPointerAngle!;
    // Accumulate the unsnapped pointer angle so small movements can still
    // leave a snap instead of repeatedly starting from the locked angle.
    _rotationRawDegrees =
        (_rotationRawDegrees + change * 180 / math.pi) % 360;
    b.rotation = _snapRotation(_rotationRawDegrees);
    _rotationPointerAngle = angle;
    app.updateBlock(b);
  }

  double _snapRotation(double degrees) {
    const snapIn = 1.5;
    const snapOut = 2.0;
    const startSnapOut = 1.0;
    double distance(double a, double b) =>
        ((a - b + 180) % 360 - 180).abs();
    // A straight object should be easy to start turning. Avoid immediately
    // catching it again in the wider approach zone as it leaves that axis.
    final initial = _rotationInitialAxis;
    if (initial != null) {
      final separation = distance(degrees, initial);
      if (separation <= startSnapOut) return initial;
      if (separation > snapIn) _rotationInitialAxis = null;
      return degrees;
    }
    final locked = _rotationSnapDegrees;
    if (locked != null && distance(degrees, locked) <= snapOut) {
      return locked;
    }
    final nearest = ((degrees / 90).round() * 90) % 360.0;
    _rotationSnapDegrees =
        distance(degrees, nearest) <= snapIn ? nearest : null;
    return _rotationSnapDegrees ?? degrees;
  }

  Offset? _touchMoveLast;
  Offset? _touchDoubleTapPosition;
  Offset? _holdMoveLastGlobal;
  bool _holdMovesObject = false;
  bool _holdObjectMoved = false;
  int? _fastTouchPointer;

  /// Whether the in-progress body drag is allowed to move the block. Editable
  /// blocks say no unless Alt is held — see [_bodyDragStart].
  bool _bodyDragMoves = false;

  /// Text-drag selection state, driven from the raw [Listener] rather than a
  /// gesture recognizer so it never has to win an arena against the field's
  /// own selection gestures.
  Offset? _pressGlobal;
  PointerDeviceKind? _pressKind;
  int? _selectBase;
  bool _textDragging = false;

  /// Whether the press that started this gesture landed on CHROME — the move
  /// bar, a resize handle, or the hit-padding — rather than on the block's own
  /// content.
  ///
  /// The raw [Listener] below wraps the whole stack, chrome included, so
  /// [_pointerMove] fired for a drag of the move bar just as it does for a drag
  /// across the text. On an editable block it took that for "start selecting
  /// text", opened the editor, and left the box in edit mode — so moving a text
  /// box by its bar put a caret in it, which is precisely what the bar exists
  /// to avoid. Resizing did the same thing, for the same reason.
  bool _pressOnChrome = false;

  /// A finger went down on a resize or rotate handle. Its swipe is the
  /// handle's gesture and must not be handed to PageCanvas as a page pan.
  bool _handleGrabbed = false;
  void _grabHandle(DragDownDetails _) => _handleGrabbed = true;

  Block get b => widget.block;
  AppState get app => widget.app;
  bool get selected => app.selectedIds.contains(b.id);
  bool get primary => app.selectedBlockId == b.id;
  bool get editing => app.editingBlockId == b.id;

  /// A click just opened this box with nothing in it and nothing typed
  /// since — OneNote-style: the caret is live but the box itself stays
  /// invisible (no border, no move bar, no resize handles) until the first
  /// keystroke. See [AppState.pendingEmptyBlockId].
  bool get _pendingEmpty => editing && app.pendingEmptyBlockId == b.id;

  bool get _editableType =>
      b.type == BlockType.text ||
      b.type == BlockType.code ||
      b.type == BlockType.math ||
      b.type == BlockType.table;

  /// Blocks inserted as objects share one interaction: tap uses the object's
  /// own UI, while a short hold picks up the whole container. Text and ink are
  /// excluded because holding those means text selection and lasso movement.
  bool get _fastHoldMovable =>
      b.type != BlockType.text &&
      b.type != BlockType.ink &&
      b.type != BlockType.unknown;

  /// Images and imported PDF pages use the same object menu on touch as they
  /// do for a mouse right-click. Keeping this narrow means a double-tap on a
  /// text box still does the expected editing gesture.
  bool get _touchMenuOnDoubleTap =>
      b.type == BlockType.image || b.content['pdf'] is String;

  void _tap() {
    if (_isBackdrop) return; // never joins the selection, see [_isBackdrop]
    if (app.tool == Tool.pen ||
        app.tool == Tool.ballpoint ||
        app.tool == Tool.shape ||
        app.tool == Tool.highlighter ||
        app.tool == Tool.eraser ||
        app.tool == Tool.lasso) {
      return;
    }
    final additive = HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (additive) {
      // Selection is additive on Ctrl/Shift click. Keeping an already chosen
      // object selected is intentional: a second click still belongs to the
      // object (open/edit), rather than unexpectedly removing it from a group.
      if (!selected) app.select(b.id, additive: true);
    } else if (_editableType) {
      // Where the click landed, so the caret goes there instead of jumping to
      // the end of the block. Only types whose editors CONSUME the token may
      // set it — a type that ignored it would leave it lying around, and the
      // next text box opened by any other route would jump its caret to a
      // point on a completely different block. Text consumes it in the
      // markdown engine; code consumes it in code_block_view (the
      // "doesn't respect click position" report); a math block consumes it
      // in math_block_view ("clicking into an equation just puts me at [a
      // fixed spot] every time").
      if (b.type == BlockType.text ||
          b.type == BlockType.code ||
          b.type == BlockType.math ||
          b.type == BlockType.table) {
        app.pendingCaretGlobal = _pressGlobal;
      }
      // OneNote-style pending caret (owner): clicking into an EXISTING but
      // still-empty text box gets the same no-chrome, arrow-keys-navigate
      // treatment as one the click just created — set before select()
      // notifies, so the very first build already sees it.
      if (b.type == BlockType.text &&
          (b.content['text'] as String? ?? '').trim().isEmpty) {
        app.pendingEmptyBlockId = b.id;
      }
      app.select(b.id, edit: true); // tap-to-edit (F-4)
      if (_pressKind == PointerDeviceKind.touch) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(WindowsWindowController.showTouchKeyboard());
        });
      }
    } else {
      app.select(b.id);
    }
  }

  // ── Pointer-level text selection ───────────────────────────────────────
  //
  // A non-editing text block renders read-only Markdown — there is no field to
  // drag-select in until the session exists. So the FIRST drag over the body
  // opens the editor, resolves the press point to a text offset, and extends
  // the selection from there. Done on the raw Listener because the pointer
  // route is pinned at down: it keeps arriving even once the widget tree under
  // the cursor has been replaced by the editing view.

  /// Is [global] over the chrome ring rather than the block's content?
  ///
  /// The content sits inside the same padding the build method applies —
  /// reserved around the move bar and handles, so anything
  /// outside that rectangle is the bar, a handle, or hit-padding. Derived from
  /// the geometry rather than tracked with a flag per control, so a chrome
  /// element added later is covered without anyone remembering to.
  bool _isChromeAt(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final local = box.globalToLocal(global);
    final s = box.size;
    return local.dy < _kBarH ||
        local.dx < _kChromePad ||
        local.dx > s.width - _cornerPad ||
        local.dy > s.height - _cornerPad;
  }

  void _pointerDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse &&
        ((e.buttons & kMiddleMouseButton) != 0 || spacePanHeld())) {
      return;
    }
    // A PDF/image printout is a backdrop, not a touch surface. Let every
    // finger reach PageCanvas so panning and pinch-zoom work over the sheet
    // just as they do in the empty margin. Stylus input is handled by the
    // canvas too while an ink tool is active.
    if (_locked && e.kind == PointerDeviceKind.touch) return;
    // A locked slide is the page behind the notes (D10): a left press is the
    // canvas's, so a selection box can start on it. Right-click stays here
    // for the slide's own menu, which is where Unlock is.
    if (_isBackdrop && (e.buttons & kPrimaryButton) != 0) return;
    // Lasso owns a finger dragged over an already selected item. Let the
    // canvas route it there instead of a block gesture claiming the pointer.
    if (app.tool == Tool.lasso && e.kind == PointerDeviceKind.touch) return;
    if ((e.kind == PointerDeviceKind.stylus ||
            e.kind == PointerDeviceKind.invertedStylus) &&
        (app.tool == Tool.select || app.tool == Tool.text)) {
      return;
    }
    // Child editors (notably boards and tables) can win the tap gesture before
    // BlockView sees an onTap. Selection belongs to the container, so establish
    // it from the raw primary down event. The child's button/cell still receives
    // the same pointer and keeps its normal short-tap behaviour.
    // Never while this block is being edited: selecting it again would end
    // the edit under the click that was meant to place the caret.
    if (_fastHoldMovable &&
        !_locked &&
        !selected &&
        !editing &&
        (e.buttons & kPrimaryButton) != 0) {
      final additive = HardwareKeyboard.instance.isShiftPressed ||
          HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      app.select(b.id, additive: additive);
    }
    app.claimedPointers.add(e.pointer);
    _pressGlobal = e.position;
    _pressKind = e.kind;
    _fastTouchPointer = _fastHoldMovable && e.kind == PointerDeviceKind.touch
        ? e.pointer
        : null;
    _pressOnChrome = _isChromeAt(e.position);
    _selectBase = null;
    _textDragging = false;
  }

  void _pointerMove(PointerMoveEvent e) {
    if (e.kind == PointerDeviceKind.mouse &&
        ((e.buttons & kMiddleMouseButton) != 0 || spacePanHeld())) {
      return;
    }
    final from = _pressGlobal;
    // A touch beginning on an object must still scroll the page naturally.
    // Its down remains claimed for a short tap, then a pre-hold swipe is
    // explicitly handed to PageCanvas. Only a completed hold can move this
    // object.
    if (_fastTouchPointer == e.pointer &&
        !_holdMovesObject &&
        !_handleGrabbed &&
        from != null &&
        (e.position - from).distance > kTouchSlop) {
      app.relinquishedTouchPointers.add(e.pointer);
      _fastTouchPointer = null;
    }
    if (from == null || !_editableType || _locked || _holdMovesObject) return;
    // A drag that began on the bar or a handle is a move or a resize. It must
    // never open the editor: the box keeps whatever edit state it already had.
    if (_pressOnChrome) return;
    if (!_textDragging && (e.position - from).distance < 4) return;
    if (HardwareKeyboard.instance.isAltPressed) return; // Alt-drag moves
    if (!_textDragging) {
      _textDragging = true;
      if (!editing) {
        if (b.type == BlockType.text) app.pendingCaretGlobal = from;
        app.select(b.id, edit: true);
        return; // the field appears next frame; extend from the move after
      }
    }
    final session = app.activeSession;
    if (session == null || app.editingBlockId != b.id) return;
    _selectBase ??= session.offsetAtGlobal(from);
    final base = _selectBase;
    final extent = session.offsetAtGlobal(e.position);
    if (base == null || extent == null) return;
    // The session's own post-frame caret placement runs AFTER this handler in
    // the same frame and would collapse the selection we just made. Once the
    // drag has taken over, it has nothing left to do.
    session.pendingCaretGlobal = null;
    session.setSelection(base, extent);
  }

  void _pointerUp(PointerEvent e) {
    _selectBase = null;
    _textDragging = false;
    _handleGrabbed = false;
    if (_fastTouchPointer == e.pointer) _fastTouchPointer = null;
    // _pressGlobal is left for _tap, which fires after the pointer is up.
  }

  void _dragStart(DragStartDetails d) {
    if (!selected) app.select(b.id);
    app.setDragging(true);
  }

  /// Ctrl, and NOT Alt, even though the ask said "ctrl or alt".
  ///
  /// Alt already means something here: Alt-drag on a text body is the escape
  /// hatch that moves the box instead of selecting its text (see
  /// [_bodyDragStart]). Giving Alt a second meaning during the same gesture
  /// would make the two indistinguishable. Shift is taken too — additive
  /// selection. Ctrl is free, and it is the half of the ask that survives.
  ///
  /// Meta is accepted alongside it because Ctrl-drag is not idiomatic on
  /// macOS, where Ctrl-click is the secondary click.
  static bool get _modeOverrideHeld =>
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isMetaPressed;

  void _drag(DragUpdateDetails d) {
    if (!_dragUndoPushed) {
      app.pushUndo();
      _dragUndoPushed = true;
    }
    if (!selected) app.select(b.id);
    // Read per MOVE, not at drag start: the whole point is that pressing or
    // releasing the key part way through a drag changes what happens next.
    app.snapOverride = _modeOverrideHeld;
    // This detector lives below the page transform, so delta is already in
    // page space. Dividing it by zoom again made a PDF move twice as far as
    // the finger at 50% zoom.
    final scale = widget.controller.scale;
    var delta = d.delta;
    if (b.type == BlockType.image) {
      final angle = b.rotation * math.pi / 180;
      delta = Offset(delta.dx * math.cos(angle) - delta.dy * math.sin(angle),
          delta.dx * math.sin(angle) + delta.dy * math.cos(angle));
    }
    app.moveSelectedBy(delta.dx, delta.dy);
    // Alignment guides (CANVAS-7). Computed after the move so the guide
    // reflects where the block actually is, and the snap nudges it flush.
    app.updateAlignGuides(scale);
  }

  void _dragEnd(DragEndDetails d) {
    _dragUndoPushed = false;
    // Settle in whatever mode is in force at the moment of release — "as soon
    // as i release it it goes back to grid". A key let go before the mouse
    // therefore snaps the block into the grid on drop, which is the reading
    // that lets you change your mind without starting the drag again.
    app.snapOverride = _modeOverrideHeld;
    app.applyAlignSnap();
    app.settleSelected();
    app.snapOverride = false;
    app.setDragging(false);
  }

  // Dragging the BODY of a text box means "select this text", so the body pan
  // is registered but declines to move unless Alt is held (the escape hatch)
  // or the block has no text to select — an image or an attachment, where
  // dragging the picture is unambiguous and matches OneNote.
  void _bodyDragStart(DragStartDetails d) {
    // An embed's body drag belongs to its SelectionArea, and a board's to
    // its card dragging — grabbing either by the body must not move the
    // block out from under the gesture. They move by their bar, or Alt-drag,
    // like a text box.
    // A graph's body drag PANS the graph, the same way an embed's belongs to
    // its selection and a board's to its cards. Grabbing one by the middle
    // must not slide the block out from under the gesture; it moves by its
    // bar, or by Alt-drag, like a text box.
    _bodyDragMoves = _locked
        ? false
        : (!_editableType &&
                b.type != BlockType.embed &&
                b.type != BlockType.board &&
                b.type != BlockType.graph &&
                b.type != BlockType.substitute) ||
            HardwareKeyboard.instance.isAltPressed;
    if (_bodyDragMoves) _dragStart(d);
  }

  void _bodyDrag(DragUpdateDetails d) {
    if (_bodyDragMoves) _drag(d);
  }

  void _bodyDragEnd(DragEndDetails d) {
    if (_bodyDragMoves) _dragEnd(d);
    _bodyDragMoves = false;
  }

  void _objectHoldStart(LongPressStartDetails d) {
    if (!_fastHoldMovable || _locked || app.touchCanvasGesture) return;
    _holdMovesObject = true;
    _holdObjectMoved = false;
    _textDragging = false;
    _selectBase = null;
    if (!selected || editing) app.select(b.id);
    app.setDragging(true);
    _holdMoveLastGlobal = d.globalPosition;
  }

  Offset _pageDragDelta(Offset global) =>
      global / (widget.controller.scale * InterfaceScale.actualOf(context));

  void _objectHoldMove(LongPressMoveUpdateDetails d) {
    if (!_holdMovesObject || app.touchCanvasGesture) return;
    final last = _holdMoveLastGlobal;
    if (last == null) return;
    final delta = _pageDragDelta(d.globalPosition - last);
    _holdMoveLastGlobal = d.globalPosition;
    if (delta.distanceSquared < .01) return;
    if (!_holdObjectMoved) {
      app.pushUndo();
      _holdObjectMoved = true;
    }
    app.moveSelectedBy(delta.dx, delta.dy);
    app.updateAlignGuides(widget.controller.scale);
  }

  void _objectHoldEnd(LongPressEndDetails d) {
    if (!_holdMovesObject) return;
    _holdMovesObject = false;
    _holdMoveLastGlobal = null;
    if (_holdObjectMoved) {
      app.applyAlignSnap();
      app.settleSelected();
    }
    _holdObjectMoved = false;
    app.setDragging(false);
  }

  Widget _withFastObjectHold(Widget child) {
    if (!_fastHoldMovable || _locked) return child;
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
            duration: const Duration(milliseconds: 300),
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.mouse,
            },
          ),
          (recognizer) {
            recognizer
              ..onLongPressStart = _objectHoldStart
              ..onLongPressMoveUpdate = _objectHoldMove
              ..onLongPressEnd = _objectHoldEnd;
          },
        ),
      },
      child: child,
    );
  }

  /// The strip above the block: the only place a drag moves the container.
  ///
  /// OneNote's model, adopted because it resolves an ambiguity that has no
  /// other answer — inside a text box, a click-drag means "select this text"
  /// to everybody, so the container needs somewhere else to be grabbed. It
  /// also gives block actions a home that isn't sitting on top of the block's
  /// own first line of text, and clicking it selects the whole container,
  /// which is the reliable way to get a text box into a multi-selection.
  Widget _moveBar(BuildContext context,
      {required Color frame,
      required double frameWidth,
      required Color fill,
      required Color primaryColor}) {
    final ink =
        selected || editing ? primaryColor : context.surfaces.textSecondary;
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: _dragStart,
        onPanUpdate: _drag,
        onPanEnd: _dragEnd,
        onTap: () => app.select(b.id),
        onSecondaryTapUp: (d) => showBlockMenu(context, app, b, d.globalPosition),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _kChromePad),
          child: CustomPaint(
            painter: _BarPainter(frame: frame, width: frameWidth, fill: fill),
            child: Stack(
              alignment: Alignment.center,
              children: [
                RotatedBox(
                  quarterTurns: 1,
                  child: Icon(Icons.drag_indicator, size: 13, color: ink),
                ),
                // Not on a box that is one of several chosen but not the
                // first: the selection's own bin deletes those.
                if (primary || !selected)
                  Positioned(
                    right: 3,
                    top: 0,
                    bottom: 0,
                    child: Row(children: [
                      _barButton(tr(context, 'Duplicate'), Icons.copy_all_outlined,
                          () => app.duplicateBlock(b.id), ink),
                      _barButton(tr(context, 'Delete'), Icons.close,
                          // Chosen, it goes with the rest of the selection;
                          // only hovered, it goes on its own.
                          () => selected
                              ? app.removeSelected()
                              : app.removeBlock(b.id), ink),
                    ]),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _barButton(
          String tip, IconData icon, VoidCallback onTap, Color ink) =>
      Tooltip(
        message: tip,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
            child: Icon(icon, size: 12, color: ink),
          ),
        ),
      );

  String _a11yLabel() {
    final t = switch (b.type) {
      BlockType.text => b.content['text'] as String? ?? '',
      BlockType.code => 'Code block. ${b.content['source'] as String? ?? ''}',
      BlockType.math =>
        'Equation. ${b.content['linearSource'] ?? b.content['latex'] ?? ''}',
      BlockType.image => 'Image',
      BlockType.file => 'Attachment: ${b.content['name'] ?? 'file'}',
      BlockType.flashcard => 'Flashcard: ${b.content['front'] ?? 'empty'}',
      BlockType.embed => 'Window to another page',
      BlockType.board => 'Task board',
      BlockType.graph => 'Graph of ${b.content['latex'] ?? 'an equation'}',
      BlockType.substitute => 'Evaluate ${b.content['latex'] ?? 'an equation'}',
      _ => '${b.type.name} block',
    };
    return t.trim().isEmpty ? '${b.type.name} block' : t;
  }

  /// True for a background layer that must not be moved or resized —
  /// currently an imported PDF slide (see `export/pdf_import.dart`).
  bool get _locked => b.content['locked'] == true;
  bool get _isPdf => b.content['pdf'] is String;
  double get _cornerPad =>
      b.type == BlockType.image ? _kRotatePad : _kCornerHandle;

  /// A locked picture or slide behaves like background (D10). A locked text
  /// box only stays put; typing in it is still allowed.
  bool get _isBackdrop => _locked && !_editableType;

  /// Pictures and PDF pages are documents, not freeform rectangles. Their
  /// resize handles therefore scale both dimensions together. Tables, boards
  /// and file cards deliberately keep independent dimensions.
  bool get _scalesProportionally => _isPdf || b.type == BlockType.image;

  /// Height is only draggable for blocks that own one. A text block's height
  /// comes from its text, so a height handle there would fight the content.
  bool get _canResizeHeight =>
      b.type == BlockType.text ||
      b.type == BlockType.ink ||
      b.type == BlockType.image ||
      b.type == BlockType.table ||
      b.h != null;

  void _resize(DragUpdateDetails d) => _resizeBy(d, width: true, height: false);

  /// Resize by a drag delta (CANVAS-4).
  ///
  /// [width]/[height] pick which axes the handle drives, so the same code
  /// serves the right edge, the bottom edge and the corner.
  ///
  /// **Ink scales with its block.** OneNote does this, and the alternative —
  /// clipping — silently destroys strokes the moment a box is made smaller.
  /// Stroke coordinates are page-absolute (Ink Spec §3), so they are scaled
  /// about the block's own origin, which is what keeps the drawing where the
  /// user put it relative to the box.
  void _resizeBy(
    DragUpdateDetails d, {
    required bool width,
    required bool height,
  }) {
    if (!_resizeUndoPushed) {
      app.pushUndo();
      _resizeUndoPushed = true;
    }
    final oldW = b.w;
    final oldH = b.h ?? app.renderSizes[b.id]?.height;
    // Gesture deltas below the canvas transform are already page units.
    const scale = 1.0;
    if (b.type == BlockType.table && width && height && oldH != null) {
      final previous = (b.content['tableScale'] as num?)?.toDouble() ?? 1;
      final delta = (d.delta.dx / oldW + d.delta.dy / oldH) / 2;
      final next = (previous * (1 + delta)).clamp(.25, 8.0);
      final factor = next / previous;
      b.w *= factor;
      b.h = oldH * factor;
      b.content['tableScale'] = next;
      app.updateBlock(b);
      return;
    }
    if (_scalesProportionally) {
      // A PDF or image is a document/picture, never a freeform rectangle.
      // Every handle scales it as one unit. For a corner drag, use the axis
      // that moved further in relative terms, so diagonal movement feels
      // natural without distorting the source.
      final naturalW = (b.content['naturalW'] as num?)?.toDouble();
      final naturalH = (b.content['naturalH'] as num?)?.toDouble();
      final sourceH = oldH ??
          (naturalW != null && naturalW > 0 && naturalH != null && naturalH > 0
              ? oldW * naturalH / naturalW
              : oldW * 1.414);
      final byWidth = (oldW + d.delta.dx / scale) / oldW;
      final byHeight = (sourceH + d.delta.dy / scale) / sourceH;
      final requestedFactor = width && height
          ? (byWidth - 1).abs() >= (byHeight - 1).abs()
              ? byWidth
              : byHeight
          : width
              ? byWidth
              : byHeight;
      final factor = requestedFactor.clamp(.1, 8.0);
      // Clamp the scale once; independent width/height clamps distort images.
      final bounded = factor.clamp(
        (80 / oldW).clamp(0.0, double.infinity),
        4000 / oldW,
      );
      b.w = oldW * bounded;
      b.h = sourceH * bounded;
      // Keep the opposite image corner fixed in page space as its local
      // frame scales. The unrotated top-left is not the visual corner.
      final angle = b.rotation * math.pi / 180;
      final dw = (b.w - oldW) / 2, dh = (b.h! - sourceH) / 2;
      b.x += (math.cos(angle) - 1) * dw - math.sin(angle) * dh;
      b.y += math.sin(angle) * dw + (math.cos(angle) - 1) * dh;
      app.updateBlock(b);
      setState(() {});
      return;
    }

    if (width) {
      // Manual resize locks the width (text boxes stop auto-growing).
      if (b.type == BlockType.text) b.content['autoWidth'] = false;
      b.w = (b.w + d.delta.dx / scale).clamp(80.0, 4000.0);
    }
    if (height && oldH != null) {
      b.h = (oldH + d.delta.dy / scale).clamp(40.0, 4000.0);
    }

    if (b.type == BlockType.ink) {
      _scaleInk(
        sx: width && oldW > 0 ? b.w / oldW : 1.0,
        sy: height && oldH != null && oldH > 0 && b.h != null
            ? b.h! / oldH
            : 1.0,
      );
    }
    app.updateBlock(b);
  }

  /// Scale every stroke coordinate about the block's origin.
  void _scaleInk({required double sx, required double sy}) {
    if (sx == 1.0 && sy == 1.0) return;
    final strokes = b.content['strokes'];
    if (strokes is! List) return;
    for (final raw in strokes) {
      if (raw is! Map) continue;
      final xs = raw['x'], ys = raw['y'];
      if (xs is List) {
        for (var i = 0; i < xs.length; i++) {
          final v = xs[i];
          if (v is num) xs[i] = b.x + (v - b.x) * sx;
        }
      }
      if (ys is List) {
        for (var i = 0; i < ys.length; i++) {
          final v = ys[i];
          if (v is num) ys[i] = b.y + (v - b.y) * sy;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).colorScheme.primary;

    // Auto-width text boxes are measured HERE (parent build) so the box grows
    // in the same frame the text changes — no wrapping-before-resize lag. We
    // only measure the box being *edited* (the sole time width must track
    // content live); other blocks reuse their stored width, so panning/zooming
    // never re-measures every text box. The measured width is written back to
    // the model so persistence, export, and hit-testing agree with the screen.
    double? displayW = b.w;
    // Measured in BOTH modes, not just while editing. Measuring only the
    // block being edited meant an auto-width box carried whatever width it
    // was created with until you first clicked into it, and then snapped to
    // its real width — the "slight horizontal growth when editing" report.
    // The measurement is memoised, so the read-mode cost is a map lookup.
    // (Imported boxes are `autoWidth: false` — OneNote gave them a real
    // width — so this does not disturb an imported layout.)
    if (b.type == BlockType.text && b.content['autoWidth'] != false) {
      displayW = TextBlockView.autoWidth(b, dark: dark);
      // "It should automatically stop growing before going off the screen."
      // A box near the right edge stops at the viewport and PINS there —
      // the same one-way `autoWidth: false` latch a manual resize sets — so
      // it wraps like a fixed box from then on and can still be dragged
      // wider by hand. Checked only while EDITING, which is the only time a
      // box grows: applying it in read mode would make zooming in reflow
      // every box near the edge, because the viewport edge in page units
      // moves with the zoom. (A zero viewport means there is no canvas — a
      // bare test harness — and no edge to stop at.)
      if (editing && widget.controller.viewport.width > 0) {
        final cap = autoWidthEdgeCap(
          blockX: b.x,
          viewportRightPage: widget.controller
              .screenToPage(Offset(widget.controller.viewport.width, 0))
              .dx,
        );
        if (cap != null && displayW > cap) {
          displayW = cap;
          b.content['autoWidth'] = false;
        }
      }
      b.w = displayW;
    }
    // Math sizes itself: equations are tall/wide in ways a stored width can't
    // anticipate, and clamping them into the box scaled them illegibly small.
    // A null width lets the container wrap the rendered equation; the measured
    // size flows back through _MeasureSize below so w/h (hit-testing, marquee,
    // culling, export) track what's actually on screen.
    if (b.type == BlockType.math && !editing) {
      displayW = null;
    }

    final content = switch (b.type) {
      BlockType.text => TextBlockView(block: b, app: app),
      BlockType.math => MathBlockView(block: b, app: app),
      BlockType.image => ImageBlockView(block: b, app: app),
      BlockType.code => CodeBlockView(block: b, app: app),
      BlockType.table => TableBlockView(block: b, app: app),
      BlockType.file => FileBlockView(block: b, app: app),
      BlockType.flashcard => FlashcardBlockView(block: b, app: app),
      BlockType.embed => PortalBlockView(block: b, app: app),
      BlockType.board => BoardBlockView(block: b, app: app),
      BlockType.graph => GraphBlockView(block: b, app: app),
      BlockType.substitute => SubstituteBlockView(block: b, app: app),
      _ => Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            'Unsupported block: ${b.type.name}',
            style: const TextStyle(color: OnoteColors.graphite400),
          ),
        ),
    };
    // Expose content to assistive tech (PLAT-5).
    final labelled = Semantics(
      container: true,
      label: _a11yLabel(),
      selected: selected,
      child: content,
    );

    // While an ink tool is active, blocks are inert — the pen draws OVER
    // them instead of dragging/editing them (fixes ink-over-block dragging).
    final inkToolActive = app.tool == Tool.pen ||
        app.tool == Tool.ballpoint ||
        app.tool == Tool.shape ||
        app.tool == Tool.highlighter ||
        app.tool == Tool.eraser ||
        app.tool == Tool.lasso;

    final hoverChrome = _hover && const {
      BlockType.text, BlockType.code, BlockType.image, BlockType.table,
      BlockType.file,
    }.contains(b.type);
    final showChrome = !inkToolActive && !_locked && !_pendingEmpty &&
        (selected || editing || hoverChrome);
    final showResize = showChrome && (primary || hoverChrome);
    // The frame, shared by the box and its bar so the two are one outline.
    final hoverFrame = dark ? OnoteColors.night300 : OnoteColors.paper300;
    final frameWidth = primary && !editing ? 2.0 : 1.0;
    final frameColor = editing
        ? primaryColor.withValues(alpha: .55)
        : selected
            ? primaryColor
            : _hover
                ? hoverFrame
                : Colors.transparent;
    final boxFill = dark ? OnoteColors.night50 : OnoteColors.paper0;
    // Opaque, because it covers the box's top edge where the two meet.
    final barFill = Color.alphaBlend(
        (selected || editing ? primaryColor : context.surfaces.textPrimary)
            .withValues(
                alpha: selected || editing
                    ? (dark ? .24 : .14)
                    : (dark ? .08 : .05)),
        boxFill);
    // Handles belong to the outline they sit on.
    final handleColor =
        (selected || editing ? primaryColor : hoverFrame).withValues(alpha: 1);

    const devices = {
      // Trackpad two-finger scrolls arrive as PointerPanZoom events, which
      // drag recognizers would otherwise claim — hovering a block and
      // scrolling must pan the CANVAS, never move the block. A physical
      // trackpad click-drag reports as a mouse pointer, so deliberate drags
      // still work with the trackpad excluded here.
      PointerDeviceKind.mouse,
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    };

    const directDevices = {
      PointerDeviceKind.mouse,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    };
    final body = MouseRegion(
      cursor: _editableType && !editing
          ? SystemMouseCursors.text
          : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        supportedDevices: directDevices,
        onTap: editing ? null : _tap,
        onSecondaryTapUp: editing
            ? null
            : (d) => showBlockMenu(context, app, b, d.globalPosition),
        // A locked block (an imported PDF slide) is an annotation surface: it
        // must not move when the pen misses, or the whole point of writing on
        // it is lost.
        onPanStart:
            editing || _locked || _fastHoldMovable ? null : _bodyDragStart,
        onPanUpdate: editing || _locked || _fastHoldMovable ? null : _bodyDrag,
        onPanEnd: editing || _locked || _fastHoldMovable ? null : _bodyDragEnd,
        child: Container(
          width: displayW,
          height: b.h,
          constraints: const BoxConstraints(minHeight: 36),
          decoration: !_pendingEmpty
              ? BoxDecoration(
                  // A chosen fill beats the hover/selection surface: the border
                  // still carries those states, and a translucent tint the user
                  // picked must not flicker opaque every time the mouse crosses it.
                  // **The other end of a graph's link.** A tint, not a border,
                  // because the border already carries selection — and only while
                  // one end of the link is chosen, which is what
                  // `graphLinkHighlight` answers. Derived on every build, never
                  // stored: this must not dirty the page or survive the click.
                  color: app.graphLinkHighlight(b)?.withValues(alpha: 0.14) ??
                      onoteColorFromHex(b.content['bg'] as String?) ??
                      // **Hover does not fill.** The owner: *"Hovering over a box
                      // makes its background solid, this makes aligning with other
                      // objects more difficult and is different to how it will be
                      // rendered."* Both halves are true — a solid ground hides the
                      // gridline and the box beside it just as you are lining them
                      // up, and it is a shape the page will never print. The border
                      // below already says "this one", which is what hover is for.
                      (editing || selected ? boxFill : Colors.transparent),
                  // Square at the top while the bar is there: the bar's own
                  // corners are the box's, so the two read as one shape.
                  borderRadius: showChrome
                      ? const BorderRadius.vertical(
                          bottom: Radius.circular(_kBoxRadius))
                      : BorderRadius.circular(_kBoxRadius),
                  border: Border.all(width: frameWidth, color: frameColor),
                )
              // OneNote-style: no visible box at all until the first
              // keystroke — not even the faint hover/selection tint.
              : const BoxDecoration(),
          child: labelled,
        ),
      ),
    );

    // A finger never moves a sheet by accident: hold once to pick it up and
    // then drag. Hold an already selected sheet without moving to open its
    // object menu, the touch equivalent of a right-click.
    final touchable = GestureDetector(
      supportedDevices: const {PointerDeviceKind.touch},
      // A touch tap has the same intent as a mouse click: text enters edit
      // mode (and requests Windows' tablet keyboard), other objects select.
      // Requiring a second tap left tablet-mode users unable to type.
      onTap: editing || _locked ? null : _tap,
      onDoubleTapDown: editing || !_touchMenuOnDoubleTap
          ? null
          : (d) => _touchDoubleTapPosition = d.globalPosition,
      onDoubleTap: editing || !_touchMenuOnDoubleTap
          ? null
          : () {
              final position = _touchDoubleTapPosition;
              if (position != null) showBlockMenu(context, app, b, position);
            },
      onPanStart: editing || _locked || _fastHoldMovable || !selected
          ? null
          : (d) {
              if (app.touchCanvasGesture) return;
              app.pushUndo();
              app.setDragging(true);
              _touchMoveLast = d.globalPosition;
            },
      onPanUpdate: editing || _locked || _fastHoldMovable || !selected
          ? null
          : (d) {
              if (app.touchCanvasGesture) return;
              final last = _touchMoveLast;
              if (last == null) return;
              // Global, not local: the local frame moves with the box and is
              // already scaled, so local deltas lagged or overshot (D15).
              final delta = _pageDragDelta(d.globalPosition - last);
              _touchMoveLast = d.globalPosition;
              app.moveSelectedBy(
                delta.dx,
                delta.dy,
              );
            },
      onPanEnd: editing || _locked || _fastHoldMovable
          ? null
          : (_) {
              if (app.touchCanvasGesture) {
                _touchMoveLast = null;
                app.setDragging(false);
                return;
              }
              if (_touchMoveLast == null) return;
              _touchMoveLast = null;
              app.settleSelected();
              app.setDragging(false);
            },
      // A locked object still answers a held finger with its menu (Unlock,
      // Duplicate …); it just cannot be moved by it.
      onLongPressStart: _fastHoldMovable || editing
          ? null
          : (d) {
              if (selected || _locked) {
                showBlockMenu(context, app, b, d.globalPosition);
                return;
              }
              app.select(b.id);
              app.pushUndo();
              app.setDragging(true);
              _touchMoveLast = d.globalPosition;
            },
      onLongPressMoveUpdate: _fastHoldMovable || editing || _locked
          ? null
          : (d) {
              if (app.touchCanvasGesture) return;
              final last = _touchMoveLast;
              if (last == null) return;
              // Global, not local: the local frame moves with the box and is
              // already scaled, so local deltas lagged or overshot (D15).
              final delta = _pageDragDelta(d.globalPosition - last);
              _touchMoveLast = d.globalPosition;
              app.moveSelectedBy(
                delta.dx,
                delta.dy,
              );
            },
      onLongPressEnd: (details) {
        if (_fastHoldMovable) return;
        if (app.touchCanvasGesture) {
          _touchMoveLast = null;
          app.setDragging(false);
          return;
        }
        if (_touchMoveLast == null) return;
        _touchMoveLast = null;
        app.settleSelected();
        app.setDragging(false);
      },
      child: body,
    );

    final radians = b.type == BlockType.image ? b.rotation * math.pi / 180 : 0.0;
    return Positioned(
      // Shifted by the reserved chrome so the CONTENT still paints at
      // (b.x, b.y) — renderSizes, marquee, culling and export all continue to
      // mean the content box.
      left: b.x - _kChromePad,
      top: b.y - _kBarH,
      child: Transform.rotate(
        angle: radians,
        // The content centre lies below the centre of the asymmetric chrome.
        origin: Offset((_kChromePad - _cornerPad) / 2,
            (_kBarH - _cornerPad) / 2),
        child: IgnorePointer(
          ignoring: inkToolActive,
          // Raw pointer stream: claims the pointer so the canvas ignores it, and
          // drives text drag-selection. `deferToChild` (the default) means the
          // reserved margin does NOT claim clicks that miss the content — a
          // click just outside a box still creates a new text box.
          child: MouseRegion(
            hitTestBehavior: HitTestBehavior.deferToChild,
            onEnter: (_) => setState(() => _hoverBody = true),
            onExit: (_) => setState(() => _hoverBody = false),
            child: Listener(
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerUp,
            onPointerCancel: _pointerUp,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    _kChromePad,
                    _kBarH,
                    _cornerPad,
                    _cornerPad,
                  ),
                  child: _MeasureSize(
                    onChange: (size) {
                      app.renderSizes[b.id] = size;
                      // Keep the model width in sync for self-sizing math blocks
                      // (see displayW above) so hit-testing/export match the
                      // screen. Silent sync — no notify, no updatedAt churn.
                      if (b.type == BlockType.math &&
                          (size.width - b.w).abs() > 2) {
                        b.w = size.width;
                      }
                    },
                    child: SizedBox(
                      key: _mediaKey,
                      child: _withFastObjectHold(touchable),
                    ),
                  ),
                ),
                if (showChrome)
                  Positioned(
                    left: 0,
                    right: _cornerPad - _kChromePad,
                    top: 0,
                    height: _kBarH,
                    child: _moveBar(context,
                        frame: frameColor,
                        frameWidth: frameWidth,
                        fill: barFill,
                        primaryColor: primaryColor),
                  ),
                // Resize handles. Now that the chrome sits INSIDE the render
                // box, each handle's full visual extent is grabbable instead of
                // the 4px sliver that was all the old negative offsets left
                // inside the box.
                if (showResize) ...[
                  Positioned(
                    right: _cornerPad - _kEdgeHitHalfWidth,
                    top: _kBarH,
                    bottom: _cornerPad,
                    width: 2 * _kEdgeHitHalfWidth,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeLeftRight,
                      child: GestureDetector(
                        // Opaque, or the strip is grabbable only over the pill:
                        // the default deferToChild hit-tests only where a child
                        // painted, so the cursor changed across the whole edge
                        // (MouseRegion is the full strip) while the drag worked
                        // on the 10×28 handle alone — "I cannot resize it
                        // unless I'm directly over the grab bar".
                        behavior: HitTestBehavior.opaque,
                        supportedDevices: devices,
                        onPanUpdate: _resize,
                        onPanDown: _grabHandle,
                        onPanEnd: (_) {
                          _resizeUndoPushed = false;
                          _handleGrabbed = false;
                        },
                        onPanCancel: () => _handleGrabbed = false,
                        child: Center(
                          child: Container(
                            width: 10,
                            height: 28,
                            decoration: BoxDecoration(
                              color: handleColor,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Bottom edge (CANVAS-4). Only offered when the
                  // block has a real height to drive: an auto-height text box
                  // is sized by its content, and a handle that fought the text
                  // would be a control that appears not to work.
                  if (_canResizeHeight) ...[
                    Positioned(
                      left: _kChromePad,
                      right: _cornerPad,
                      bottom: _cornerPad - _kEdgeHitHalfWidth,
                      height: 2 * _kEdgeHitHalfWidth,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeUpDown,
                        child: GestureDetector(
                          behavior:
                              HitTestBehavior.opaque, // whole strip, as above
                          supportedDevices: devices,
                          onPanUpdate: (d) =>
                              _resizeBy(d, width: false, height: true),
                          onPanDown: _grabHandle,
                          onPanEnd: (_) {
                            _resizeUndoPushed = false;
                            _handleGrabbed = false;
                          },
                          onPanCancel: () => _handleGrabbed = false,
                          child: Center(
                            child: Container(
                              width: 28,
                              height: 10,
                              decoration: BoxDecoration(
                                color: handleColor,
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  // Keep the annulus and resize handle as siblings so a pan
                  // starting in the ring belongs to rotation alone.
                  if (primary && b.type == BlockType.image)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      width: 2 * _kRotateRadius,
                      height: 2 * _kRotateRadius,
                      child: ClipPath(
                        clipper: const _RotateRingClip(),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.none,
                          onEnter: (e) =>
                              setState(() => _rotationHover = e.localPosition),
                          onHover: (e) =>
                              setState(() => _rotationHover = e.localPosition),
                          onExit: (_) {
                            if (mounted) setState(() => _rotationHover = null);
                          },
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            supportedDevices: devices,
                            onPanDown: _grabHandle,
                            onPanStart: _rotateStart,
                            onPanUpdate: _rotateUpdate,
                            onPanEnd: (_) => _rotateEnd(),
                            onPanCancel: _rotateEnd,
                            child: Stack(children: [
                              Positioned(
                                right: 6,
                                bottom: 6,
                                child: Tooltip(
                                  message: tr(context, 'Rotate'),
                                  child: Icon(Icons.rotate_right,
                                      size: OnoteIcon.sm, color: primaryColor),
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    right: _cornerPad - _kCornerHandle,
                    bottom: _cornerPad - _kCornerHandle,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeDownRight,
                      child: GestureDetector(
                        supportedDevices: devices,
                        onPanUpdate: (d) =>
                            _resizeBy(d, width: true, height: _canResizeHeight),
                        onPanDown: _grabHandle,
                        onPanEnd: (_) {
                          _resizeUndoPushed = false;
                          _handleGrabbed = false;
                        },
                        onPanCancel: () => _handleGrabbed = false,
                        child: Container(
                          width: _kCornerHandle,
                          height: _kCornerHandle,
                          decoration: BoxDecoration(
                            color: handleColor,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (primary && b.type == BlockType.image && _rotationHover != null)
                    Positioned(
                      right: 2 * _kRotateRadius - _rotationHover!.dx - OnoteIcon.md,
                      bottom: 2 * _kRotateRadius - _rotationHover!.dy - OnoteIcon.md,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: boxFill,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.rotate_right,
                              size: OnoteIcon.md, color: primaryColor),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }
}

/// Reports the child's laid-out size (post-frame) so the app can hit-test,
/// cull, and fit auto-height blocks accurately.
class _MeasureSize extends StatefulWidget {
  const _MeasureSize({required this.onChange, required this.child});
  final void Function(Size) onChange;
  final Widget child;

  @override
  State<_MeasureSize> createState() => _MeasureSizeState();
}

class _MeasureSizeState extends State<_MeasureSize> {
  Size? _last;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = context.size;
      if (size != null && size != _last) {
        _last = size;
        widget.onChange(size);
      }
    });
    return widget.child;
  }
}
