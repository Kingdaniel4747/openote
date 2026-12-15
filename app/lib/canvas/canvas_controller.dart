import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// First-party pan/zoom (Tech Eval §7.3: own transform, no InteractiveViewer).
/// Maps between screen space and page space. The page origin stays in the
/// upper-left corner, so the canvas cannot drift into an empty margin.
class CanvasController extends ChangeNotifier {
  @override
  void dispose() {
    stopMotion();
    super.dispose();
  }

  double scale = 1.0;
  Offset offset = Offset.zero; // page-space origin's screen position

  static const minScale = 0.15;
  static const maxScale = 8.0;
  static const pdfSideMargin = 24.0;

  /// Space above PDF content for the same title band as a normal page.
  static const pdfTopMargin = 108.0;
  bool pdfPresentation = false;

  double get _minimumScale {
    final page = pageSize;
    if (!pdfPresentation ||
        page == null ||
        viewport.width <= 0 ||
        page.width <= 0) {
      return minScale;
    }
    final fit = (viewport.width - pdfSideMargin * 2) / page.width;
    return math.min(minScale, fit.clamp(0.01, maxScale));
  }

  void fitPdfWidth() {
    final page = pageSize;
    if (!pdfPresentation || page == null || viewport == Size.zero) return;
    stopMotion();
    scale = ((viewport.width - pdfSideMargin * 2) / page.width)
        .clamp(_minimumScale, maxScale);
    offset = Offset(
      (viewport.width - page.width * scale) / 2,
      pdfTopMargin * scale,
    );
    clampToPage();
    notifyListeners();
  }

  Timer? _leadingBounce;

  /// Whether the page is currently pulled past its natural top/left origin.
  /// Kept here rather than inferred by a gesture recognizer so touch, mouse
  /// and precision-touchpad releases all settle the exact same state.
  bool get hasLeadingOverscroll =>
      !pdfPresentation && (offset.dx > .01 || offset.dy > .01);

  Matrix4 get matrix => Matrix4.identity()
    ..translateByDouble(offset.dx, offset.dy, 0, 1)
    ..scaleByDouble(scale, scale, scale, 1);

  Offset screenToPage(Offset screen) => (screen - offset) / scale;
  Offset pageToScreen(Offset page) => page * scale + offset;

  void panBy(Offset delta, {bool elasticLeading = false}) {
    stopMotion();
    if (elasticLeading && !pdfPresentation) {
      double resisted(double current, double movement) {
        final next = current + movement;
        if (movement <= 0 || next <= 0) return next;
        // Resistance applies only beyond the edge, never to normal scrolling.
        final pulled = math.max(0.0, current);
        final beyond = current < 0 ? next : movement;
        return pulled + beyond * .32 / (1 + pulled / 24);
      }

      offset = Offset(
        resisted(offset.dx, delta.dx),
        resisted(offset.dy, delta.dy),
      );
    } else {
      offset += delta;
    }
    _trimRunwayAtMinimumZoom();
    clampToPage(allowLeadingOverscroll: elasticLeading && !pdfPresentation);
    notifyListeners();
  }

  /// Zoom keeping the given screen point fixed (style guide §8.2).
  void zoomAt(Offset screenFocal, double factor) {
    transformAt(screenFocal, factor, Offset.zero);
  }

  /// Apply one pan/zoom frame and repaint once. Trackpads used to notify after
  /// zoom and again after pan, rebuilding a populated page twice per event.
  void transformAt(
    Offset screenFocal,
    double factor,
    Offset panDelta, {
    bool clamp = true,
  }) {
    stopMotion();
    final newScale = (scale * factor).clamp(_minimumScale, maxScale);
    final pageFocal = screenToPage(screenFocal);
    scale = newScale;
    offset = screenFocal - pageFocal * scale + panDelta;
    _trimRunwayAtMinimumZoom();
    if (clamp) clampToPage();
    notifyListeners();
  }

  /// Apply a two-finger zoom around the fingers. This uses the same focal-point
  /// invariant as mouse-wheel zoom; the previous special top/left pinning made
  /// every zoom-in push content down and every zoom-out pull it up.
  void transformPinchAt(
    Offset previousFocal,
    double factor,
    Offset currentFocal,
  ) {
    final pageFocal = screenToPage(previousFocal);
    final newScale = (scale * factor).clamp(_minimumScale, maxScale);
    scale = newScale;
    offset = currentFocal - pageFocal * newScale;
    _trimRunwayAtMinimumZoom();
    clampToPage();
    notifyListeners();
  }

  /// Resolve a touch pinch from one immutable gesture-start snapshot.
  ///
  /// Touchscreens report the two contacts as separate pointer events. Applying
  /// an incremental transform for each event alternates between one fresh and
  /// one stale contact and accumulates a visible vertical jump. Recomputing
  /// from the start values makes the result independent of event ordering.
  void transformGestureFrom({
    required double startScale,
    required Offset startOffset,
    required Offset startFocal,
    required Offset currentFocal,
    required double scaleFactor,
  }) {
    final pageFocal = (startFocal - startOffset) / startScale;
    scale = (startScale * scaleFactor).clamp(_minimumScale, maxScale);
    // Keep the page point below the fingers fixed, including when the gesture
    // starts at the top-left origin. Pinning that origin to zero made every
    // zoom-in visibly jump away from the fingers.
    offset = currentFocal - pageFocal * scale;
    _trimRunwayAtMinimumZoom();
    clampToPage();
    notifyListeners();
  }

  /// Restore an exact view (used by PDF export).
  void jumpTo(double s, Offset o) {
    scale = s;
    offset = o;
    notifyListeners();
  }

  void reset() {
    if (pdfPresentation) {
      fitPdfWidth();
      return;
    }
    stopMotion();
    scale = 1.0;
    offset = Offset.zero; // page anchored top-left (OneNote-like)
    clampToPage();
    notifyListeners();
  }

  /// Last known viewport size (set by the canvas widget each layout).
  Size viewport = Size.zero;

  /// Global screen point → viewport point; set by the canvas widget.
  Offset Function(Offset global)? globalToViewport;

  /// Scrolls just enough that [global] (a caret) sits inside the viewport
  /// with [margin] to spare (C7: the page follows the writing).
  void reveal(Offset global, {double height = 20, double margin = 48}) {
    final local = globalToViewport?.call(global);
    if (local == null || viewport.isEmpty) return;
    final below = local.dy + height + margin - viewport.height;
    final above = margin - local.dy;
    if (below > 0) {
      panBy(Offset(0, -below));
    } else if (above > 0 && offset.dy < 0) {
      panBy(Offset(0, math.min(above, -offset.dy)));
    }
  }

  /// Current page-surface size in page coords. An ordinary canvas can keep a
  /// larger virtual runway the user has travelled into; paper/PDF pages keep
  /// their real finite bounds.
  Size? _pageSize;
  Size? _minimumPageSize;
  bool _growsTrailingEdges = false;

  Size? get pageSize => _pageSize;
  set pageSize(Size? value) {
    _pageSize = value;
    _minimumPageSize = value;
    _growsTrailingEdges = false;
  }

  void setPageBounds(Size minimum, {required bool growsTrailingEdges}) {
    _minimumPageSize = minimum;
    _growsTrailingEdges = growsTrailingEdges;
    final current = _pageSize;
    _pageSize = !growsTrailingEdges || current == null
        ? minimum
        : Size(
            math.max(minimum.width, current.width),
            math.max(minimum.height, current.height),
          );
  }

  void resetPageBounds() {
    _pageSize = null;
    _minimumPageSize = null;
    _growsTrailingEdges = false;
  }

  /// Keep the page origin at upper-left. A small, zoomed-out page also stays
  /// there rather than floating inside the viewport.
  void clampToPage({bool allowLeadingOverscroll = false}) {
    final ps = pageSize;
    if (ps == null || viewport == Size.zero) return;
    if (pdfPresentation) {
      scale = scale.clamp(_minimumScale, maxScale);
      final width = ps.width * scale;
      final height = ps.height * scale;
      final x = width + pdfSideMargin * 2 <= viewport.width
          ? (viewport.width - width) / 2
          : offset.dx
              .clamp(viewport.width - pdfSideMargin - width, pdfSideMargin);
      final header = pdfTopMargin * scale;
      final y = height + header + pdfSideMargin <= viewport.height
          ? header
          : offset.dy.clamp(viewport.height - pdfSideMargin - height, header);
      offset = Offset(x, y);
      return;
    }
    if (_growsTrailingEdges) {
      _growTrailingRunway(offset);
    }
    final bounds = pageSize!;
    double axis(double o, double vp, double contentPx) {
      if (allowLeadingOverscroll && o > 0) return o.clamp(0.0, 44.0);
      if (contentPx <= vp) return 0.0;
      return o.clamp(vp - contentPx, 0.0);
    }

    offset = Offset(
      axis(offset.dx, viewport.width, bounds.width * scale),
      axis(offset.dy, viewport.height, bounds.height * scale),
    );
  }

  void _growTrailingRunway(Offset candidate) {
    final current = _pageSize;
    if (current == null || scale <= minScale + .001) return;
    // Keep roughly one screen beyond the camera, so writing at the former
    // right/bottom edge never feels like hitting a wall.
    const runwayPx = 640.0;
    final neededWidth = (viewport.width - candidate.dx + runwayPx) / scale;
    final neededHeight = (viewport.height - candidate.dy + runwayPx) / scale;
    if (neededWidth > current.width || neededHeight > current.height) {
      _pageSize = Size(
        math.max(current.width, neededWidth),
        math.max(current.height, neededHeight),
      );
    }
  }

  void _trimRunwayAtMinimumZoom() {
    if (!_growsTrailingEdges || scale > minScale + .001) return;
    final minimum = _minimumPageSize;
    if (minimum == null || viewport == Size.zero) return;
    // Never discard the part of the canvas currently under the viewport.
    // Resetting directly to the content bounds here made a distant zoom-out
    // snap the camera back to the page origin in a single frame. As the user
    // pans back, the unused runway contracts with the view instead.
    _pageSize = Size(
      math.max(minimum.width, (viewport.width - offset.dx) / scale),
      math.max(minimum.height, (viewport.height - offset.dy) / scale),
    );
  }

  /// Apply the page boundary once after a gesture has finished, rather than
  /// during every pinch sample where it would move content away from fingers.
  void settleToPage() {
    clampToPage();
    notifyListeners();
  }

  /// Release the top/left pull with a short, contained spring. It never runs
  /// during a pinch transform, so the stable finger-anchored zoom path cannot
  /// be affected by the visual affordance.
  void springLeadingEdge() => release(Offset.zero);

  /// Each axis has its own spring/coast. A small horizontal edge pull must
  /// never consume the vertical fling (or restore a stale vertical position).
  void release(Offset velocity) {
    stopMotion();
    if (pdfPresentation) {
      _coastPdf(velocity);
      return;
    }
    if (!hasLeadingOverscroll && velocity.distance < 8) return;
    var vx = velocity.dx;
    var vy = velocity.dy;
    var springX = offset.dx > 0;
    var springY = offset.dy > 0;
    if (springX && vx > 0) vx = 0;
    if (springY && vy > 0) vy = 0;
    var previous = DateTime.now();
    _leadingBounce = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      final now = DateTime.now();
      final dt =
          (now.difference(previous).inMicroseconds / 1000000).clamp(.001, .032);
      previous = now;
      (double, double, bool) step(
          double pos, double speed, bool spring, double minimum) {
        if (spring) {
          speed += (-500 * pos - 36 * speed) * dt;
          pos += speed * dt;
          if (pos <= 0 || (pos < .3 && speed.abs() < 8)) return (0, 0, false);
        } else {
          pos += speed * dt;
          speed *= math.exp(-3.2 * dt);
          if (pos > 0) return (math.min(pos, 44), 0, true);
          if (pos < minimum) return (minimum, 0, false);
          if (speed.abs() < 8) speed = 0;
        }
        return (pos, speed, spring);
      }

      if (_growsTrailingEdges) {
        _growTrailingRunway(offset + Offset(vx, vy) * dt);
      }
      final bounds = _pageSize;
      final minX = bounds == null
          ? -double.infinity
          : math.min(0.0, viewport.width - bounds.width * scale);
      final minY = bounds == null
          ? -double.infinity
          : math.min(0.0, viewport.height - bounds.height * scale);
      final x = step(offset.dx, vx, springX, minX);
      final y = step(offset.dy, vy, springY, minY);
      offset = Offset(x.$1, y.$1);
      vx = x.$2;
      vy = y.$2;
      springX = x.$3;
      springY = y.$3;
      if (!springX && !springY && vx == 0 && vy == 0) {
        timer.cancel();
        _leadingBounce = null;
      }
      notifyListeners();
    });
  }

  /// Let a PDF keep moving after a finger or precision-touchpad swipe. Its
  /// leading edge includes the title band, so the ordinary canvas spring
  /// (whose leading edge is zero) cannot be used here.
  void _coastPdf(Offset velocity) {
    clampToPage();
    if (velocity.distance < 70) {
      notifyListeners();
      return;
    }
    var speed = Offset(
      velocity.dx.clamp(-3000.0, 3000.0),
      velocity.dy.clamp(-3000.0, 3000.0),
    );
    var previous = DateTime.now();
    _leadingBounce = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      final now = DateTime.now();
      final dt =
          (now.difference(previous).inMicroseconds / 1000000).clamp(.001, .032);
      previous = now;
      final before = offset;
      offset += speed * dt;
      clampToPage();
      speed = Offset(
            (offset.dx - before.dx - speed.dx * dt).abs() > .01 ? 0 : speed.dx,
            (offset.dy - before.dy - speed.dy * dt).abs() > .01 ? 0 : speed.dy,
          ) *
          math.exp(-5 * dt);
      if (speed.distance < 8) {
        timer.cancel();
        _leadingBounce = null;
      }
      notifyListeners();
    });
  }

  void stopMotion() {
    _leadingBounce?.cancel();
    _leadingBounce = null;
  }

  /// Initial view: page anchored top-left, filling the window (the page is at
  /// least viewport-wide, so no backdrop shows in normal use). Zooming out
  /// later reveals the page bounds — "a page that can become a canvas."
  void centerPage() {
    scale = 1.0;
    offset = Offset.zero;
    clampToPage();
    notifyListeners();
  }

  /// Fit [contentWidth] page-px to the viewport width, anchored top-left. Only
  /// zooms OUT (never past 100%), so a narrow page keeps its natural size while
  /// a wide imported page reveals its full width — including images placed to
  /// the right of the text at their original OneNote offsets, which otherwise
  /// sit off-screen at 100%. Vertical position stays at the top (scroll down
  /// for the rest), so text stays readable rather than shrinking to fit height.
  void fitWidth(double contentWidth) {
    if (viewport == Size.zero || contentWidth <= 0) {
      centerPage();
      return;
    }
    const pad = 24.0;
    final needed = contentWidth + pad;
    scale = needed <= viewport.width
        ? 1.0
        : (viewport.width / needed).clamp(minScale, 1.0);
    offset = Offset.zero;
    clampToPage();
    notifyListeners();
  }

  /// Center a page-space point in the viewport (find, navigation).
  void centerOn(Offset pagePoint) {
    offset =
        Offset(viewport.width / 2, viewport.height / 2) - pagePoint * scale;
    clampToPage();
    notifyListeners();
  }

  void setZoom(double newScale) {
    zoomAt(Offset(viewport.width / 2, viewport.height / 2), newScale / scale);
  }

  /// Zoom-to-fit a page-space rectangle (style guide §8.2).
  void fitTo(Rect pageBounds) {
    if (pdfPresentation) {
      fitPdfWidth();
      return;
    }
    if (viewport == Size.zero || pageBounds.isEmpty) {
      reset();
      return;
    }
    final sx = viewport.width / pageBounds.width;
    final sy = viewport.height / pageBounds.height;
    scale = (sx < sy ? sx : sy).clamp(minScale, maxScale);
    // An overview stays attached to the title corner instead of recentring
    // everything around one distant block on the right or below.
    offset = Offset(-pageBounds.left * scale, -pageBounds.top * scale);
    clampToPage();
    notifyListeners();
  }
}
