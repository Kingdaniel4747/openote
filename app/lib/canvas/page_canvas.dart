import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat;
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../model/models.dart';
import '../state/app_state.dart';
import '../theme/onote_theme.dart';
import '../theme/tokens.dart';
import '../ui/context_menus.dart';
import '../ui/selection_toolbar.dart';
import '../ui/transfer_progress.dart';
import 'handwriting_spell_layer.dart';
import 'block_view.dart';
import 'align_guides.dart';
import 'canvas_controller.dart';
import 'media_drop.dart';
import 'ink_painter.dart';
import 'ink_eraser.dart';
import 'shape_geometry.dart';
import 'page_title_view.dart';
import 'windows_pen_buttons.dart';
import 'writing_touch_guard.dart';

/// The page canvas (CANVAS-1 v0.3): an auto-growing page surface on a neutral
/// backdrop. Select-mode input model (style guide §8):
///   · click empty page (nothing selected)  → create text box, type (CANVAS-3)
///   · click empty page (something selected)→ deselect
///   · drag empty page                      → marquee multi-select (CANVAS-7)
///   · click ink                            → select ink block; drag moves it
///   · middle-drag                          → pan · Ctrl+scroll → zoom
///   · trackpad pan/pinch                   → pan/zoom · two-finger touch → pinch
class PageCanvas extends StatefulWidget {
  const PageCanvas({super.key, required this.state});
  final AppState state;

  @override
  State<PageCanvas> createState() => _PageCanvasState();
}

/// Whether a selection box [marquee] takes in [block] (D11): it has to cover
/// at least half of it, so grazing a corner on the way past leaves it behind.
bool marqueeCatches(Rect marquee, Rect block) {
  final area = block.width * block.height;
  if (area <= 0) return marquee.overlaps(block);
  final hit = marquee.intersect(block);
  if (hit.width <= 0 || hit.height <= 0) return false;
  return hit.width * hit.height >= area / 2;
}

/// A locked picture or PDF slide: background, not one of the things on the
/// page (D10). Must match `BlockView._isBackdrop`.
bool _isBackdrop(Block b) =>
    b.content['locked'] == true &&
    b.type != BlockType.text &&
    b.type != BlockType.code &&
    b.type != BlockType.math &&
    b.type != BlockType.table;

enum _DragMode { none, pending, marquee, moveSelection, pan }

class _PageCanvasState extends State<PageCanvas> {
  double get _scrollGain => .60 * app.panSensitivity;
  Stroke? _wet;
  final WindowsPenButtons _windowsPen = WindowsPenButtons();
  int? _windowsInkPointer;
  bool _buttonOverride = false;
  int _overrideToolRevision = -1;
  bool _pendingErase = false;
  bool _inkContactActive = false;
  bool _invertedInkContact = false;
  bool _penCursorActive = false;

  bool _deliberateTouch(int pointer) {
    final binding = WidgetsBinding.instance;
    return binding is WritingTouchBinding &&
        (binding as WritingTouchBinding)
            .writingTouchGuard
            .isNavigationPointer(pointer);
  }

  bool get _deliberateTouchGesture =>
      _touches.isNotEmpty && _touches.keys.every(_deliberateTouch);

  void _trackCursorDevice(PointerEvent event) {
    if (event.kind == PointerDeviceKind.touch) return;
    final pen = event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (_penCursorActive != pen) setState(() => _penCursorActive = pen);
  }

  Tool _penReturnTool = Tool.pen;
  Tool _contactTool = Tool.pen;
  int? _penToolRevision;
  bool _selectAfterPenButtonRelease = false;
  PointerDownEvent? _fingerInkDown;
  Offset? _eraserScreen;
  Timer? _shapeHold;
  final List<Offset> _shapeRaw = [];
  String? _shapeKind;
  Offset? _shapeLastMotion;

  void _windowsPenChanged() {
    if (!mounted) return;
    if (_windowsPen.nativeInRange) _penCursorActive = true;
    if (_windowsPen.nativeInRange &&
        _touches.isNotEmpty &&
        !_deliberateTouchGesture) {
      _rejectTouchSequence = true;
      app.touchCanvasGesture = true;
      _touchVelocity = Offset.zero;
      controller.stopMotion();
    }
    _pendingErase = _windowsPen.hasNativeState
        ? _windowsPen.nativeEraser
        : _invertedInkContact;
    _setContactErase(_pendingErase);
    _showPenButtonTool(_pendingErase);
    setState(() {});
  }

  /// A barrel press or release can happen while the nib is still touching the
  /// page. Commit the ink before erasing; never join a pen segment across an
  /// erased section. The next move starts a fresh segment after release.
  void _setContactErase(bool erase) {
    if (!_inkContactActive || _gestureErase == erase) return;
    if (erase) _finishWetStroke();
    _gestureErase = erase;
    _contactTool = erase ? Tool.eraser : _penReturnTool;
    if (!erase && _eraserScreen != null) {
      setState(() => _eraserScreen = null);
    }
  }

  void _showPenButtonTool(bool erase) {
    // A deliberate toolbar choice supersedes the tool remembered by an old
    // barrel-button gesture, even if the pen is still hovering.
    if (_buttonOverride && _overrideToolRevision != app.toolChoiceRevision) {
      _buttonOverride = false;
      _selectAfterPenButtonRelease = false;
    }
    if (erase) {
      if (!_buttonOverride) {
        _penReturnTool = (app.tool == Tool.pen ||
                app.tool == Tool.highlighter ||
                app.tool == Tool.ballpoint ||
                app.tool == Tool.lasso)
            ? app.tool
            : app.preferredInkTool;
      }
      _buttonOverride = true;
      _overrideToolRevision = app.toolChoiceRevision;
      if (app.tool != Tool.eraser) app.setTool(Tool.eraser, temporary: true);
    } else if (_buttonOverride) {
      _buttonOverride = false;
      app.setTool(_selectAfterPenButtonRelease ? Tool.select : _penReturnTool,
          temporary: true);
      _selectAfterPenButtonRelease = false;
    }
  }

  /// Bumped per wet-ink point so ONLY the ink layer repaints (the painter
  /// listens via `repaint:`). A setState per pointer move rebuilt every
  /// visible block at stylus rate — the "inking feels sluggish" report.
  final ValueNotifier<int> _wetTick = ValueNotifier(0);
  final GlobalKey _eyedropperCaptureKey = GlobalKey();
  int? _eyedropperPointer;
  PointerDeviceKind? _eyedropperPointerKind;
  Offset? _eyedropperPosition;
  Color? _eyedropperPreview;
  bool _eyedropperSampling = false;
  bool _eraseUndoPushed = false;
  bool _eraseChanged = false;
  Offset? _lastErasePoint;
  bool _moveUndoPushed = false;

  _DragMode _mode = _DragMode.none;
  Offset _downScreen = Offset.zero;
  Offset _marqueeStartPage = Offset.zero;
  Offset _marqueeEndPage = Offset.zero;
  Offset _lastScreen = Offset.zero;

  /// What kind of pointer went down, decided when a pending drag commits:
  /// a mouse or pen drag on empty page is a marquee, a FINGER drag is a pan.
  /// "On touch screens, by default dragging with a finger should pan around
  /// the page, it shouldn't be the selector tool" — the platform convention
  /// everywhere touch exists, and marquee stays reachable with a pen or a
  /// mouse. A finger TAP still does everything a click does.
  PointerDeviceKind _downKind = PointerDeviceKind.mouse;

  // Two-finger touch pinch tracking.
  final Map<int, Offset> _touches = {};
  bool _rejectTouchSequence = false;
  double? _pinchStartDist;
  Offset? _pinchStartFocal;
  double? _pinchStartScale;
  Offset? _pinchStartOffset;
  bool _pinchFramePending = false;
  double _pzLastScale = 1.0;
  bool _pzZooming = false;
  Offset _pzVelocity = Offset.zero;
  DateTime? _pzLastMotionAt;
  Offset? _mousePosition;

  Offset _touchVelocity = Offset.zero;
  DateTime? _lastTouchMove;
  Offset? _touchPanStart;
  bool _touchPanActive = false;
  bool _multiTouchSeen = false;

  Offset? _rulerCenter;
  double _rulerAngle = 0;
  double _rulerLength = 360;
  final Map<int, Offset> _rulerPointers = {};
  Offset _rulerStartCenter = Offset.zero;
  Offset _rulerStartFocal = Offset.zero;
  double _rulerStartAngle = 0;
  double _rulerStartLength = 360;
  double _rulerStartSpan = 1;
  double _rulerStartTouchAngle = 0;
  double? _rulerSnapAngle;

  /// A block may own a single touch for direct object movement. We still
  /// record that contact here, passively, so a second finger can always turn
  /// the interaction into a canvas pinch. Before this, a PDF claimed the
  /// first finger and the canvas could never discover the pair.
  final Set<int> _blockOwnedTouches = {};

  /// The pointer of a trackpad pan/pinch a block has claimed for itself
  /// (a graph, panning its own window) — null once nothing has. Latched
  /// for the gesture's whole lifetime; see the comment on
  /// `onPointerPanZoomStart` for why this is not re-checked per update.
  int? _panZoomClaimedBy;
  int? _middlePanPointer;

  /// The press began on a locked slide (D10), see [_overBackdrop].
  bool _downOnBackdrop = false;
  Offset? _middlePanLast;

  bool _beginMiddlePan(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.mouse ||
        ((e.buttons & kMiddleMouseButton) == 0 && !spacePanHeld())) {
      return false;
    }
    _middlePanPointer = e.pointer;
    _middlePanLast = e.localPosition;
    app.claimedPointers.remove(e.pointer);
    return true;
  }

  bool _moveMiddlePan(PointerMoveEvent e) {
    if (_middlePanPointer != e.pointer) return false;
    final last = _middlePanLast ?? e.localPosition;
    controller.panBy(e.localPosition - last);
    _middlePanLast = e.localPosition;
    return true;
  }

  bool _endMiddlePan(PointerEvent e) {
    if (_middlePanPointer != e.pointer) return false;
    _middlePanPointer = null;
    _middlePanLast = null;
    return true;
  }

  // Lasso-select (INK-7): the freeform loop being drawn, in page space.
  List<Offset>? _lasso;
  int? _lassoMovePointer;
  Offset _lassoMoveLast = Offset.zero;

  AppState get app => widget.state;
  CanvasController get controller => app.canvas;

  void _eyedropperDown(PointerDownEvent event) {
    _eyedropperPointer = event.pointer;
    _eyedropperPointerKind = event.kind;
    _eyedropperPosition = event.localPosition;
    _eyedropperPreview = null;
    unawaited(_previewEyedropperColor());
    setState(() {});
  }

  void _eyedropperMove(PointerMoveEvent event) {
    if (_eyedropperPointer != event.pointer) return;
    _eyedropperPosition = event.localPosition;
    if (!_eyedropperSampling) unawaited(_previewEyedropperColor());
    setState(() {});
  }

  Future<Color?> _colorAtEyedropperPosition(Offset position) async {
    final render = _eyedropperCaptureKey.currentContext?.findRenderObject();
    if (render is! _EyedropperRenderBoundary || !mounted) return null;
    ui.Image? image;
    try {
      final pixelRatio = MediaQuery.devicePixelRatioOf(context);
      if (render.size.isEmpty) return null;
      final x = (position.dx * pixelRatio)
          .floor()
          .clamp(0, (render.size.width * pixelRatio).ceil() - 1);
      final y = (position.dy * pixelRatio)
          .floor()
          .clamp(0, (render.size.height * pixelRatio).ceil() - 1);
      // Read only the sampled physical pixel, not the entire page image.
      image = await render.samplePixel(
        Rect.fromLTWH(
            x / pixelRatio, y / pixelRatio, 1 / pixelRatio, 1 / pixelRatio),
        pixelRatio: pixelRatio,
      );
      final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
      if (bytes == null || !mounted) return null;
      final data = bytes.buffer.asUint8List();
      return Color.fromARGB(data[3], data[0], data[1], data[2]);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
    }
  }

  Future<void> _previewEyedropperColor() async {
    final position = _eyedropperPosition;
    final pointer = _eyedropperPointer;
    if (position == null || pointer == null) return;
    _eyedropperSampling = true;
    final color = await _colorAtEyedropperPosition(position);
    _eyedropperSampling = false;
    if (!mounted || !app.inkEyedropperActive || _eyedropperPointer != pointer) {
      return;
    }
    // A newer move can arrive while the boundary is being read. Do not paint
    // its older colour below the current crosshair.
    if (_eyedropperPosition == position && color != null) {
      setState(() => _eyedropperPreview = color);
    } else if (_eyedropperPosition != position) {
      unawaited(_previewEyedropperColor());
    }
  }

  Future<void> _eyedropperUp(PointerUpEvent event) async {
    if (_eyedropperPointer != event.pointer) return;
    _eyedropperPointer = null;
    _eyedropperPosition = event.localPosition;
    final color = await _colorAtEyedropperPosition(event.localPosition);
    if (!mounted) return;
    if (color != null) {
      final hex = '${(color.r * 255).round().toRadixString(16).padLeft(2, '0')}'
              '${(color.g * 255).round().toRadixString(16).padLeft(2, '0')}'
              '${(color.b * 255).round().toRadixString(16).padLeft(2, '0')}'
          .toUpperCase();
      app.setCustomInkColor(hex);
      app.recolorSelectedInk('#$hex');
      app.rememberCustomColor(hex);
    }
    app.setInkEyedropperActive(false);
    setState(() {
      _eyedropperPosition = null;
      _eyedropperPointerKind = null;
      _eyedropperPreview = null;
    });
  }

  bool get _inkTool =>
      app.tool == Tool.pen ||
      app.tool == Tool.ballpoint ||
      app.tool == Tool.highlighter ||
      app.tool == Tool.eraser ||
      app.tool == Tool.shape;

  bool get _shapeEnabled =>
      app.shapeRecognition &&
      !app.rulerVisible &&
      (_contactTool == Tool.pen || _contactTool == Tool.ballpoint);

  bool _onPaper(Offset point) =>
      !app.pageProps.pdfOnly || (Offset.zero & app.pageSize()).contains(point);

  /// True while a file drag hovers the page, for the drop affordance.
  bool _dragOver = false;

  /// True while the CURRENT ink gesture erases regardless of the selected
  /// tool: the pen's tail (invertedStylus — that end IS an eraser), or its
  /// barrel button held while drawing, which is the one signal a pen button
  /// reliably reaches an application as. The OS maps whatever physical
  /// button the pen has onto it; arbitrary per-button OS actions never reach
  /// us, so this is the half of the pen-buttons ask a cross-platform app can
  /// honour.
  bool _gestureErase = false;

  /// Abandon the stroke in progress without committing it — used when a second
  /// finger lands, turning what looked like a draw into a pinch. Without this
  /// the first finger of every two-finger gesture would leave a stray mark.
  void _cancelWetStroke() {
    _shapeHold?.cancel();
    _shapeRaw.clear();
    _shapeKind = null;
    _shapeLastMotion = null;
    _windowsInkPointer = null;
    _inkContactActive = false;
    _invertedInkContact = false;
    _gestureErase = false;
    _eraseUndoPushed = false;
    if (_wet != null) setState(() => _wet = null);
  }

  bool get _lassoTool => app.tool == Tool.lasso;

  /// Decoded strokes per ink block, tagged with the `updatedAt` they were
  /// decoded at: strokes are decoded once per edit, not on every frame
  /// (§7a.6 — no hot-path JSON decoding).
  ///
  /// Keyed by **block id alone**, with the revision stored alongside, so a block
  /// that changes replaces its own entry. The previous key was
  /// `'$id#$updatedAt'` with a `length > 128 → clear()` guard, which meant a
  /// continuous erase gesture (every pointer sample bumps `updatedAt`) piled up
  /// 128 dead entries and then wiped the cache for *every* block on the page,
  /// forcing a full re-decode mid-gesture.
  final Map<String, ({int rev, List source, List<Stroke> strokes})>
      _strokeCache = {};

  List<Stroke> _strokesOf(Block b) {
    final source = b.content['strokes'] as List;
    final hit = _strokeCache[b.id];
    // Undo restores a new list with the original timestamp.
    if (hit != null &&
        hit.rev == b.updatedAt &&
        identical(hit.source, source) &&
        hit.strokes.length == source.length) {
      return hit.strokes;
    }
    final decoded = [
      for (final sj in source)
        Stroke.fromJson((sj as Map).cast<String, dynamic>()),
    ];
    _strokeCache[b.id] = (rev: b.updatedAt, source: source, strokes: decoded);
    return decoded;
  }

  @override
  void dispose() {
    controller.stopMotion();
    _shapeHold?.cancel();
    app.touchCanvasGesture = false;
    app.relinquishedTouchPointers.clear();
    _windowsPen.removeListener(_windowsPenChanged);
    _windowsPen.dispose();
    _wetTick.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // A controller outlives the keyed page widget. Do not carry the previous
    // page's virtual runway into the next note.
    controller.resetPageBounds();
    controller.pdfPresentation = app.pageProps.pdfOnly;
    _windowsPen.addListener(_windowsPenChanged);
    _windowsPen.attach();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.setPageBounds(
        app.pageSize(),
        growsTrailingEdges: !app.pageProps.pdfOnly && !app.pageProps.isPaged,
      );
      // Restore this page's remembered view if the user actually adjusted it
      // (§7a.5); otherwise fit the page width so content placed off to the
      // right — e.g. imported images at their OneNote offsets — is visible on
      // open instead of sitting off-screen. A stored default view (100%,
      // top-left) counts as "unadjusted" and gets the fit.
      final mem = app.pageId == null ? null : app.viewFor(app.pageId!);
      if (mem != null && !(mem[0] == 1.0 && mem[1] == 0.0 && mem[2] == 0.0)) {
        controller.jumpTo(mem[0], Offset(mem[1], mem[2]));
        controller.clampToPage();
      } else if (app.pageProps.pdfOnly) {
        controller.fitPdfWidth();
      } else {
        controller.fitWidth(app.contentExtent().right);
      }
    });
  }

  // ── Ink capture (page-space, Ink Data Spec §1) ──────────────────────────

  void _inkDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _rejectTouchSequence = _touches.isNotEmpty && !_deliberateTouchGesture;
      if (_rejectTouchSequence) app.touchCanvasGesture = true;
      _touchVelocity = Offset.zero;
      controller.stopMotion();
    }
    if (_beginRulerPointer(e)) return;
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      // Return to selection only when contact temporarily enabled ink.
      // An explicit drawing choice stays selected between strokes.
      _penToolRevision = app.tool == Tool.select || app.tool == Tool.text
          ? app.toolChoiceRevision
          : null;
      _showPenButtonTool(_windowsPen.erasesAtContact(e));
      if (app.tool == Tool.select || app.tool == Tool.text) {
        app.setTool(app.preferredInkTool, temporary: true);
      }
      app.requestDrawTab();
    }
    if (_windowsPen.enabled ||
        e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      if (_windowsInkPointer != null && _windowsInkPointer != e.pointer) return;
      _windowsInkPointer = e.pointer;
    }
    app.claimedPointers.remove(e.pointer); // keep the claim set tidy
    // The pen's own erase signals, per gesture: the tail end, or the barrel
    // button held at contact. (kPrimaryStylusButton shares its bit with
    // kSecondaryButton, which is exactly how Windows reports a barrel press —
    // the kind guard is what keeps a right-click mouse drag from erasing.)
    // Windows additionally observes native pen flags and rechecks on moves.
    // Other platforms keep their existing contact-time behavior.
    _gestureErase = _windowsPen.erasesAtContact(e);
    final stylus = e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    if (stylus) _pendingErase = _gestureErase;
    _contactTool = !stylus && _buttonOverride ? _penReturnTool : app.tool;
    _inkContactActive = stylus;
    _invertedInkContact = e.kind == PointerDeviceKind.invertedStylus &&
        !_windowsPen.hasNativeState;
    final pt = _snapToRuler(
      _clampToPagePoint(controller.screenToPage(e.localPosition)),
    );
    if (!_onPaper(controller.screenToPage(e.localPosition))) return;
    if (_contactTool == Tool.eraser || _gestureErase) {
      setState(() => _eraserScreen = e.localPosition);
      _eraseAt(pt);
      return;
    }
    _beginWetStroke(e, pt);
  }

  void _beginWetStroke(PointerEvent e, Offset pt) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = OnoteColors.drawingColors(
      dark: dark,
      highlighter: _contactTool == Tool.highlighter,
    );
    final colorIndex = app.inkColorFor(_contactTool);
    final color = colors[colorIndex % colors.length];
    final customColor = app.customInkColorFor(_contactTool);
    // The first swatch is "automatic": ordinary paper ink follows the
    // application theme even after it has been written.  A PDF/image is a
    // fixed background, so it deliberately receives a real colour instead.
    final fixedBackdrop = app.pageProps.pdfOnly || _hasFixedBackdropAt(pt);
    _shapeHold?.cancel();
    _shapeKind = null;
    _shapeRaw.clear();
    _shapeLastMotion = null;
    if (_shapeEnabled) {
      _shapeLastMotion = pt;
    }
    setState(() {
      _wet = Stroke(
        tool: _contactTool == Tool.highlighter
            ? 'highlighter'
            : _contactTool == Tool.ballpoint || app.rulerVisible
                ? 'ballpoint'
                : 'pen',
        colorHex: customColor != null
            ? '#$customColor'
            : colorIndex == 0 &&
                    !fixedBackdrop &&
                    _contactTool != Tool.highlighter
                ? 'auto'
                : '#${((fixedBackdrop && colorIndex == 0 && _contactTool != Tool.highlighter ? OnoteColors.graphite900 : color).toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
        size: app.penSize,
        opacity: _contactTool == Tool.highlighter ? 0.4 : 1.0,
      );
      _addPoint(e, pt);
    });
  }

  void _inkMove(PointerMoveEvent e) {
    if (_updateRulerPointer(e)) return;
    if (_windowsPen.enabled && _windowsInkPointer != e.pointer) return;
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _pendingErase = _windowsPen.erases(e);
      _setContactErase(_pendingErase);
      _showPenButtonTool(_pendingErase);
    }
    if (!_onPaper(controller.screenToPage(e.localPosition))) {
      _finishWetStroke();
      return;
    }
    if (_contactTool == Tool.eraser || _gestureErase) {
      if (_eraserScreen != e.localPosition) {
        setState(() => _eraserScreen = e.localPosition);
      }
      _eraseAt(controller.screenToPage(e.localPosition));
      return;
    }
    if (_wet == null) {
      if ((_windowsPen.enabled || app.pageProps.pdfOnly) &&
          (_contactTool == Tool.pen ||
              _contactTool == Tool.ballpoint ||
              _contactTool == Tool.highlighter)) {
        // Re-entering a PDF starts a segment; never bridge the off-paper gap.
        _beginWetStroke(
          e,
          _snapToRuler(
            _clampToPagePoint(controller.screenToPage(e.localPosition)),
          ),
        );
      }
      return;
    }
    // Repaint-only: grow the stroke and nudge the ink painter. No setState —
    // rebuilding every visible block per point made inking sluggish.
    _addPoint(
      e,
      _snapToRuler(_clampToPagePoint(controller.screenToPage(e.localPosition))),
    );
    _wetTick.value++;
  }

  Offset _clampToPagePoint(Offset p) =>
      Offset(math.max(0, p.dx), math.max(0, p.dy));

  Offset _rulerCenterForViewport() {
    final v = controller.viewport;
    return _rulerCenter ?? Offset(v.width / 2, math.min(v.height / 2, 210));
  }

  /// Pull a pen point onto either long edge of the on-screen ruler, but only
  /// while it is genuinely close to that edge. Ordinary handwriting elsewhere
  /// on the page therefore remains completely unaffected.
  Offset _snapToRuler(Offset pagePoint) {
    if (!app.rulerVisible || controller.viewport == Size.zero) {
      return pagePoint;
    }
    final center = _rulerCenterForViewport();
    final screen = controller.pageToScreen(pagePoint);
    final direction = Offset(math.cos(_rulerAngle), math.sin(_rulerAngle));
    final normal = Offset(-direction.dy, direction.dx);
    final relative = screen - center;
    final along = (relative.dx * direction.dx + relative.dy * direction.dy)
        .clamp(-_rulerLength / 2, _rulerLength / 2);
    final across = relative.dx * normal.dx + relative.dy * normal.dy;
    // The rule is 48 screen pixels thick. Keep the entire ink width just
    // outside its edge, rather than placing the stroke inside the ruler.
    final edge = 24.0 + app.penSize * controller.scale / 2 + 1;
    final edgeOffset = across >= 0 ? edge : -edge;
    final candidate = center + direction * along + normal * edgeOffset;
    if ((screen - candidate).distance > 24) return pagePoint;
    return controller.screenToPage(candidate);
  }

  bool _hasFixedBackdropAt(Offset point) => app.blocks.any(
        (b) =>
            b.type == BlockType.image &&
            _blockRect(b).contains(point) &&
            (b.content['background'] == true ||
                b.content['pdf'] is String ||
                b.content['blob'] is String),
      );

  void _addPoint(PointerEvent e, Offset pagePt) {
    final w = _wet!;
    if (_shapeEnabled) {
      if (_shapeKind != null) {
        _rewriteWetShape(pagePt);
        return;
      }
      _shapeRaw.add(pagePt);
      final last = _shapeLastMotion;
      // Normal digitizer jitter must not restart the hold countdown. Only a
      // deliberate move away from the hold point arms a fresh countdown.
      if (last == null || (pagePt - last).distance > 12) {
        _shapeLastMotion = pagePt;
        _shapeHold?.cancel();
        // Snapping is a deliberate gesture: finish the rough outline, then
        // keep the pen down and still briefly. Normal handwriting
        // never pauses in this exact state, so it remains ordinary ink.
        _shapeHold = Timer(const Duration(milliseconds: 900), _snapWetShape);
      }
    }
    w.x.add(pagePt.dx);
    w.y.add(pagePt.dy);
    // Ballpoint ink has a deliberately constant width. Leaving the pressure
    // channel empty also keeps old readers compatible: it is the established
    // representation for a stroke without pressure samples.
    if (w.tool != 'ballpoint') {
      w.p.add(
        e.pressure.isFinite && e.pressureMax > 0
            ? (e.pressure / e.pressureMax).clamp(0.0, 1.0)
            : 0.5,
      );
    }
    w.t.add(nowMs() - w.strokeStart);
  }

  List<Offset>? _recognisedOutline;
  Offset? _shapeResizeStart;
  Offset? _shapeResizeCenter;
  double _shapeResizeAngle = 0;

  void _snapWetShape() {
    final w = _wet;
    if (!mounted || w == null) return;
    final shape = recogniseShape(_shapeRaw);
    if (shape == null) return;
    _shapeKind = shape.kind;
    _recognisedOutline = shape.points;
    _shapeResizeStart = _shapeRaw.last;
    var bounds = Rect.fromPoints(shape.points.first, shape.points.last);
    for (final p in shape.points) {
      bounds = bounds.expandToInclude(p & Size.zero);
    }
    _shapeResizeCenter = bounds.center;
    final startVector = _shapeResizeStart! - _shapeResizeCenter!;
    _shapeResizeAngle = math.atan2(startVector.dy, startVector.dx);
    // Recognised geometry always uses constant-width ink.
    // InkPainter holds the wet Stroke by reference. Replacing it without a
    // rebuild kept the rough stroke visible until PointerUp even though the
    // recognised geometry already existed. One rebuild at recognition time
    // makes the snapped shape visible while the stylus is still down.
    setState(() {
      _wet = Stroke(
        tool: switch (shape.kind) {
          'line' => 'ballpoint',
          'rectangle' => 'shape-rectangle',
          'triangle' => 'shape-triangle',
          _ => 'shape-circle',
        },
        colorHex: w.colorHex,
        size: w.size,
        opacity: w.opacity,
        strokeStart: w.strokeStart,
      );
    });
    _rewriteWetShape(_shapeRaw.last);
    _wetTick.value++;
  }

  void _rewriteWetShape(Offset end) {
    final w = _wet;
    final original = _recognisedOutline;
    if (w == null || original == null || _shapeKind == null) return;
    List<Offset> outline;
    if (_shapeKind == 'line') {
      outline = [original.first, end];
    } else {
      final center = _shapeResizeCenter!;
      final startVector = _shapeResizeStart! - center;
      final currentVector = end - center;
      final initial = startVector.distance;
      final factor = initial < 1
          ? 1.0
          : (currentVector.distance / initial).clamp(.1, 10.0);
      final angle = math.atan2(currentVector.dy, currentVector.dx);
      // A circle is rotationally identical. Polygons, however, follow the
      // pen around their centre while the tip remains down, so the same hold
      // gesture can resize and rotate them without another tool.
      final rotation =
          _shapeKind == 'ellipse' ? 0.0 : angle - _shapeResizeAngle;
      final c = math.cos(rotation), s = math.sin(rotation);
      outline = [
        for (final p in original)
          center +
              Offset(
                    (p.dx - center.dx) * c - (p.dy - center.dy) * s,
                    (p.dx - center.dx) * s + (p.dy - center.dy) * c,
                  ) *
                  factor,
      ];
    }
    // Filled-looking gaps in recognised rectangles/triangles came from a
    // sparse final segment after resizing. Every closed recognised outline is
    // explicitly closed before it is sampled into the rendered stroke.
    if (_shapeKind != 'line' &&
        outline.isNotEmpty &&
        outline.last != outline.first) {
      outline = [...outline, outline.first];
    }
    final points = sampleOutline(outline, 2);
    w.x
      ..clear()
      ..addAll(points.map((p) => p.dx));
    w.y
      ..clear()
      ..addAll(points.map((p) => p.dy));
    w.p.clear();
    w.t
      ..clear()
      ..addAll(List.generate(points.length, (i) => i * 8));
  }

  void _inkUp(PointerUpEvent e) {
    if (_endRulerPointer(e)) return;
    if (_windowsPen.enabled ||
        e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      if (_windowsInkPointer != e.pointer) return;
      _windowsInkPointer = null;
    }
    _inkContactActive = false;
    _invertedInkContact = false;
    _eraseUndoPushed = false;
    _commitErase();
    _gestureErase = false;
    if (_eraserScreen != null) setState(() => _eraserScreen = null);
    _finishWetStroke(keepDot: true);
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _pendingErase = _windowsPen.nativeInRange && _windowsPen.nativeEraser;
      _showPenButtonTool(_pendingErase);
      if (_penToolRevision == app.toolChoiceRevision && !_buttonOverride) {
        app.setTool(Tool.select, temporary: true);
      } else if (_penToolRevision == app.toolChoiceRevision &&
          _buttonOverride) {
        _selectAfterPenButtonRelease = true;
      }
      _penToolRevision = null;
    }
  }

  void _finishWetStroke({bool keepDot = false}) {
    _lastErasePoint = null;
    _shapeHold?.cancel();
    final w = _wet;
    if (w == null || w.x.isEmpty || (!keepDot && w.x.length < 2)) {
      _shapeHold?.cancel();
      _shapeRaw.clear();
      _shapeKind = null;
      _shapeLastMotion = null;
      setState(() => _wet = null);
      return;
    }
    // A tap is a dot, using the existing two-point stroke representation.
    if (w.x.length == 1) {
      w.x.add(w.x.first);
      w.y.add(w.y.first);
      if (w.p.isNotEmpty) w.p.add(w.p.first);
      w.t.add(w.t.first);
    }
    app.pushUndo();
    Block? target;
    for (final b in app.blocks.reversed) {
      if (b.type == BlockType.ink &&
          nowMs() - b.updatedAt < 2000 &&
          (b.content['strokes'] as List).length < 512) {
        target = b;
        break;
      }
    }
    target ??= app.addBlock(
      Block(type: BlockType.ink, x: 0, y: 0, content: {'strokes': []}),
      recordUndo: false,
    );
    (target.content['strokes'] as List).add(w.toJson());
    _refitInkBounds(target);
    app.updateBlock(target);
    setState(() => _wet = null);
    _shapeRaw.clear();
    _shapeKind = null;
    _shapeLastMotion = null;
  }

  /// Clip the entire swept disk, including the space between pointer samples.
  void _eraseAt(Offset pt) {
    if (!_eraseUndoPushed) {
      app.pushUndo();
      _eraseUndoPushed = true;
    }
    final radius = app.eraserSize / 2 / controller.scale;
    final previous = _lastErasePoint ?? pt;
    _lastErasePoint = pt;
    final sweep = Rect.fromPoints(previous, pt).inflate(radius + 20);
    final wholeStroke = app.eraserMode == EraserMode.stroke;
    var changed = false;
    for (final b in app.blocks.where((b) => b.type == BlockType.ink)) {
      final rect = _blockRect(b);
      if (rect.right < sweep.left ||
          rect.left > sweep.right ||
          rect.bottom < sweep.top ||
          rect.top > sweep.bottom) {
        continue;
      }
      final strokes = b.content['strokes'] as List;
      final decoded = _strokesOf(b);
      final out = <Map<String, dynamic>>[];
      final survivors = <Stroke>[];
      var blockChanged = false;
      for (var i = 0; i < decoded.length; i++) {
        final s = decoded[i];
        final fragments = eraseStroke(
            s, previous, pt, radius + visibleStrokeWidth(s) / 2,
            wholeStroke: wholeStroke);
        if (fragments == null) {
          out.add((strokes[i] as Map).cast<String, dynamic>());
          survivors.add(s);
        } else {
          blockChanged = true;
          out.addAll(fragments.map((s) => s.toJson()));
          survivors.addAll(fragments);
        }
      }
      if (blockChanged) {
        changed = true;
        b.content['strokes'] = out;
        app.invalidateInkStorage(b);
        _strokeCache[b.id] =
            (rev: b.updatedAt, source: out, strokes: survivors);
        if (out.isNotEmpty) _refitInkBounds(b, survivors);
      }
    }
    if (changed) {
      app.blocks.removeWhere((b) =>
          b.type == BlockType.ink && (b.content['strokes'] as List).isEmpty);
      _eraseChanged = true;
      setState(() {});
    }
  }

  void _commitErase() {
    if (!_eraseChanged) {
      _lastErasePoint = null;
      return;
    }
    _eraseChanged = false;
    _lastErasePoint = null;
    app.commitCanvasEdit();
  }

  void _refitInkBounds(Block b, [List<Stroke>? decoded]) {
    var mnx = double.infinity, mny = double.infinity, mxx = -1e18, mxy = -1e18;
    for (final s in decoded ??
        [
          for (final sj in b.content['strokes'] as List)
            Stroke.fromJson((sj as Map).cast<String, dynamic>()),
        ]) {
      final bb = s.bounds();
      mnx = math.min(mnx, bb.minX);
      mny = math.min(mny, bb.minY);
      mxx = math.max(mxx, bb.maxX);
      mxy = math.max(mxy, bb.maxY);
    }
    if (mnx.isFinite) {
      b
        ..x = mnx
        ..y = mny
        ..w = mxx - mnx
        ..h = mxy - mny;
    }
  }

  // ── Lasso-select ink (INK-7) ────────────────────────────────────────────

  void _lassoDown(PointerDownEvent e) {
    if (_beginRulerPointer(e)) return;
    if (_windowsPen.erases(e)) {
      _inkDown(e);
      return;
    }
    if (e.kind == PointerDeviceKind.stylus) app.requestDrawTab();
    app.claimedPointers.remove(e.pointer);
    app.select(null);
    setState(
      () => _lasso = [
        _clampToPagePoint(controller.screenToPage(e.localPosition)),
      ],
    );
  }

  void _lassoMove(PointerMoveEvent e) {
    if (_updateRulerPointer(e)) return;
    if (_windowsInkPointer == e.pointer) {
      _inkMove(e);
      return;
    }
    if (_lasso == null) return;
    setState(
      () => _lasso!.add(
        _clampToPagePoint(controller.screenToPage(e.localPosition)),
      ),
    );
  }

  void _lassoUp(PointerUpEvent e) {
    if (_endRulerPointer(e)) return;
    if (_windowsInkPointer == e.pointer) {
      _inkUp(e);
      return;
    }
    final poly = _lasso;
    setState(() => _lasso = null);
    if (poly != null && poly.length >= 3) _gatherLassoedStrokes(poly);
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _showPenButtonTool(_pendingErase);
    }
  }

  bool _canMoveLassoSelection(Offset pagePoint) {
    Rect? bounds;
    for (final block in app.blocks) {
      if (!app.selectedIds.contains(block.id)) continue;
      final rect = _blockRect(block);
      bounds = bounds == null ? rect : bounds.expandToInclude(rect);
    }
    return bounds?.inflate(10).contains(pagePoint) ?? false;
  }

  void _startLassoFingerMove(PointerDownEvent e) {
    _lassoMovePointer = e.pointer;
    _lassoMoveLast = e.localPosition;
    _moveUndoPushed = false;
    app.setDragging(true);
  }

  bool get _selectionIsOnlyInk {
    final selected = app.blocks.where((b) => app.selectedIds.contains(b.id));
    return selected.isNotEmpty &&
        selected.every((b) => b.type == BlockType.ink);
  }

  // The object toolbar belongs to the selected container, not to a particular
  // editor. It remains available for text, equations and code while their
  // content is active, exactly as it already is for media and tables.
  bool get _selectionToolbarCanShow {
    final selected =
        app.blocks.where((b) => app.selectedIds.contains(b.id)).toList();
    if (selected.length != 1) return selected.isNotEmpty;
    final block = selected.single;
    if (block.type == BlockType.image) return false;
    if (block.type == BlockType.text &&
        (block.content['text'] as String? ?? '').trim().isEmpty) {
      return false;
    }
    return true;
  }

  void _moveLassoFingerSelection(PointerMoveEvent e) {
    if (_lassoMovePointer != e.pointer) return;
    final delta = e.localPosition - _lassoMoveLast;
    _lassoMoveLast = e.localPosition;
    if (delta == Offset.zero) return;
    if (!_moveUndoPushed) {
      app.pushUndo();
      _moveUndoPushed = true;
    }
    app.moveSelectedBy(
      delta.dx / controller.scale,
      delta.dy / controller.scale,
    );
  }

  void _finishLassoFingerMove(PointerEvent e) {
    if (_lassoMovePointer != e.pointer) return;
    _lassoMovePointer = null;
    _moveUndoPushed = false;
    app.settleSelected();
    app.setDragging(false);
  }

  /// Gather every stroke whose points mostly fall inside the drawn loop into a
  /// single new ink block, then select it — so the existing move/delete/copy
  /// machinery works on a freeform ink selection regardless of which blocks the
  /// strokes originally lived in (Ink Spec §2: strokes are immutable and carry
  /// page-absolute coordinates, so re-homing them is just a splice).
  void _gatherLassoedStrokes(List<Offset> poly) {
    // Handwriting wholly inside stays as it is and is simply selected (D5):
    // re-homing everything into one new drawing welded separate words
    // together for good. Only a drawing the loop cuts through is split, and
    // its caught strokes stay their own drawing, never merged with another.
    final selected = <String>[];
    final splits = <Block, (List<dynamic> keep, List<dynamic> caught)>{};
    for (final b in app.blocks) {
      if (b.type != BlockType.ink) {
        // D4: boxes, pictures and graphs at least half inside. A slide or a
        // backdrop stays out, as in the rectangle selection.
        final fixed = b.content['pdf'] is String ||
            b.content['background'] == true;
        if (!fixed && _rectHalfInsidePoly(_blockRect(b), poly)) {
          selected.add(b.id);
        }
        continue;
      }
      final keep = <dynamic>[], caught = <dynamic>[];
      for (final sj in (b.content['strokes'] as List)) {
        final st = Stroke.fromJson((sj as Map).cast<String, dynamic>());
        (_strokeInsidePoly(st, poly) ? caught : keep).add(sj);
      }
      if (caught.isEmpty) continue;
      if (keep.isEmpty) {
        selected.add(b.id);
      } else {
        splits[b] = (keep, caught);
      }
    }
    if (splits.isNotEmpty) app.pushUndo();
    for (final MapEntry(key: b, value: (keep, caught)) in splits.entries) {
      b.content['strokes'] = keep;
      _refitInkBounds(b);
      app.invalidateInkStorage(b);
      b.updatedAt = nowMs();
      final part = app.addBlock(
        Block(type: BlockType.ink, x: 0, y: 0, content: {'strokes': caught}),
        recordUndo: false,
      );
      _refitInkBounds(part);
      app.updateBlock(part);
      selected.add(part.id);
    }
    if (selected.isEmpty) return;
    app.selectMany(selected);
    // Keep Lasso active: a fresh circle replaces the selection. The floating
    // toolbar offers actions without forcing the user to reselect Lasso.
  }

  /// At least half of [r] inside the loop, judged on a 3×3 grid of points.
  bool _rectHalfInsidePoly(Rect r, List<Offset> poly) {
    var inside = 0;
    for (final fx in const [.1, .5, .9]) {
      for (final fy in const [.1, .5, .9]) {
        if (_pointInPoly(
            Offset(r.left + r.width * fx, r.top + r.height * fy), poly)) {
          inside++;
        }
      }
    }
    return inside >= 5;
  }

  /// A stroke counts as lassoed when the majority of its sample points lie
  /// inside the loop — robust to a stroke poking slightly outside the boundary.
  bool _strokeInsidePoly(Stroke s, List<Offset> poly) {
    if (s.x.isEmpty) return false;
    var inside = 0;
    for (var i = 0; i < s.x.length; i++) {
      if (_pointInPoly(Offset(s.x[i], s.y[i]), poly)) inside++;
    }
    return inside / s.x.length >= 0.6;
  }

  /// Ray-casting point-in-polygon test.
  bool _pointInPoly(Offset pt, List<Offset> poly) {
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final a = poly[i], b = poly[j];
      if (((a.dy > pt.dy) != (b.dy > pt.dy)) &&
          (pt.dx < (b.dx - a.dx) * (pt.dy - a.dy) / (b.dy - a.dy) + a.dx)) {
        inside = !inside;
      }
    }
    return inside;
  }

  // ── Touch pan/pinch (shared: pen-mode palm rejection & navigation) ──────

  void _touchDown(PointerDownEvent e) {
    controller.stopMotion();
    if (_beginRulerPointer(e)) return;
    _touches[e.pointer] = e.localPosition;
    _lastScreen = e.localPosition;
    _touchVelocity = Offset.zero;
    _lastTouchMove = DateTime.now();
    if (_touches.length == 1) {
      _rejectTouchSequence =
          (_windowsPen.nativeInRange || _inkContactActive) &&
              !_deliberateTouch(e.pointer);
      _touchPanStart = e.localPosition;
      _touchPanActive = false;
    }
    if (_touches.length > 2 || e.radiusMajor > 30) {
      _rejectTouchSequence = true;
      _touchVelocity = Offset.zero;
    }
    if (_rejectTouchSequence) app.touchCanvasGesture = true;
    if (_touches.length == 2) {
      _multiTouchSeen = true;
      final pts = _touches.values.toList();
      _pinchStartDist = (pts[0] - pts[1]).distance;
      _pinchStartFocal = (pts[0] + pts[1]) / 2;
      _pinchStartScale = controller.scale;
      _pinchStartOffset = controller.offset;
    }
  }

  bool _screenHitsRuler(Offset screenPoint) {
    final relative = screenPoint - _rulerCenterForViewport();
    final c = math.cos(-_rulerAngle), s = math.sin(-_rulerAngle);
    final local = Offset(
      relative.dx * c - relative.dy * s,
      relative.dx * s + relative.dy * c,
    );
    return local.dx.abs() <= _rulerLength / 2 + 10 && local.dy.abs() <= 34;
  }

  bool _beginRulerPointer(PointerDownEvent e) {
    final supported =
        e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.mouse;
    if (!app.rulerVisible || !supported) {
      return false;
    }
    // The contact that STARTS a ruler gesture must land on the ruler. Once it
    // owns a gesture, every additional contact belongs to that SAME gesture.
    // Re-hit-testing the next finger against the narrow, already
    // moving/rotating ruler let a near-edge contact fall through to the canvas
    // pinch recognizer, so the ruler and page zoomed at the same time.
    if (_rulerPointers.isEmpty && !_screenHitsRuler(e.localPosition)) {
      return false;
    }

    controller.stopMotion();
    // Gesture delivery is ordered by contact arrival, not by intent. If a
    // finger is already resting on the page and the next one lands on the
    // ruler, transfer the existing canvas contacts to the ruler too. Without
    // this hand-off one pointer resized the ruler while the other still drove
    // the page pinch, so the backdrop zoomed behind the ruler.
    if (_rulerPointers.isEmpty && _touches.isNotEmpty) {
      for (final pointer in _touches.keys) {
        app.claimedPointers.remove(pointer);
        _blockOwnedTouches.remove(pointer);
      }
      _rulerPointers.addAll(_touches);
      _touches.clear();
      _pinchStartDist = null;
      _pinchStartFocal = null;
      _pinchStartScale = null;
      _pinchStartOffset = null;
      _multiTouchSeen = false;
      _mode = _DragMode.none;
      app.setDragging(false);
    }
    app.claimedPointers.remove(e.pointer);
    _touches.remove(e.pointer);
    _blockOwnedTouches.remove(e.pointer);
    _rulerPointers[e.pointer] = e.localPosition;
    if (e.kind == PointerDeviceKind.touch) app.touchCanvasGesture = true;
    _resetRulerGestureBaseline();
    return true;
  }

  void _resetRulerGestureBaseline() {
    if (_rulerPointers.isEmpty) return;
    final points = _rulerPointers.values.toList(growable: false);
    _rulerStartCenter = _rulerCenterForViewport();
    _rulerStartFocal =
        points.length == 1 ? points.first : (points[0] + points[1]) / 2;
    _rulerStartAngle = _rulerAngle;
    _rulerStartLength = _rulerLength;
    if (points.length >= 2) {
      final vector = points[1] - points[0];
      _rulerStartSpan = math.max(1, vector.distance);
      _rulerStartTouchAngle = math.atan2(vector.dy, vector.dx);
    } else {
      _rulerStartSpan = 1;
      _rulerStartTouchAngle = 0;
    }
  }

  bool _updateRulerPointer(PointerMoveEvent e) {
    if (!_rulerPointers.containsKey(e.pointer)) return false;
    _rulerPointers[e.pointer] = e.localPosition;
    final points = _rulerPointers.values.toList(growable: false);
    final focal =
        points.length == 1 ? points.first : (points[0] + points[1]) / 2;
    var angle = _rulerStartAngle;
    var length = _rulerStartLength;
    if (points.length >= 2) {
      final vector = points[1] - points[0];
      angle += math.atan2(vector.dy, vector.dx) - _rulerStartTouchAngle;
      length = (_rulerStartLength * vector.distance / _rulerStartSpan).clamp(
        180.0,
        900.0,
      );
    }
    angle = _snapRulerAngle(angle);
    setState(() {
      _rulerCenter = _rulerStartCenter + (focal - _rulerStartFocal);
      _rulerAngle = angle;
      _rulerLength = length;
    });
    return true;
  }

  double _snapRulerAngle(double angle) {
    const snapIn = math.pi / 60; // 3°: deliberate, never surprising.
    const snapOut = math.pi / 18; // 10°: needs an intentional turn to leave.
    const quarter = math.pi / 2;
    final nearest = (angle / quarter).round() * quarter;
    double distance(double a, double b) =>
        ((a - b + math.pi) % (2 * math.pi) - math.pi).abs();
    final locked = _rulerSnapAngle;
    if (locked != null) {
      if (distance(angle, locked) <= snapOut) return locked;
      _rulerSnapAngle = null;
    }
    if (distance(angle, nearest) <= snapIn) {
      _rulerSnapAngle = nearest;
      return nearest;
    }
    return angle;
  }

  bool _endRulerPointer(PointerEvent e) {
    if (_rulerPointers.remove(e.pointer) == null) return false;
    app.claimedPointers.remove(e.pointer);
    if (_rulerPointers.isEmpty && _touches.isEmpty) {
      app.touchCanvasGesture = false;
    }
    _resetRulerGestureBaseline();
    return true;
  }

  void _touchMove(PointerMoveEvent e) {
    if (!_touches.containsKey(e.pointer)) return;
    if (((_windowsPen.nativeInRange || _inkContactActive) &&
            !_deliberateTouch(e.pointer)) ||
        e.radiusMajor > 30) {
      _rejectTouchSequence = true;
    }
    if (_rejectTouchSequence) {
      app.touchCanvasGesture = true;
      _touchVelocity = Offset.zero;
      return;
    }
    final now = DateTime.now();
    final elapsed = now.difference(_lastTouchMove ?? now).inMicroseconds;
    _touches[e.pointer] = e.localPosition;
    if (_touches.length >= 2 &&
        _pinchStartDist != null &&
        _pinchStartFocal != null &&
        _pinchStartScale != null &&
        _pinchStartOffset != null) {
      // A touchscreen sends one event per contact. Applying the transform for
      // each one briefly combines a new position with the other finger's old
      // position, which is visible as a page twitch. Keep the latest position
      // for both contacts and paint one coherent transform per display frame.
      _schedulePinchTransform();
    } else if (_touches.length == 1 && !_multiTouchSeen) {
      var delta = e.localPosition - _lastScreen;
      if (!_touchPanActive) {
        final fromStart = e.localPosition - (_touchPanStart ?? e.localPosition);
        if (fromStart.distance < 8) {
          _lastTouchMove = now;
          return;
        }
        _touchPanActive = true;
        delta = fromStart * (1 - 8 / fromStart.distance);
      }
      _lastScreen = e.localPosition;
      // A sleeve or resting palm can produce one enormous position jump.
      // Drop that isolated sample and its fling instead of moving a page.
      if (delta.distance > math.max(600, controller.viewport.longestSide)) {
        _touchVelocity = Offset.zero;
        _lastTouchMove = now;
        return;
      }
      controller.panBy(delta * _scrollGain, elasticLeading: true);
      if (elapsed > 0) {
        final seconds = (elapsed / 1000000).clamp(.008, .05);
        final raw = delta * (_scrollGain / seconds);
        final instant = raw.distance > 2400 ? raw * (2400 / raw.distance) : raw;
        // The final pointer sample is often a tiny stationary sample emitted
        // while the finger lifts. Replacing the velocity with that sample
        // killed the fling. A short moving average preserves the gesture's
        // real direction and gives touch scrolling its natural coast back.
        _touchVelocity = _touchVelocity == Offset.zero
            ? instant
            : Offset.lerp(_touchVelocity, instant, .35)!;
      }
    }
    _lastTouchMove = now;
  }

  void _schedulePinchTransform() {
    if (_pinchFramePending) return;
    _pinchFramePending = true;
    // A raw pointer event does not itself guarantee a build frame. Apply the
    // coalesced transform at the START of that frame: post-frame application
    // painted one stale frame between the fingers and the page.
    WidgetsBinding.instance.scheduleFrame();
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _pinchFramePending = false;
      if (!mounted) return;
      _applyPinchTransform();
    });
  }

  void _applyPinchTransform() {
    if (_rejectTouchSequence ||
        _touches.length != 2 ||
        ((_windowsPen.nativeInRange || _inkContactActive) &&
            !_deliberateTouchGesture)) {
      return;
    }
    if (_touches.length < 2 ||
        _pinchStartDist == null ||
        _pinchStartFocal == null ||
        _pinchStartScale == null ||
        _pinchStartOffset == null) {
      return;
    }
    final pts = _touches.values.toList(growable: false);
    final d = (pts[0] - pts[1]).distance;
    if (_pinchStartDist! < 24 || d < 24) return;
    controller.transformGestureFrom(
      startScale: _pinchStartScale!,
      startOffset: _pinchStartOffset!,
      startFocal: _pinchStartFocal!,
      currentFocal: (pts[0] + pts[1]) / 2,
      scaleFactor: d / _pinchStartDist!,
    );
  }

  void _touchUp(PointerEvent e) {
    // The final move and lift can arrive in the same frame. Commit the latest
    // two-contact sample before dropping one contact, otherwise a very quick
    // pinch loses its final zoom step.
    _applyPinchTransform();
    _touches.remove(e.pointer);
    if (_touches.length < 2) {
      _pinchStartDist = null;
      _pinchStartFocal = null;
      _pinchStartScale = null;
      _pinchStartOffset = null;
    }
    if (_touches.length == 1) _lastScreen = _touches.values.first;
    if (_touches.isEmpty) {
      _touchPanStart = null;
      // Pinch bounds are already handled for every motion sample. Do not
      // perform a second correction on lift: that used to move the page
      // after the fingers had stopped and looked like a sudden jump.
      if (!_multiTouchSeen && !_rejectTouchSequence) {
        // A fling that begins after the page is already against the elastic
        // edge just keeps feeding the resistance and makes the page look
        // stuck. Release it immediately into the spring instead.
        if (!_startInertia()) {
          controller.stopMotion();
          controller.springLeadingEdge();
        }
      }
      _multiTouchSeen = false;
      app.touchCanvasGesture = false;
    }
  }

  void _cancelTouch(PointerEvent e) {
    _rejectTouchSequence = true;
    _touchVelocity = Offset.zero;
    _touchPanActive = false;
    _touches.remove(e.pointer);
    _blockOwnedTouches.remove(e.pointer);
    _pinchStartDist = null;
    _pinchStartFocal = null;
    _pinchStartScale = null;
    _pinchStartOffset = null;
    app.touchCanvasGesture = _touches.isNotEmpty;
  }

  bool _startInertia() {
    if (!_touchPanActive) return false;
    if (_touchVelocity.distance < 70) return false;
    controller.release(_touchVelocity);
    return true;
  }
  // ── Select-mode pointer model ───────────────────────────────────────────

  Rect _blockRect(Block b) => app.blockVisualBounds(b);

  /// Whether the topmost block under [pagePt] is a locked picture or slide:
  /// the page behind the notes (D10).
  bool _overBackdrop(Offset pagePt) {
    for (final b in app.blocks.reversed) {
      if (_blockRect(b).contains(pagePt)) return _isBackdrop(b);
    }
    return false;
  }

  String? _hitInk(Offset pagePt) {
    for (final b in app.blocks.reversed.where((b) => b.type == BlockType.ink)) {
      if (_blockRect(b).inflate(6).contains(pagePt)) return b.id;
    }
    return null;
  }

  void _selectDown(PointerDownEvent e) {
    if (_beginMiddlePan(e)) return;
    if (_beginRulerPointer(e)) return;
    if (_rulerPointers.containsKey(e.pointer)) {
      app.claimedPointers.remove(e.pointer);
      return;
    }
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      if (!app.claimedPointers.remove(e.pointer)) _inkDown(e);
      return;
    }
    final blockOwnsPointer = app.claimedPointers.remove(e.pointer);
    _downScreen = e.localPosition;
    _lastScreen = e.localPosition;
    _downKind = e.kind;
    _downOnBackdrop = false;

    if (e.kind != PointerDeviceKind.touch && blockOwnsPointer) {
      return; // a block owns this mouse/pen interaction
    }
    // Right-click on empty canvas → context menu (blocks claim theirs first).
    if (e.kind == PointerDeviceKind.mouse &&
        (e.buttons & kSecondaryMouseButton) != 0) {
      _mode = _DragMode.none;
      showCanvasMenu(
        context,
        app,
        e.position,
        controller.screenToPage(e.localPosition),
      );
      return;
    }
    if (e.kind == PointerDeviceKind.touch) {
      if (blockOwnsPointer) _blockOwnedTouches.add(e.pointer);
      _touchDown(e);
      if (_touches.length >= 2) {
        // Two fingers always navigate the page, regardless of whether their
        // first contact landed on a PDF, image, table, or empty paper.
        app.touchCanvasGesture = true;
        _mode = _DragMode.none;
        return;
      }
      if (blockOwnsPointer) return;
      // A finger is for navigation and a held context menu, never for moving
      // or drawing a block. The pen/mouse still provide precise selection.
      _mode = _DragMode.pending;
      _marqueeStartPage = controller.screenToPage(e.localPosition);
      _marqueeEndPage = _marqueeStartPage;
      return;
    }

    final pagePt = controller.screenToPage(e.localPosition);
    _downOnBackdrop = _overBackdrop(pagePt);
    final inkHit = _hitInk(pagePt);
    if (inkHit != null) {
      if (!app.selectedIds.contains(inkHit)) {
        app.select(
          inkHit,
          additive: HardwareKeyboard.instance.isShiftPressed ||
              HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed,
        );
      }
      _mode = _DragMode.moveSelection;
      _moveUndoPushed = false;
      app.setDragging(true);
      return;
    }
    _mode = _DragMode.pending;
    _marqueeStartPage = pagePt;
    _marqueeEndPage = pagePt;
  }

  void _selectMove(PointerMoveEvent e) {
    if (_moveMiddlePan(e)) return;
    if (_updateRulerPointer(e)) return;
    if (e.kind == PointerDeviceKind.touch && !_touches.containsKey(e.pointer)) {
      return;
    }
    if (_windowsInkPointer == e.pointer) {
      _inkMove(e);
      return;
    }
    if (_touches.containsKey(e.pointer)) {
      var blockOwnsPointer = _blockOwnedTouches.contains(e.pointer);
      // The object owns the initial down so a short tap cannot also create or
      // clear a text box. A pre-hold swipe is handed back here and becomes an
      // ordinary one-finger page pan.
      if (blockOwnsPointer && app.relinquishedTouchPointers.remove(e.pointer)) {
        _blockOwnedTouches.remove(e.pointer);
        blockOwnsPointer = false;
        _mode = _DragMode.pending;
      }
      // Keep a claimed first finger passive until a second contact arrives.
      // Once there are two, both feeds belong to one CanvasController pinch.
      if (_multiTouchSeen || !blockOwnsPointer) _touchMove(e);
      if (_touches.length >= 2) return;
      if (blockOwnsPointer) return;
      if (_mode == _DragMode.pending &&
          (e.localPosition - _downScreen).distance > 5) {
        _mode = _DragMode.pan;
      }
      return;
    }
    final delta = e.localPosition - _lastScreen;
    _lastScreen = e.localPosition;
    switch (_mode) {
      case _DragMode.pan:
        controller.panBy(delta * _scrollGain, elasticLeading: true);
      case _DragMode.pending:
        if ((e.localPosition - _downScreen).distance > 5) {
          if (_downKind == PointerDeviceKind.touch) {
            // A finger drag on empty page pans (see _downKind). The distance
            // already travelled is applied too, so the page doesn't hiccup
            // by the 5px it took to decide.
            _mode = _DragMode.pan;
            controller.panBy(
              (e.localPosition - _downScreen) * _scrollGain,
              elasticLeading: true,
            );
          } else {
            _mode = _DragMode.marquee;
            _marqueeEndPage = controller.screenToPage(e.localPosition);
          }
          setState(() {});
        }
      case _DragMode.marquee:
        _marqueeEndPage = controller.screenToPage(e.localPosition);
        setState(() {});
      case _DragMode.moveSelection:
        if (!_moveUndoPushed) {
          app.pushUndo();
          _moveUndoPushed = true;
        }
        app.moveSelectedBy(
          delta.dx / controller.scale,
          delta.dy / controller.scale,
        );
      case _DragMode.none:
        break;
    }
  }

  void _selectUp(PointerUpEvent e) {
    if (_endMiddlePan(e)) return;
    if (_endRulerPointer(e)) return;
    if (_windowsInkPointer == e.pointer) {
      _inkUp(e);
      return;
    }
    final wasTouch = _touches.containsKey(e.pointer);
    final rejectedTouch = wasTouch && _rejectTouchSequence;
    if (wasTouch) _touchUp(e);
    _blockOwnedTouches.remove(e.pointer);
    app.relinquishedTouchPointers.remove(e.pointer);
    if (_touches.isEmpty) app.touchCanvasGesture = false;
    if (rejectedTouch) {
      _mode = _DragMode.none;
      return;
    }
    final mode = _mode;
    _mode = _DragMode.none;
    switch (mode) {
      case _DragMode.pending:
        final pagePt = controller.screenToPage(e.localPosition);
        if (app.tool == Tool.text) {
          _createTextAt(pagePt); // Text tool: always create
        } else if (_downOnBackdrop) {
          // A click on a locked slide clears the selection, like empty page,
          // but drops no text box on the slide being annotated.
          app.select(null);
        } else if (app.selectedIds.isNotEmpty || app.editingBlockId != null) {
          app.select(null); // first click clears; next click creates
        } else {
          // Click-anywhere-to-type (CANVAS-3). The seamless backdrop is part
          // of the page, so this also works out in the margin when zoomed out.
          _createTextAt(pagePt);
        }
      case _DragMode.marquee:
        final rect = Rect.fromPoints(_marqueeStartPage, _marqueeEndPage);
        final hit = [
          for (final b in app.blocks)
            if (!_isBackdrop(b) && marqueeCatches(rect, _blockRect(b))) b.id,
        ];
        hit.isEmpty ? app.select(null) : app.selectMany(hit);
        setState(() {});
      case _DragMode.moveSelection:
        app.settleSelected();
        app.setDragging(false);
        _moveUndoPushed = false;
      default:
        break;
    }
    if (mode == _DragMode.pan && !wasTouch) controller.springLeadingEdge();
  }

  void _createTextAt(Offset pagePt) {
    if (!_onPaper(pagePt)) return;
    // OneNote-style: interpret intent rather than land pixel-exact.
    final pos = app.smartTextPosition(pagePt);
    final b = app.addBlock(
      Block(
        type: BlockType.text,
        x: pos.dx,
        y: pos.dy,
        w: 320,
        content: {'text': ''},
      ),
    );
    // OneNote-style pending caret (owner): no chrome, and arrow keys
    // navigate the page, until the first keystroke. Set BEFORE select()
    // notifies, so BlockView's very first build already sees it — set any
    // later and the chrome would flash on for exactly one frame.
    app.pendingEmptyBlockId = b.id;
    app.select(b.id, edit: true);
    if (app.tool == Tool.text) app.setTool(Tool.select);
  }

  // ── The page scroll bar ─────────────────────────────────────────────────

  /// Hover/drag state for the bar, for the colour feedback a control that
  /// consumes your pointer owes you.
  bool _scrollbarHover = false;
  bool _scrollbarDrag = false;

  /// Screen-space vertical scroll bar, present only when the page is taller
  /// than the viewport at the current zoom. Built inside the canvas's
  /// AnimatedBuilder, so it tracks every pan and zoom without its own state.
  List<Widget> _scrollBar(BuildContext context, bool dark) {
    final vp = controller.viewport;
    final ps = controller.pageSize;
    if (ps == null || vp == Size.zero) return const [];
    final docH = ps.height * controller.scale;
    final scrollable = docH - vp.height;
    if (scrollable <= 1) return const [];

    const margin = 4.0;
    final trackH = vp.height - margin * 2;
    final thumbH = (trackH * vp.height / docH).clamp(48.0, trackH);
    final range = trackH - thumbH;
    if (range <= 0) return const [];
    final progress = (-controller.offset.dy / scrollable).clamp(0.0, 1.0);
    final live = _scrollbarDrag || _scrollbarHover;

    void jumpTo(double localY) {
      final p = ((localY - margin - thumbH / 2) / range).clamp(0.0, 1.0);
      controller.panBy(Offset(0, -p * scrollable - controller.offset.dy));
    }

    return [
      // The track: click to jump, drag to scroll. Kept narrow so the strip
      // it takes from the page edge is the width every other app's scroll
      // bar already takes.
      Positioned(
        right: 0,
        top: 0,
        bottom: 0,
        width: 12,
        child: MouseRegion(
          onEnter: (_) => setState(() => _scrollbarHover = true),
          onExit: (_) => setState(() => _scrollbarHover = false),
          child: Listener(
            // CLAIM the pointer, exactly as a block does. The canvas's
            // select-mode handler is a raw Listener, not a gesture-arena
            // participant — the GestureDetector below winning its arena
            // means nothing to it, so a drag on the track was ALSO a
            // pending→marquee on the canvas: "it draws up a box behind it
            // as it goes up".
            onPointerDown: (e) => app.claimedPointers.add(e.pointer),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => jumpTo(d.localPosition.dy),
              onVerticalDragStart: (_) => setState(() => _scrollbarDrag = true),
              onVerticalDragUpdate: (d) =>
                  controller.panBy(Offset(0, -d.delta.dy * scrollable / range)),
              onVerticalDragEnd: (_) => setState(() => _scrollbarDrag = false),
              onVerticalDragCancel: () =>
                  setState(() => _scrollbarDrag = false),
              child: Container(
                color: (dark ? OnoteColors.night200 : OnoteColors.paper200)
                    .withValues(alpha: live ? .55 : .35),
              ),
            ),
          ),
        ),
      ),
      Positioned(
        right: 2,
        top: margin + progress * range,
        child: IgnorePointer(
          // The track above owns the gestures; the thumb is the indicator —
          // brighter under the mouse, primary while dragging, so consuming
          // the pointer LOOKS like consuming the pointer.
          child: Container(
            width: 8,
            height: thumbH,
            decoration: BoxDecoration(
              color: _scrollbarDrag
                  ? Theme.of(context).colorScheme.primary
                  : (dark ? OnoteColors.moon100 : OnoteColors.graphite500)
                      .withValues(alpha: _scrollbarHover ? .85 : .55),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      ),
    ];
  }

  // ── Wheel / trackpad ────────────────────────────────────────────────────

  /// Handle mouse-wheel navigation without changing the touchpad gestures.
  ///
  /// **Through the resolver.** A wheel notch is delivered to every listener
  /// under the pointer, innermost first, and something inside the page may
  /// want it instead — a graph zooms its own window. Registering here means
  /// the page only moves when nothing inner claimed the notch first.
  void _onScroll(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      // Some Windows touch/precision-touchpad drivers emit a scroll signal
      // alongside the raw contacts used to stretch the ruler. It must be
      // consumed here: otherwise the ruler changes size correctly while this
      // independent event scrolls the page behind it.
      if (_rulerPointers.isNotEmpty) return;
      // Two-finger trackpad navigation has its own pan/zoom event path below.
      // Keep this fallback as a pan for drivers that instead send a scroll
      // signal, so the mouse convention never changes touchpad behaviour.
      if (e.kind != PointerDeviceKind.mouse) {
        controller.panBy(-e.scrollDelta * _scrollGain);
        return;
      }
      final ctrl = HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      final shift = HardwareKeyboard.instance.isShiftPressed;
      if (!ctrl && !shift) {
        if (e.scrollDelta.dy == 0) return;
        controller.zoomAt(
          e.localPosition,
          math.exp(-e.scrollDelta.dy * .0015),
        );
        return;
      }
      if (ctrl) {
        controller.panBy(-e.scrollDelta * _scrollGain);
        return;
      }
      // Shift-wheel follows the usual desktop convention: it moves sideways.
      final delta = e.scrollDelta.dx == 0 ? e.scrollDelta.dy : e.scrollDelta.dx;
      controller.panBy(Offset(-delta * _scrollGain, 0));
    });
  }

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) =>
      MediaQuery.withNoTextScaling(child: Builder(builder: _buildCanvas));

  Widget _buildCanvas(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Page size is content-driven (this bounds scrolling — constrained
    // horizontal at normal zoom). The backdrop is drawn the same colour as the
    // page (seamless — no "page floating on canvas"), and clicks anywhere in
    // the viewport create content, so zooming out lets you place a box out in
    // the margin; if you don't, the page reconstrains to content next frame.
    final ext = app.contentExtent();
    // A PDF-only page has an explicit, immutable paper size. Giving the
    // camera a separately grown canvas size made it clamp against invisible
    // margins after reopening a PDF, which felt like the page was sliding.
    final pageSize = app.pageProps.pdfOnly
        ? app.pageSize()
        : Size(
            math.max(
              app.pageProps.pageWidth,
              ext.right + AppState.pageGrowMargin,
            ),
            math.max(
              AppState.defaultPageHeight,
              ext.bottom + AppState.pageGrowMargin,
            ),
          );
    controller.setPageBounds(
      pageSize,
      growsTrailingEdges: !app.pageProps.pdfOnly && !app.pageProps.isPaged,
    );
    controller.pdfPresentation = app.pageProps.pdfOnly;

    Widget canvas = LayoutBuilder(
      builder: (context, constraints) {
        controller.viewport = Size(constraints.maxWidth, constraints.maxHeight);
        controller.globalToViewport = (g) {
          final box = context.findRenderObject() as RenderBox?;
          return box != null && box.attached ? box.globalToLocal(g) : g;
        };
        // A resized PDF viewport must recenter the page immediately. The
        // controller does not notify during layout, so the current build uses
        // the corrected transform without scheduling another frame.
        if (app.pageProps.pdfOnly) controller.clampToPage();
        return AnimatedBuilder(
          animation: controller,
          builder: (context, _) {
            final livePageSize = controller.pageSize ?? pageSize;
            // Visible page-space rect (padded) for culling (CANVAS-9). Computed
            // INSIDE the AnimatedBuilder: the transform changes without a full
            // rebuild (viewport assignment above, per-page view restore, pans), and
            // a culling list captured outside would go stale — the "page is blank
            // until I scroll" bug, where the first frame culled everything against
            // an uninitialised viewport and nothing invalidated the list.
            final visible = Rect.fromPoints(
              controller.screenToPage(Offset.zero),
              controller.screenToPage(
                Offset(controller.viewport.width, controller.viewport.height),
              ),
            ).inflate(200);
            final inkBlocks = app.blocks.where((b) => b.type == BlockType.ink);
            final visibleStrokes = [
              for (final b in inkBlocks)
                // Never cull the selected/editing block (CANVAS-9), so a selected
                // ink block off-screen still paints under its selection rect.
                if (app.selectedIds.contains(b.id) ||
                    app.editingBlockId == b.id ||
                    visible.overlaps(_blockRect(b)))
                  ..._strokesOf(b),
            ];
            final selectedInkRects = [
              for (final b in inkBlocks)
                if (app.selectedIds.contains(b.id)) _blockRect(b),
            ];
            Rect? selectedBounds;
            for (final b in app.blocks.where(
              (b) => app.selectedIds.contains(b.id),
            )) {
              selectedBounds = selectedBounds == null
                  ? _blockRect(b)
                  : selectedBounds.expandToInclude(_blockRect(b));
            }
            Offset? selectionToolbar;
            if (selectedBounds != null) {
              final topLeft = controller.pageToScreen(selectedBounds.topLeft);
              final topRight = controller.pageToScreen(selectedBounds.topRight);
              selectionToolbar = Offset(
                (topRight.dx - 300).clamp(
                  8.0,
                  math.max(8.0, controller.viewport.width - 330),
                ),
                (topLeft.dy - 52).clamp(
                  8.0,
                  math.max(8.0, controller.viewport.height - 48),
                ),
              );
            }
            return RepaintBoundary(
              key: app.canvasKey,
              child: ClipRect(
                child: Stack(
                  children: [
                    // Backdrop + page surface + page background pattern
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _PagePainter(
                          controller: controller,
                          pageSize: livePageSize,
                          background: app.pageProps.background,
                          gridSize: app.gridSize,
                          dark: dark,
                          pageColor: context.surfaces.canvas,
                          sheet: app.pageProps.pdfOnly
                              ? app.pageSize()
                              : app.pageProps.isPaged
                                  ? Size(
                                      app.pageProps.paper.width,
                                      app.pageProps.paper.height,
                                    )
                                  : null,
                          sheets: app.sheetCount,
                          pdfHeaderHeight: app.pageProps.pdfOnly
                              ? CanvasController.pdfTopMargin
                              : 0,
                        ),
                      ),
                    ),
                    // Page space. `Positioned(left/top only)` gives loose
                    // constraints so the inner Stack can be sized to the FULL page
                    // (not the viewport). This is essential for hit-testing: a Stack
                    // sized to the viewport refuses pointer events on children below
                    // the fold, so clicks on a tall text box's lower half used to
                    // fall through and create a new box (the reported bug).
                    Positioned(
                      left: 0,
                      top: 0,
                      child: Transform(
                        transform: controller.matrix,
                        child: SizedBox(
                          width: livePageSize.width,
                          height: livePageSize.height,
                          child: Stack(
                            clipBehavior: app.pageProps.pdfOnly
                                ? Clip.hardEdge
                                : Clip.none,
                            children: [
                              // In-page title band (OneNote-style)
                              if (!app.pageProps.pdfOnly)
                                Positioned(
                                  left: AppState.pageLeftMargin,
                                  top: 20,
                                  child: IgnorePointer(
                                    // The title remains a direct control even
                                    // while a drawing tool is selected.
                                    ignoring: false,
                                    child: PageTitleView(
                                      key: ValueKey('title-${app.pageId}'),
                                      app: app,
                                      width: livePageSize.width -
                                          AppState.pageLeftMargin * 2,
                                    ),
                                  ),
                                ),
                              // Painted in z order (review fix: z was stored but
                              // insertion order used to win) — except that the
                              // SELECTION outranks z. Hit-testing follows paint
                              // order, so a selected box whose end runs under a
                              // neighbour could not be resized or have its text
                              // reached where they overlap: the neighbour's opaque
                              // body swallowed the click. The box the user chose is
                              // the box the mouse should mean, so it paints (and
                              // therefore hit-tests) above everything while
                              // selected, and drops back into place on deselect.
                              for (final b in ([
                                ...app.blocks.where(
                                  (b) =>
                                      b.type != BlockType.ink &&
                                      (visible.overlaps(_blockRect(b)) ||
                                          app.selectedIds.contains(b.id) ||
                                          app.editingBlockId == b.id),
                                ),
                              ]..sort((a, b) {
                                  int lift(Block x) =>
                                      app.selectedIds.contains(x.id) ||
                                              app.editingBlockId == x.id
                                          ? 1
                                          : 0;
                                  final byLift = lift(a) - lift(b);
                                  return byLift != 0
                                      ? byLift
                                      : a.z.compareTo(b.z);
                                })))
                                BlockView(
                                  key: ValueKey('${b.id}#${app.docRevision}'),
                                  block: b,
                                  app: app,
                                  controller: controller,
                                ),
                              Positioned.fill(
                                child: HandwritingSpellLayer(app: app),
                              ),
                              // Ink is an annotation layer ABOVE every object.
                              Positioned(
                                left: 0,
                                top: 0,
                                child: IgnorePointer(
                                  child: RepaintBoundary(
                                    child: CustomPaint(
                                      size: Size.zero,
                                      painter: InkPainter(
                                        visibleStrokes,
                                        wet: _wet,
                                        // Per-point repaint without widget rebuild.
                                        repaint: _wetTick,
                                        // Theme default for "auto" strokes: dark
                                        // ink on light pages, light ink on dark.
                                        autoColor: dark
                                            ? OnoteColors.moon100
                                            : OnoteColors.graphite900,
                                        fixedBackdrops: [
                                          for (final b in app.blocks)
                                            if (b.content['background'] == true)
                                              _blockRect(b),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Alignment grid — only visible while dragging a block
                    // effectiveSnap, not snapToGrid: holding Ctrl mid-drag pulls
                    // the block out of the grid, and the grid must stop being
                    // drawn at the same moment or the overlay is telling the user
                    // something that is no longer true.
                    if (app.draggingBlock &&
                        app.effectiveSnap &&
                        !_selectionIsOnlyInk)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _DragGridPainter(
                              controller: controller,
                              gridSize: app.gridSize,
                              dark: dark,
                            ),
                          ),
                        ),
                      ),
                    // Alignment guides (CANVAS-7), above the grid so they read as
                    // the stronger signal while dragging.
                    if (app.alignGuides.isNotEmpty)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _AlignGuidePainter(
                              controller: controller,
                              guides: app.alignGuides,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    // Marquee + selected-ink outlines (screen-space overlay)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _OverlayPainter(
                            controller: controller,
                            marquee: _mode == _DragMode.marquee
                                ? Rect.fromPoints(
                                    _marqueeStartPage,
                                    _marqueeEndPage,
                                  )
                                : null,
                            inkSelections: selectedInkRects,
                            lasso: _lasso,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                    if (app.rulerVisible)
                      Positioned.fill(
                        child: _RulerOverlay(
                          center: _rulerCenterForViewport(),
                          angle: _rulerAngle,
                          length: _rulerLength,
                        ),
                      ),
                    if (app.pageProps.pdfOnly)
                      Positioned(
                        left: controller.offset.dx +
                            AppState.pageLeftMargin * controller.scale,
                        top: controller.offset.dy -
                            (CanvasController.pdfTopMargin - 20) *
                                controller.scale,
                        child: Transform.scale(
                          scale: controller.scale,
                          alignment: Alignment.topLeft,
                          child: PageTitleView(
                            key: ValueKey('title-${app.pageId}'),
                            app: app,
                            width: math.max(
                                0,
                                livePageSize.width -
                                    AppState.pageLeftMargin * 2),
                          ),
                        ),
                      ),
                    // A real scroll bar for the page — "there is also no scroll
                    // bar for the page". Wheel and drag still pan; this is the
                    // instrument for POSITION: see where you are in a long page,
                    // and cover all of it in one drag.
                    ..._scrollBar(context, dark),
                    if (app.selectedIds.isNotEmpty &&
                        _selectionToolbarCanShow &&
                        !app.draggingBlock &&
                        _lasso == null &&
                        _wet == null)
                      Positioned(
                        left: selectionToolbar?.dx ?? 8,
                        top: selectionToolbar?.dy ?? 8,
                        child: SelectionToolbar(app: app),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (_lassoTool) {
      // Lasso: draw a freeform loop; on release, the enclosed strokes are
      // gathered into one selection.
      canvas = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (_beginMiddlePan(e)) return;
          // The ruler is the topmost canvas instrument even though its painter
          // intentionally ignores hit testing. Give it first refusal before a
          // block or scroll bar claim can discard this pointer.
          if (_beginRulerPointer(e)) return;
          // The scroll bar claims its pointers; a lasso must not start
          // under it.
          if (app.claimedPointers.remove(e.pointer)) return;
          if (e.kind == PointerDeviceKind.touch) {
            if (_windowsPen.nativeInRange ||
                _inkContactActive ||
                e.radiusMajor > 30) {
              _touchDown(e);
              return;
            }
            if (_canMoveLassoSelection(
              controller.screenToPage(e.localPosition),
            )) {
              _startLassoFingerMove(e);
              return;
            }
            _touchDown(e);
          } else if (e.kind == PointerDeviceKind.mouse &&
              (e.buttons & kPrimaryMouseButton) != 0 &&
              _canMoveLassoSelection(
                  controller.screenToPage(e.localPosition))) {
            _startLassoFingerMove(e);
          } else {
            _lassoDown(e);
          }
        },
        onPointerMove: (e) {
          if (_moveMiddlePan(e)) return;
          if (_updateRulerPointer(e)) return;
          if (_lassoMovePointer == e.pointer) {
            _moveLassoFingerSelection(e);
            return;
          }
          if (_touches.containsKey(e.pointer)) {
            _touchMove(e);
          } else if (e.kind != PointerDeviceKind.touch) {
            _lassoMove(e);
          }
        },
        onPointerUp: (e) {
          if (_endMiddlePan(e)) return;
          if (_endRulerPointer(e)) return;
          if (_lassoMovePointer == e.pointer) {
            _finishLassoFingerMove(e);
            return;
          }
          if (_touches.containsKey(e.pointer)) {
            _touchUp(e);
          } else if (e.kind != PointerDeviceKind.touch) {
            _lassoUp(e);
          }
        },
        onPointerCancel: (e) {
          if (_endMiddlePan(e)) return;
          if (_endRulerPointer(e)) return;
          if (_lassoMovePointer == e.pointer) {
            _finishLassoFingerMove(e);
            return;
          }
          if (_touches.containsKey(e.pointer)) _cancelTouch(e);
          setState(() => _lasso = null);
        },
        child: canvas,
      );
    } else if (_inkTool) {
      // A selected drawing tool also accepts the mouse. Explicit finger
      // drawing accepts one finger; a second contact switches to navigation.
      // Pen proximity continues to take precedence over touch.
      canvas = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (_beginMiddlePan(e)) return;
          if (_beginRulerPointer(e)) return;
          // The scroll bar claims its pointers; the pen must not draw a
          // stroke behind it.
          if (app.claimedPointers.remove(e.pointer)) return;
          if (e.kind != PointerDeviceKind.touch) {
            _inkDown(e);
            return;
          }
          if (app.touchDrawing == TouchDrawing.always &&
              !_windowsPen.nativeInRange &&
              !_inkContactActive &&
              _fingerInkDown == null &&
              _touches.isEmpty) {
            _fingerInkDown = e;
            _inkDown(e);
            return;
          }
          if (_fingerInkDown case final first?) {
            _fingerInkDown = null;
            _cancelWetStroke();
            _commitErase();
            _windowsInkPointer = null;
            _touchDown(first);
          }
          _touchDown(e);
        },
        onPointerMove: (e) {
          if (_moveMiddlePan(e)) return;
          if (_updateRulerPointer(e)) return;
          if (_fingerInkDown?.pointer == e.pointer) {
            _inkMove(e);
          } else if (_touches.containsKey(e.pointer)) {
            _touchMove(e);
          } else if (e.kind != PointerDeviceKind.touch) {
            _inkMove(e);
          }
        },
        onPointerUp: (e) {
          if (_endMiddlePan(e)) return;
          if (_endRulerPointer(e)) return;
          if (_fingerInkDown?.pointer == e.pointer) {
            _fingerInkDown = null;
            _inkUp(e);
          } else if (_touches.containsKey(e.pointer)) {
            _touchUp(e);
          } else if (e.kind != PointerDeviceKind.touch) {
            _inkUp(e);
          }
        },
        onPointerCancel: (e) {
          if (_endMiddlePan(e)) return;
          if (_endRulerPointer(e)) return;
          if (e.kind == PointerDeviceKind.touch) {
            if (_fingerInkDown?.pointer == e.pointer) {
              _fingerInkDown = null;
              _windowsInkPointer = null;
              _commitErase();
              _cancelWetStroke();
              return;
            }
            _cancelTouch(e);
            return;
          }
          if (_windowsPen.enabled && _windowsInkPointer != e.pointer) return;
          _gestureErase = false;
          _commitErase();
          _cancelWetStroke();
        },
        child: canvas,
      );
    } else {
      canvas = GestureDetector(
        onLongPressStart: (details) {
          // Flutter's recognizer can finish the first finger's long press a
          // moment after a second finger lands. Do not turn a pinch into a
          // context menu.
          if (_rejectTouchSequence ||
              _multiTouchSeen ||
              _touches.length != 1 ||
              _mode != _DragMode.pending) {
            return;
          }
          _mode = _DragMode.none;
          _touches.clear();
          _pinchStartDist = null;
          _pinchStartFocal = null;
          _pinchStartScale = null;
          _pinchStartOffset = null;
          app.setDragging(false);
          final page = controller.screenToPage(details.localPosition);
          final ink = _hitInk(page);
          if (ink != null) {
            showBlockMenu(
              context,
              app,
              app.blocks.firstWhere((b) => b.id == ink),
              details.globalPosition,
            );
          } else {
            showCanvasMenu(context, app, details.globalPosition, page);
          }
        },
        child: Listener(
          onPointerDown: _selectDown,
          onPointerMove: _selectMove,
          onPointerUp: _selectUp,
          onPointerCancel: (e) {
            if (_endMiddlePan(e)) return;
            if (_endRulerPointer(e)) return;
            _mode = _DragMode.none;
            _touches.clear();
            _blockOwnedTouches.clear();
            app.relinquishedTouchPointers.clear();
            _pinchStartDist = null;
            _pinchStartFocal = null;
            _pinchStartScale = null;
            _pinchStartOffset = null;
            app.touchCanvasGesture = false;
            app.setDragging(false);
            controller.springLeadingEdge();
          },
          behavior: HitTestBehavior.translucent,
          child: canvas,
        ),
      );
    }

    // Capture the completed page composition for the eyedropper before the
    // input-only wrappers below. Absorb ordinary canvas gestures while the
    // sampler is armed; the selected colour is committed on release.
    canvas = _EyedropperBoundary(key: _eyedropperCaptureKey, child: canvas);
    if (app.inkEyedropperActive) {
      canvas = MouseRegion(
        cursor: SystemMouseCursors.precise,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _eyedropperDown,
          onPointerMove: _eyedropperMove,
          onPointerUp: _eyedropperUp,
          onPointerCancel: (event) {
            if (_eyedropperPointer == event.pointer) {
              _eyedropperPointer = null;
              _eyedropperPosition = null;
              _eyedropperPointerKind = null;
              _eyedropperPreview = null;
              app.setInkEyedropperActive(false);
            }
          },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AbsorbPointer(child: canvas),
              if (_eyedropperPosition case final position?)
                Positioned(
                  // The crosshair's centre, rather than its top-left, is the
                  // sampled pixel. Mouse and pen have their own cursors;
                  // touch needs an additional crosshair.
                  left: position.dx - 23,
                  top: position.dy - 23,
                  child: IgnorePointer(
                    child: _EyedropperCursor(
                      color: _eyedropperPreview,
                      showCrosshair:
                          _eyedropperPointerKind == PointerDeviceKind.touch,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    // A page dragged from the navigator onto this one becomes a link to it,
    // where it was dropped.
    final linkable = canvas;
    canvas = DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          d.data != app.pageId && app.node(d.data)?.kind == NodeKind.page,
      onAcceptWithDetails: (d) {
        final box = context.findRenderObject() as RenderBox;
        app.insertPageLink(d.data,
            at: controller.screenToPage(box.globalToLocal(d.offset)));
      },
      builder: (_, __, ___) => linkable,
    );

    // Drag-and-drop (MEDIA-1): files dropped anywhere on the page land where
    // they were dropped. Wraps the whole canvas so the drop target matches
    // what the user sees, and highlights only while a drag is over it.
    canvas = DropTarget(
      onDragEntered: (_) => setState(() => _dragOver = true),
      onDragExited: (_) => setState(() => _dragOver = false),
      onDragDone: (details) async {
        setState(() => _dragOver = false);
        // `details.localPosition` is ALREADY local to this DropTarget —
        // desktop_drop calls globalToLocal itself. Converting a second time
        // subtracted the canvas's global origin (navigator width, command-bar
        // height) again, so every dropped file landed up and to the left of
        // the cursor. That was survivable while a drop made a floating block;
        // it is not, now that the drop point decides which text box you are
        // dropping INTO.
        final at = controller.screenToPage(details.localPosition);
        final dark = Theme.of(context).brightness == Brightness.dark;
        final n = await runTransfer(
            context,
            'Import files',
            (progress) => dropFilesOntoCanvas(
                  app,
                  [for (final f in details.files) f.path],
                  at,
                  dark: dark,
                  onProgress: (done, total, name) =>
                      progress.update(done: done, total: total, detail: name),
                ));
        if (!context.mounted) return;
        // **A drop that lands nothing says so.** It used to be silent, which
        // is indistinguishable from the app not having noticed the drop at
        // all — and the commonest cause is a FOLDER, which nothing anywhere
        // told the student was not accepted.
        final messenger = ScaffoldMessenger.of(context);
        if (n > 0) {
          messenger.showSnackBar(
            SnackBar(content: Text('Added $n item${n == 1 ? '' : 's'}')),
          );
        } else {
          final droppedFolder = details.files.any(
            (f) => Directory(f.path).existsSync(),
          );
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                droppedFolder
                    ? "Folders can't be dropped in yet — only files."
                    : "That couldn't be added.",
              ),
            ),
          );
        }
      },
      child: Stack(
        children: [
          canvas,
          if (_dragOver)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: .06),
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.primary,
                          width: 1.5,
                        ),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Text('Drop to add to this page'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          // The eraser is an area, not a crosshair: show its exact on-page
          // diameter only during pen contact, never while hovering or touching.
          if (_eraserScreen != null)
            Positioned(
              left: _eraserScreen!.dx - app.eraserSize / 2,
              top: _eraserScreen!.dy - app.eraserSize / 2,
              child: IgnorePointer(
                child: Container(
                  width: app.eraserSize,
                  height: app.eraserSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .10),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return Listener(
      onPointerSignal: (event) {
        _trackCursorDevice(event);
        _onScroll(event);
      },
      onPointerHover: _trackCursorDevice,
      onPointerDown: _trackCursorDevice,
      onPointerMove: _trackCursorDevice,
      // **Trackpad pan/pinch, claim-checked exactly like a mouse drag.**
      //
      // Reported: scrolling and zooming inside a graph moved the PAGE
      // underneath it too. Wheel notches already went "through the
      // resolver" (see [_onScroll]) and a mouse drag already goes through
      // `claimedPointers` (see `_selectDown`) — but a trackpad's two-finger
      // pan and pinch arrive as a THIRD event family entirely
      // (`PointerPanZoomStartEvent`/`UpdateEvent`), which is dispatched to
      // every `Listener` along the hit-test chain like an ordinary pointer
      // event, not funnelled through a single shared resolver the way a
      // discrete wheel notch is. This handler had never checked
      // `claimedPointers` at all, so a graph could claim the pointer on
      // its OWN `onPointerPanZoomStart` — it does, now — and this would
      // still pan the page underneath it on every update regardless.
      //
      // The claim is latched for the whole gesture, not re-checked per
      // update: `claimedPointers` is emptied by `_selectDown` reacting to
      // the SAME pointer going down elsewhere (a lasso, ink, a block
      // drag), which a trackpad pan never triggers, so checking it fresh
      // on every `onPointerPanZoomUpdate` would silently start panning the
      // page mid-gesture the instant something unrelated cleared the set.
      onPointerPanZoomStart: (e) {
        _trackCursorDevice(e);
        _pzLastScale = 1.0;
        _pzZooming = false;
        _pzVelocity = Offset.zero;
        _pzLastMotionAt = DateTime.now();
        _panZoomClaimedBy = app.claimedPointers.contains(e.pointer) ||
                _rulerPointers.isNotEmpty ||
                (app.rulerVisible && _screenHitsRuler(e.localPosition))
            ? e.pointer
            : null;
      },
      onPointerPanZoomUpdate: (e) {
        // Do not let a second event family from the same physical gesture
        // move the page while the ruler owns one or more contacts.
        if (_panZoomClaimedBy == e.pointer || _rulerPointers.isNotEmpty) {
          return;
        }
        final scaleFactor = e.scale / _pzLastScale;
        if ((e.scale - _pzLastScale).abs() > .001) {
          // The pan delta in a pinch describes noisy finger-centroid motion,
          // not movement of the mouse cursor. Keep the page point under the
          // last mouse hover fixed, just like Ctrl+wheel zoom.
          _pzZooming = true;
          _pzVelocity = Offset.zero;
          controller.zoomAt(_mousePosition ?? e.localPosition, scaleFactor);
        } else if (!_pzZooming && e.localPanDelta != Offset.zero) {
          // Two-finger scrolling without a scale change is still a pan.
          controller.panBy(e.localPanDelta * _scrollGain, elasticLeading: true);
          final now = DateTime.now();
          final previous = _pzLastMotionAt ?? now;
          final seconds = (now.difference(previous).inMicroseconds / 1000000)
              .clamp(.001, .05);
          final instant = e.localPanDelta * _scrollGain / seconds;
          // A small moving average filters touchpad report jitter while keeping
          // the release speed faithful to the user's last swipe.
          _pzVelocity = Offset.lerp(_pzVelocity, instant, .38)!;
          _pzLastMotionAt = now;
        }
        _pzLastScale = e.scale;
      },
      onPointerPanZoomEnd: (e) {
        final claimed = _panZoomClaimedBy == e.pointer;
        if (claimed) _panZoomClaimedBy = null;
        if (!claimed && !_pzZooming) controller.release(_pzVelocity);
        _pzZooming = false;
        _pzVelocity = Offset.zero;
        _pzLastMotionAt = null;
      },
      child: MouseRegion(
        onEnter: (e) => _mousePosition = e.localPosition,
        onHover: (e) => _mousePosition = e.localPosition,
        onExit: (_) => _mousePosition = null,
        // Follow the actual device, not the chosen drawing tool. Moving a
        // mouse restores its pointer even while a pen remains in range.
        cursor: _penCursorActive && (_inkTool || _windowsPen.nativeInRange)
            ? SystemMouseCursors.none
            : switch (app.tool) {
                Tool.text => SystemMouseCursors.text,
                Tool.lasso => SystemMouseCursors.precise,
                _ => SystemMouseCursors.basic,
              },
        child: canvas,
      ),
    );
  }
}

class _EyedropperBoundary extends SingleChildRenderObjectWidget {
  const _EyedropperBoundary({super.key, required super.child});

  @override
  _EyedropperRenderBoundary createRenderObject(BuildContext context) =>
      _EyedropperRenderBoundary();
}

class _EyedropperRenderBoundary extends RenderRepaintBoundary {
  Future<ui.Image> samplePixel(Rect bounds, {required double pixelRatio}) =>
      (layer! as OffsetLayer).toImage(bounds, pixelRatio: pixelRatio);
}

/// Crosshair for the one-shot colour sampler. The large chip is intentionally
/// offset above-right of the sampling point, so it never hides the pixel being
/// inspected with a pen tip or mouse cursor.
class _EyedropperCursor extends StatelessWidget {
  const _EyedropperCursor({this.color, required this.showCrosshair});
  final Color? color;
  final bool showCrosshair;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (showCrosshair)
              const Positioned.fill(
                child: Center(
                    child: Icon(Icons.add,
                        key: ValueKey('eyedropper-touch-crosshair'),
                        size: 30,
                        color: Colors.white)),
              ),
            Positioned(
              left: 25,
              bottom: 25,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: color ?? Colors.transparent,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.5),
                  boxShadow: const [
                    BoxShadow(color: Colors.black54, blurRadius: 4),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}

/// Screen-space ruler. Gesture ownership lives in PageCanvas's single pointer
/// router; this widget only paints. That prevents a nested recognizer and the
/// canvas from both transforming something from the same two fingers.
class _RulerOverlay extends StatelessWidget {
  const _RulerOverlay({
    required this.center,
    required this.angle,
    required this.length,
  });

  final Offset center;
  final double angle;
  final double length;

  int get degrees => ((angle * 180 / math.pi) % 360).round() % 360;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            left: center.dx - length / 2,
            top: center.dy - 24,
            child: Transform.rotate(
              angle: angle,
              alignment: Alignment.center,
              child: CustomPaint(
                key: const ValueKey('ruler-body'),
                size: Size(length, 48),
                painter: _RulerPainter(
                  color: Theme.of(context).colorScheme.primary,
                  degrees: degrees,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter({required this.color, required this.degrees});
  final Color color;
  final int degrees;

  @override
  void paint(Canvas canvas, Size size) {
    final body = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(7),
    );
    canvas.drawRRect(body, Paint()..color = color.withValues(alpha: .18));
    canvas.drawRRect(
      body,
      Paint()
        ..color = color.withValues(alpha: .72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final ticks = Paint()
      ..color = color.withValues(alpha: .75)
      ..strokeWidth = 1;
    for (var x = 12.0; x < size.width - 8; x += 12) {
      final major = ((x / 60).round() * 60 - x).abs() < 1;
      final h = major ? 16.0 : 9.0;
      canvas.drawLine(Offset(x, 2), Offset(x, 2 + h), ticks);
      canvas.drawLine(
        Offset(x, size.height - 2),
        Offset(x, size.height - 2 - h),
        ticks,
      );
    }
    final grip = Paint()..color = color.withValues(alpha: .85);
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), 8, grip);
    final label = TextPainter(
      text: TextSpan(
        text: '$degrees°',
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, Offset(size.width / 2 - label.width / 2, 29));
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) =>
      old.color != color || old.degrees != degrees;
}

/// The page surface. At normal zoom the page fills the whole viewport so it
/// reads as one continuous page (no "page floating on a desk"). Only when
/// zoomed out (<85%) does it draw as a bounded sheet on a backdrop, revealing
/// that it's a page you can treat as a canvas.
class _PagePainter extends CustomPainter {
  _PagePainter({
    required this.controller,
    required this.pageSize,
    required this.background,
    required this.gridSize,
    required this.dark,
    required this.pageColor,
    this.sheet,
    this.sheets = 1,
    this.pdfHeaderHeight = 0,
  }) : super(repaint: controller);
  final CanvasController controller;
  final Size pageSize;
  final String background;
  final double gridSize;
  final bool dark;

  final Color pageColor;

  /// The paper, when this page is in paged mode. Null on open canvas.
  final Size? sheet;

  /// How many sheets of it the content occupies.
  final int sheets;

  /// The title is part of the PDF sheet visually, above its content origin.
  final double pdfHeaderHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final paper = sheet;
    if (paper != null) {
      // A SHEET has edges, and edges are the whole point of page mode: the
      // desk around it is darker so the paper reads as an object you could
      // pick up, and where one sheet ends the next begins. Canvas mode paints
      // the viewport all one colour precisely because it has no edges.
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = dark ? OnoteColors.night200 : OnoteColors.paper200,
      );
      final topLeft = controller.pageToScreen(Offset(0, -pdfHeaderHeight));
      final w = paper.width * controller.scale;
      final h = (paper.height + pdfHeaderHeight) * controller.scale;
      final shadow = Paint()
        ..color = Colors.black.withValues(alpha: dark ? .35 : .12)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      for (var i = 0; i < sheets; i++) {
        final r = Rect.fromLTWH(topLeft.dx, topLeft.dy + h * i, w, h);
        // Skip sheets that are nowhere near the viewport: a fifty-page essay
        // must not cost fifty shadow blurs a frame.
        if (r.bottom < -h || r.top > size.height + h) continue;
        canvas.drawRect(r.deflate(1).shift(const Offset(0, 2)), shadow);
        canvas.drawRect(r, Paint()..color = pageColor);
      }
      _paintPattern(canvas, size);
      // The break between sheets, drawn last so it sits over the pattern.
      final edge = Paint()
        ..color = dark ? OnoteColors.night300 : OnoteColors.paper300
        ..strokeWidth = 1;
      for (var i = 1; i < sheets; i++) {
        final y = topLeft.dy + h * i;
        if (y < 0 || y > size.height) continue;
        canvas.drawLine(Offset(topLeft.dx, y), Offset(topLeft.dx + w, y), edge);
      }
      return;
    }
    // Seamless: the whole viewport is the page colour — one consistent
    // surface at every zoom (the backdrop and page are the same thing).
    canvas.drawRect(Offset.zero & size, Paint()..color = pageColor);
    _paintPattern(canvas, size);
  }

  void _paintPattern(Canvas canvas, Size size) {
    // Background pattern (blank = nothing). Drawn across the visible area but
    // starting below the title band and aligned to the content top, so the
    // lines don't run over the title and match the writing spacing.
    if (background == 'blank') return;
    final step = gridSize * controller.scale;
    if (step < 6) return;
    final originY =
        controller.pageToScreen(const Offset(0, AppState.contentTop)).dy;
    final right = size.width, bottom = size.height;
    final paint = Paint()
      ..color = dark ? OnoteColors.night200 : OnoteColors.paper200
      ..strokeWidth = 1;
    switch (background) {
      case 'grid':
        final ox = controller.offset.dx % step;
        for (var x = ox; x <= right; x += step) {
          canvas.drawLine(Offset(x, originY), Offset(x, bottom), paint);
        }
        for (var y = originY; y <= bottom; y += step) {
          canvas.drawLine(Offset(0, y), Offset(right, y), paint);
        }
      case 'ruled':
        for (var y = originY; y <= bottom; y += step) {
          canvas.drawLine(Offset(0, y), Offset(right, y), paint);
        }
      case 'dotted':
        final dot = Paint()..color = paint.color;
        final ox = controller.offset.dx % step;
        for (var x = ox; x <= right; x += step) {
          for (var y = originY; y <= bottom; y += step) {
            canvas.drawCircle(Offset(x, y), 1.2, dot);
          }
        }
    }
  }

  @override
  bool shouldRepaint(covariant _PagePainter old) =>
      old.background != background ||
      old.dark != dark ||
      old.pageColor != pageColor ||
      old.sheet != sheet ||
      old.sheets != sheets ||
      old.pdfHeaderHeight != pdfHeaderHeight ||
      old.pageSize != pageSize;
}

/// Faint alignment grid shown only while a block is being dragged.
class _DragGridPainter extends CustomPainter {
  _DragGridPainter({
    required this.controller,
    required this.gridSize,
    required this.dark,
  });
  final CanvasController controller;
  final double gridSize;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final step = gridSize * controller.scale;
    if (step < 6) return;
    final paint = Paint()
      ..color = (dark ? OnoteColors.night200 : OnoteColors.paper200).withValues(
        alpha: .7,
      )
      ..strokeWidth = 1;
    final ox = controller.offset.dx % step;
    final oy = controller.offset.dy % step;
    for (var x = ox; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = oy; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DragGridPainter old) =>
      old.controller.scale != controller.scale ||
      old.controller.offset != controller.offset ||
      old.dark != dark;
}

/// Marquee rectangle + dashed outlines for selected ink blocks.
class _OverlayPainter extends CustomPainter {
  _OverlayPainter({
    required this.controller,
    required this.marquee,
    required this.inkSelections,
    required this.lasso,
    required this.color,
  })  : lassoPointCount = lasso?.length ?? 0,
        viewOffset = controller.offset,
        viewScale = controller.scale;
  final CanvasController controller;
  final int lassoPointCount;
  final Offset viewOffset;
  final double viewScale;
  final Rect? marquee;
  final List<Rect> inkSelections;
  final List<Offset>? lasso;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final lassoPts = lasso;
    if (lassoPts != null && lassoPts.length > 1) {
      final path = Path()
        ..moveTo(
          controller.pageToScreen(lassoPts.first).dx,
          controller.pageToScreen(lassoPts.first).dy,
        );
      for (final pt in lassoPts.skip(1)) {
        final sp = controller.pageToScreen(pt);
        path.lineTo(sp.dx, sp.dy);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: .08));
      // A halo stays visible over both dark paper and white PDFs.
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = Colors.white.withValues(alpha: .85),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color,
      );
    }
    if (marquee != null) {
      final r = Rect.fromPoints(
        controller.pageToScreen(marquee!.topLeft),
        controller.pageToScreen(marquee!.bottomRight),
      );
      canvas.drawRect(r, Paint()..color = color.withValues(alpha: .08));
      canvas.drawRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: .6),
      );
    }
    for (final pr in inkSelections) {
      final r = Rect.fromPoints(
        controller.pageToScreen(pr.topLeft),
        controller.pageToScreen(pr.bottomRight),
      ).inflate(4);
      _dashedRect(
        canvas,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color,
      );
    }
  }

  void _dashedRect(Canvas canvas, Rect r, Paint p) {
    const dash = 6.0, gap = 4.0;
    void line(Offset a, Offset b) {
      final total = (b - a).distance;
      final dir = (b - a) / total;
      var d = 0.0;
      while (d < total) {
        final e = math.min(d + dash, total);
        canvas.drawLine(a + dir * d, a + dir * e, p);
        d = e + gap;
      }
    }

    line(r.topLeft, r.topRight);
    line(r.topRight, r.bottomRight);
    line(r.bottomRight, r.bottomLeft);
    line(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(covariant _OverlayPainter old) =>
      old.marquee != marquee ||
      !listEquals(old.inkSelections, inkSelections) ||
      old.lasso != lasso ||
      old.lassoPointCount != lassoPointCount ||
      old.viewOffset != viewOffset ||
      old.viewScale != viewScale ||
      old.color != color;
}

/// Draws the alignment guides while a block is being dragged.
///
/// Screen-space, one physical pixel wide at any zoom: a guide scaled with the
/// page becomes a fat bar zoomed in and invisible zoomed out, when what it
/// needs to be is a hairline that says "these edges match".
class _AlignGuidePainter extends CustomPainter {
  _AlignGuidePainter({
    required this.controller,
    required this.guides,
    required this.color,
  }) : super(repaint: controller);

  final CanvasController controller;
  final List<AlignGuide> guides;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: .85)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (final g in guides) {
      final a = controller.pageToScreen(
        g.vertical ? Offset(g.position, g.from) : Offset(g.from, g.position),
      );
      final b = controller.pageToScreen(
        g.vertical ? Offset(g.position, g.to) : Offset(g.to, g.position),
      );
      // Extend a little past both blocks so the line clearly spans them.
      const overhang = 10.0;
      final dir = g.vertical ? const Offset(0, 1) : const Offset(1, 0);
      canvas.drawLine(a - dir * overhang, b + dir * overhang, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AlignGuidePainter old) =>
      old.guides != guides || old.color != color;
}

/// Space held while nobody is typing turns a mouse drag into a pan (D3).
bool spacePanHeld() {
  if (!HardwareKeyboard.instance.logicalKeysPressed
      .contains(LogicalKeyboardKey.space)) {
    return false;
  }
  final ctx = FocusManager.instance.primaryFocus?.context;
  return ctx == null ||
      (ctx.widget is! EditableText &&
          ctx.findAncestorWidgetOfExactType<EditableText>() == null);
}
