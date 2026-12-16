import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/canvas/page_canvas.dart';
import 'package:openote/canvas/ink_painter.dart';
import 'package:openote/canvas/shape_geometry.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/app_shell.dart';
import 'package:openote/ui/selection_toolbar.dart';
import 'support/sqlite.dart';

void main() {
  List<Offset> roughPolygon(List<Offset> corners) {
    final result = <Offset>[];
    for (var edge = 0; edge < corners.length; edge++) {
      final a = corners[edge], b = corners[(edge + 1) % corners.length];
      final vector = b - a;
      final normal = Offset(-vector.dy, vector.dx) / vector.distance;
      for (var i = 0; i < 24; i++) {
        final t = i / 24;
        result
            .add(Offset.lerp(a, b, t)! + normal * math.sin(i * 1.7 + edge) * 4);
      }
    }
    return [...result, result.first];
  }

  test('highlighter display range 0-10 paints as 10-20 px', () {
    Stroke stroke(String tool, double size) => Stroke(
          tool: tool,
          colorHex: '#000000',
          size: size,
          x: const [0, 10],
          y: const [0, 10],
          p: const [1, 1],
          t: const [0, 1],
        );

    expect(visibleStrokeWidth(stroke('highlighter', 0)), 10);
    expect(visibleStrokeWidth(stroke('highlighter', 10)), 20);
    expect(visibleStrokeWidth(stroke('pen', 10)), 10);
  });

  test('closed rectangles and triangles keep their vertices and size', () {
    final rectangle = sampleOutline(const [
      Offset(100, 100),
      Offset(400, 100),
      Offset(400, 300),
      Offset(100, 300),
      Offset(100, 100)
    ], 3);
    final triangle = sampleOutline(const [
      Offset(250, 100),
      Offset(400, 300),
      Offset(100, 300),
      Offset(250, 100)
    ], 3);
    final r = recogniseShape(rectangle)!;
    final t = recogniseShape(triangle)!;
    expect(r.kind, 'rectangle');
    expect(t.kind, 'triangle');
    expect(r.points.map((p) => p.dx).reduce(math.max), closeTo(400, 1));
    expect(t.points.map((p) => p.dy).reduce(math.max), closeTo(300, 1));
    expect(r.points.first, r.points.last);
    expect(t.points.first, t.points.last);
  });
  test('a rough ellipse becomes a round circle; waves are not straight lines',
      () {
    final circle = [
      for (var i = 0; i <= 96; i++)
        Offset(250 + 150 * math.cos(i * math.pi / 48),
            200 + 100 * math.sin(i * math.pi / 48))
    ];
    final shape = recogniseShape(circle)!;
    expect(shape.kind, 'ellipse');
    expect(shape.points.first, shape.points.last);
    final xs = shape.points.map((p) => p.dx);
    final ys = shape.points.map((p) => p.dy);
    expect(xs.reduce(math.max) - xs.reduce(math.min), closeTo(250, 1));
    expect(ys.reduce(math.max) - ys.reduce(math.min), closeTo(250, 1));
    expect(
        recogniseShape([
          for (var i = 0; i <= 100; i++)
            Offset(i * 3, 20 * math.sin(i * math.pi / 20))
        ]),
        isNull);
  });
  test('small closed circles beat the rectangle fit and stay closed', () {
    final circle = [
      for (var i = 0; i <= 48; i++)
        Offset(100 + 13 * math.cos(i * math.pi / 24),
            100 + 12 * math.sin(i * math.pi / 24)),
    ];
    final shape = recogniseShape(circle);
    expect(shape?.kind, 'ellipse');
    expect(shape?.points.first, shape?.points.last);
  });
  test('wobbly triangles and rectangles never fall through as circles', () {
    final triangle = recogniseShape(roughPolygon(const [
      Offset(250, 80),
      Offset(430, 330),
      Offset(80, 330),
    ]));
    final rectangle = recogniseShape(roughPolygon(const [
      Offset(90, 100),
      Offset(430, 115),
      Offset(420, 330),
      Offset(80, 315),
    ]));
    expect(triangle?.kind, 'triangle');
    expect(rectangle?.kind, 'rectangle');
  });
  test('old two-point lines expose their middle to area erasing', () {
    final s = Stroke(
        tool: 'pen',
        colorHex: '#000000',
        size: 2,
        x: [0, 300],
        y: [100, 100],
        p: [.2, .8],
        t: [0, 1000]);
    final sampled = sampleStroke(s, 2);
    expect(sampled.x.any((x) => (x - 150).abs() < 2), isTrue);
    expect(sampled.p.length, sampled.x.length);
    expect(sampled.t.last, 1000);
    expect(s.x.length, 2, reason: 'the input/cache stays unchanged');
  });

  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());
  group('drawing surfaces', () {
    late Directory tmp;
    late Repository repo;
    late AppState app;
    setUp(() async {
      if (!haveSqlite) return;
      tmp = Directory.systemTemp.createTempSync('openote_drawing_regression_');
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Drawing');
      app = AppState(repo)
        ..notebookId = nb.id
        ..spellCheckEnabled = false;
      app.reloadNodes();
      await app
          .selectPage(app.nodes.firstWhere((n) => n.kind == NodeKind.page).id);
    });
    tearDown(() {
      if (!haveSqlite) return;
      app.cancelPendingSave();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    test('last selected writing tool is restored at startup', () async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.ballpoint);
      final restored = AppState(repo);
      await restored.init();
      expect(restored.tool, Tool.select);
      expect(restored.preferredInkTool, Tool.ballpoint);
      restored.dispose();
    });
    testWidgets('writing toolbar starts centred, docks vertically and exits',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: AppShell(app: app)));
      await t.pump();
      app.setWritingMode(true);
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);
      expect(t.getSize(find.byType(PageCanvas)).width, greaterThan(1000));
      expect(t.getSize(find.byType(PageCanvas)).height, greaterThan(700));
      expect(find.byTooltip('Pen  (P)'), findsOneWidget);
      final initialToolbar =
          t.getRect(find.byKey(const ValueKey('writing-toolbar')));
      expect(initialToolbar.center.dx, closeTo(700, 1));
      expect(initialToolbar.top, closeTo(8, 1));
      expect(find.text('Pen'), findsOneWidget);
      await t.tap(find.byTooltip('Pen  (P)'));
      await t.pump();
      expect(find.text('Pen width').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('ink-size')).hitTestable(),
          findsOneWidget);

      await t.drag(
        find.byKey(const ValueKey('writing-toolbar-drag-handle')),
        const Offset(-400, 86),
      );
      await t.pumpAndSettle();
      final dockedToolbar =
          t.getRect(find.byKey(const ValueKey('writing-toolbar')));
      expect(dockedToolbar.left, closeTo(8, 1));
      expect(dockedToolbar.height, greaterThan(dockedToolbar.width));
      final penLabel = find.text('Pen');
      expect(penLabel.hitTestable(), findsOneWidget);
      expect(t.getSize(penLabel).width, greaterThan(t.getSize(penLabel).height));
      expect(t.takeException(), isNull);

      await t.tap(find.byTooltip('Pen  (P)'));
      await t.pump(const Duration(milliseconds: 500));
      expect(app.tool, Tool.pen);
      await t.tap(find.byTooltip('Leave writing mode').last);
      await t.pump();
      expect(app.writingMode, isFalse);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('eyedropper shows a crosshair for touch but not pen',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setInkEyedropperActive(true);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      final pen = await t.startGesture(const Offset(200, 300),
          kind: PointerDeviceKind.stylus);
      await t.pump();
      expect(find.byKey(const ValueKey('eyedropper-touch-crosshair')),
          findsNothing);
      await pen.cancel();
      await t.pump();
      app.setInkEyedropperActive(true);
      await t.pump();
      final touch = await t.startGesture(const Offset(200, 300));
      await t.pump();
      expect(find.byKey(const ValueKey('eyedropper-touch-crosshair')),
          findsOneWidget);
      await touch.cancel();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('pen restores its brush while mouse defaults to selection',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.highlighter);
      app.setCustomInkColor('ABCDEF');
      app.setInkSize(8);
      app.setTool(Tool.select);
      app.shapeRecognition = false;
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      Future<void> stroke(PointerDeviceKind kind, double y) async {
        final gesture = await t.startGesture(Offset(200, y), kind: kind);
        await gesture.moveTo(Offset(300, y));
        await gesture.up();
        await t.pump();
      }

      List<Stroke> ink() => [
            for (final b in app.blocks.where((b) => b.type == BlockType.ink))
              for (final s in b.content['strokes'] as List)
                Stroke.fromJson((s as Map).cast<String, dynamic>())
          ];
      await stroke(PointerDeviceKind.stylus, 300);
      expect(ink().single.tool, 'highlighter');
      expect(ink().single.colorHex, '#ABCDEF');
      expect(ink().single.size, 8);
      expect(app.tool, Tool.select);
      await stroke(PointerDeviceKind.mouse, 400);
      expect(ink(), hasLength(1));
      app.setTool(Tool.pen);
      await t.pump();
      await stroke(PointerDeviceKind.mouse, 450);
      expect(ink(), hasLength(2));
      app.setTouchDrawing(TouchDrawing.always);
      await t.pump();
      await stroke(PointerDeviceKind.touch, 500);
      expect(ink(), hasLength(3));
      final first = await t.startGesture(const Offset(200, 350));
      await first.moveTo(const Offset(220, 350));
      final second = await t.startGesture(const Offset(300, 350));
      await first.moveTo(const Offset(230, 360));
      await second.moveTo(const Offset(310, 360));
      await first.up();
      await second.up();
      await t.pump();
      expect(ink(), hasLength(3),
          reason: 'a second finger cancels the unfinished drawing gesture');
      app.cancelPendingSave();
      await t.pumpWidget(const SizedBox());
    });

    for (final mode in EraserMode.values) {
      testWidgets('erased ink is painted again after undo ($mode)', (t) async {
        if (!haveSqlite) return markTestSkipped('sqlite unavailable');
        app.setTool(Tool.pen);
        await t.pumpWidget(MaterialApp(
            home: Scaffold(
                body: ListenableBuilder(
                    listenable: app,
                    builder: (_, __) => PageCanvas(state: app)))));
        await t.pump();
        await t.pump();
        List<Stroke> painted() => t
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((w) => w.painter)
            .whereType<InkPainter>()
            .single
            .strokes;
        final pen = await t.startGesture(const Offset(200, 300),
            kind: PointerDeviceKind.stylus);
        await pen.moveTo(const Offset(460, 300));
        await pen.up();
        await t.pump();
        expect(painted(), hasLength(1));
        final pageId = app.pageId!;
        await t.runAsync(() async {
          await app.flushSave();
          await app.selectPage(null);
          await app.selectPage(pageId);
        });
        await t.pump();
        final original = [for (final s in painted()) s.toJson()];
        app.setTool(Tool.eraser);
        app.eraserMode = mode;
        await t.pump();
        final eraser = await t.startGesture(const Offset(330, 300),
            kind: PointerDeviceKind.stylus);
        await eraser.up();
        await t.pump();
        final erased = [for (final s in painted()) s.toJson()];
        expect(erased, isNot(equals(original)));
        app.undo();
        await t.pump();
        expect([for (final s in painted()) s.toJson()], original,
            reason:
                'Undo must restore the visible ink as well as its page data.');
        app.redo();
        await t.pump();
        expect([for (final s in painted()) s.toJson()], erased);
        await t.runAsync(() async {
          await app.flushSave();
          final saved = repo.readPage(app.notebookId!, pageId);
          expect([
            for (final b in saved.blocks.where((b) => b.type == BlockType.ink))
              for (final raw in b.content['strokes'] as List)
                Map<String, dynamic>.from(raw as Map)..remove('id')
          ], [
            for (final raw in erased)
              Map<String, dynamic>.from(raw)..remove('id')
          ]);
        });
        app.undo();
        await t.pump();
        expect([for (final s in painted()) s.toJson()], original);
        app.cancelPendingSave();
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }

    testWidgets(
        'shape endpoint, erasing and deliberate pen choices work together',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.pen);
      app.shapeRecognition = true;
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      await t.pump();
      final end = app.canvas.screenToPage(const Offset(460, 300));
      final pen = await t.startGesture(const Offset(200, 300),
          kind: PointerDeviceKind.stylus);
      for (var x = 210.0; x <= 400; x += 10) {
        await pen.moveTo(Offset(x, 300));
        await t.pump();
      }
      await t.pump(const Duration(milliseconds: 1000));
      final livePainter = t
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<InkPainter>()
          .single;
      expect(livePainter.wet?.tool, 'ballpoint',
          reason: 'the shape must be visible before PointerUp');
      expect(app.blocks.where((b) => b.type == BlockType.ink), isEmpty,
          reason: 'the stylus is still touching the page');
      await pen.moveTo(const Offset(460, 300));
      await pen.up();
      await t.pump();
      List<Stroke> ink() => [
            for (final b in app.blocks.where((b) => b.type == BlockType.ink))
              for (final s in b.content['strokes'] as List)
                Stroke.fromJson((s as Map).cast<String, dynamic>())
          ];
      expect(ink().single.tool, 'ballpoint');
      expect(ink().single.p, isEmpty);
      expect(ink().single.x.last, closeTo(end.dx, .01));
      app.setTool(Tool.eraser);
      app.eraserMode = EraserMode.stroke;
      await t.pump();
      final eraser = await t.startGesture(const Offset(330, 300),
          kind: PointerDeviceKind.stylus);
      await eraser.up();
      await t.pump();
      expect(ink(), isEmpty);
      app.shapeRecognition = false;
      for (final choice in [
        Tool.highlighter,
        Tool.pen,
        Tool.highlighter,
        Tool.pen
      ]) {
        app.setTool(choice);
        await t.pump();
        final stroke = await t.startGesture(const Offset(200, 350),
            kind: PointerDeviceKind.stylus);
        await stroke.moveTo(const Offset(300, 350));
        await stroke.up();
        await t.pump();
        expect(ink().last.tool, choice == Tool.pen ? 'pen' : 'highlighter');
        expect(app.tool, choice,
            reason: 'lifting the pen must preserve an explicit tool choice');
        final again = await t.startGesture(const Offset(200, 400),
            kind: PointerDeviceKind.stylus);
        await again.moveTo(const Offset(300, 400));
        await again.up();
        await t.pump();
        expect(app.tool, choice);
        expect(ink().last.tool, choice == Tool.pen ? 'pen' : 'highlighter');
      }
      app.cancelPendingSave();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('drawing tools keep independent sizes and persist eraser mode',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.pen);
      app.setInkSize(7);
      app.setTool(Tool.ballpoint);
      expect(app.preferredInkTool, Tool.ballpoint);
      expect(repo.getSetting('preferredInkTool'), Tool.ballpoint.name);
      app.setInkSize(4);
      app.setTool(Tool.highlighter);
      expect(app.preferredInkTool, Tool.highlighter);
      app.setInkSize(26);
      app.setEraserMode(EraserMode.stroke);
      expect(app.inkSizeFor(Tool.pen), 7);
      expect(app.inkSizeFor(Tool.ballpoint), 4);
      expect(app.inkSizeFor(Tool.highlighter), 10);
      app.setTool(Tool.pen);
      expect(app.penSize, 7);
      app.setTool(Tool.highlighter);
      expect(app.penSize, 10);
      expect(repo.getSetting('eraserMode'), EraserMode.stroke.name);
      final stored = repo.getSetting('inkToolSizes') as Map;
      expect(stored[Tool.pen.name], 7);
      expect(stored[Tool.ballpoint.name], 4);
      expect(stored[Tool.highlighter.name], 10);
      app.cancelPendingSave();
      expect(t.takeException(), isNull);
    });
    testWidgets('pen and highlighter keep independent colours', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.pen);
      app.setInkColor(2);
      app.setCustomInkColor('123456');
      app.setTool(Tool.highlighter);
      app.setInkColor(1);
      app.setCustomInkColor('ABCDEF');

      expect(app.inkColorFor(Tool.pen), 2);
      expect(app.customInkColorFor(Tool.pen), '123456');
      expect(app.inkColorFor(Tool.highlighter), 1);
      expect(app.customInkColorFor(Tool.highlighter), 'ABCDEF');
      expect(repo.getSetting('penCustomColor'), '123456');
      expect(repo.getSetting('highlighterCustomColor'), 'ABCDEF');
      app.cancelPendingSave();
    });
    testWidgets('a lasso-selected block follows one finger, not the canvas',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      // Ink remains freehand even when object snapping is enabled. The object
      // grid must not flash behind a lasso move, and release must not quantise
      // handwriting to a cell.
      app.snapToGrid = true;
      app.setTool(Tool.lasso);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      const start = Offset(220, 280);
      final page = app.canvas.screenToPage(start);
      final selected = app.addBlock(
        Block(
            type: BlockType.ink,
            x: page.dx - 40,
            y: page.dy - 20,
            w: 140,
            h: 40,
            content: {
              'strokes': [
                Stroke(
                    tool: 'pen',
                    colorHex: '#000000',
                    size: 2,
                    x: [page.dx - 30, page.dx + 80],
                    y: [page.dy, page.dy],
                    t: [0, 1]).toJson(),
              ],
            }),
      );
      app.select(selected.id);
      await t.pump();
      final canvasBefore = app.canvas.offset;
      final inkBefore = Offset(selected.x, selected.y);
      final pageDelta = const Offset(80, 30) / app.canvas.scale;
      final finger = await t.startGesture(start, kind: PointerDeviceKind.touch);
      await finger.moveBy(const Offset(80, 30));
      await t.pump();
      expect(app.draggingBlock, isTrue);
      expect(
          find.byWidgetPredicate((widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() == '_DragGridPainter'),
          findsNothing);
      await finger.up();
      await t.pump();
      expect(selected.x, closeTo(inkBefore.dx + pageDelta.dx, .1));
      expect(selected.y, closeTo(inkBefore.dy + pageDelta.dy, .1));
      expect(app.canvas.offset, canvasBefore);
      app.cancelPendingSave();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('mouse moves a lasso selection and can lasso elsewhere',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.lasso);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      void addInk(Offset screen) {
        final p = app.canvas.screenToPage(screen);
        app.addBlock(Block(type: BlockType.ink, x: p.dx, y: p.dy, w: 40, h: 0,
            content: {
              'strokes': [
                Stroke(tool: 'pen', colorHex: '#000000', size: 2,
                    x: [p.dx, p.dx + 40], y: [p.dy, p.dy], t: [0, 1])
                    .toJson(),
              ]
            }));
      }

      addInk(const Offset(170, 260));
      addInk(const Offset(470, 400));
      await t.pump();
      Future<void> lasso(Offset topLeft, Offset bottomRight) async {
        final mouse = await t.startGesture(topLeft, kind: PointerDeviceKind.mouse);
        await mouse.moveTo(Offset(bottomRight.dx, topLeft.dy));
        await mouse.moveTo(bottomRight);
        await mouse.moveTo(Offset(topLeft.dx, bottomRight.dy));
        await mouse.moveTo(topLeft);
        await mouse.up();
        await t.pump();
      }

      await lasso(const Offset(140, 230), const Offset(240, 290));
      expect(app.selectedIds, hasLength(1));
      final selected = app.blocks.singleWhere((b) => app.selectedIds.contains(b.id));
      final before = selected.x;
      final move = await t.startGesture(const Offset(180, 260),
          kind: PointerDeviceKind.mouse);
      await move.moveBy(const Offset(50, 30));
      await move.up();
      await t.pump();
      expect(selected.x, closeTo(before + 50 / app.canvas.scale, .1));
      expect(app.tool, Tool.lasso);
      await lasso(const Offset(440, 370), const Offset(540, 430));
      expect(app.selectedIds, hasLength(1));
      expect(app.selectedIds, isNot(contains(selected.id)));
      app.cancelPendingSave();
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('Space held turns a mouse drag into a pan (D3)', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.select);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      final before = app.canvas.offset;
      await t.sendKeyDownEvent(LogicalKeyboardKey.space);
      final g = await t.startGesture(const Offset(300, 300),
          kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, -80));
      await g.up();
      await t.sendKeyUpEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(app.canvas.offset.dy, lessThan(before.dy));
      expect(app.selectedIds, isEmpty, reason: 'no marquee, no new box');
      expect(app.blocks, isEmpty);
      app.cancelPendingSave();
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('the lasso catches boxes and leaves whole drawings alone '
        '(D4, D5)', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      t.view.physicalSize = const Size(1400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      app.setTool(Tool.lasso);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      Map<String, dynamic> line(Offset p) => Stroke(
              tool: 'pen', colorHex: '#000000', size: 2,
              x: [p.dx, p.dx + 30], y: [p.dy, p.dy], t: [0, 1])
          .toJson();
      final a = app.canvas.screenToPage(const Offset(160, 250));
      final word = app.addBlock(Block(type: BlockType.ink, x: a.dx, y: a.dy,
          content: {'strokes': [line(a), line(a + const Offset(0, 10))]}));
      final far = app.canvas.screenToPage(const Offset(600, 450));
      final split = app.addBlock(Block(type: BlockType.ink, x: a.dx, y: a.dy,
          content: {'strokes': [line(a + const Offset(0, 30)), line(far)]}));
      final box = app.addBlock(Block(type: BlockType.text,
          x: a.dx, y: a.dy + 50, w: 60, content: {'text': 'x'}));
      await t.pump();
      final strokesBefore = jsonEncode(word.content['strokes']);
      final g = await t.startGesture(const Offset(140, 230),
          kind: PointerDeviceKind.mouse);
      for (final p in const [Offset(420, 230), Offset(420, 370),
          Offset(140, 370), Offset(140, 230)]) {
        await g.moveTo(p);
      }
      await g.up();
      await t.pump();
      expect(app.selectedIds, containsAll([word.id, box.id]));
      expect(jsonEncode(word.content['strokes']), strokesBefore,
          reason: 'a drawing caught whole is not rewritten');
      expect(app.blocks.where((b) => b.id == word.id), hasLength(1));
      expect((split.content['strokes'] as List), hasLength(1),
          reason: 'only the far stroke stays behind');
      expect(app.selectedIds, hasLength(3));
      app.cancelPendingSave();
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('holding a table moves it and uses object snapping', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.snapToGrid = true;
      app.setTool(Tool.select);
      final table = app.addBlock(
          Block(type: BlockType.table, x: 180, y: 220, w: 320, content: {
        'cells': [
          ['Move me', 'Value'],
          ['A', '1'],
        ]
      }));
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      await t.pump();
      final cell = find.text('Move me');
      expect(cell, findsOneWidget);

      final finger = await t.startGesture(t.getCenter(cell),
          kind: PointerDeviceKind.touch);
      // Object holds use half Flutter's normal 500 ms timeout.
      await t.pump(const Duration(milliseconds: 300));
      await finger.moveBy(const Offset(70, 45));
      await t.pump();
      expect(app.draggingBlock, isTrue);
      expect(table.x, greaterThan(180));
      await finger.up();
      await t.pump();
      expect(app.draggingBlock, isFalse);
      expect(find.byType(SelectionToolbar), findsOneWidget);
      expect(table.x % app.gridSize, closeTo(0, .01));
      expect(table.y % app.gridSize, closeTo(0, .01));

      final beforeMouse = table.x;
      final mouse = await t.startGesture(t.getCenter(cell),
          kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 300));
      await mouse.moveBy(const Offset(55, 0));
      await t.pump();
      await mouse.up();
      await t.pump();
      expect(table.x, greaterThan(beforeMouse));
      app.cancelPendingSave();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('moving and stretching the ruler never moves the canvas',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.pen);
      await t.pump(const Duration(milliseconds: 500));
      app.setRulerVisible(true);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      await t.pump();
      final before = app.canvas.offset;
      final scale = app.canvas.scale;
      final body = find.byKey(const ValueKey('ruler-body'));
      final rulerBefore = t.getCenter(body);
      final g =
          await t.startGesture(rulerBefore, kind: PointerDeviceKind.touch);
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(-12, 8));
        await t.pump();
      }
      await g.up();
      await t.pump();
      expect(app.canvas.offset, before);
      final rulerDelta = t.getCenter(body) - rulerBefore;
      expect(rulerDelta.dx, closeTo(-72, .5));
      expect(rulerDelta.dy, closeTo(48, .5));
      app.setTool(Tool.select);
      await t.pump();
      final first = await t.startGesture(const Offset(280, 250), pointer: 11);
      final rulerWidth = t.getSize(body).width;
      final second = await t.startGesture(const Offset(380, 250), pointer: 12);
      await first.moveBy(const Offset(-40, 0));
      await t.pump();
      await second.moveBy(const Offset(40, 0));
      await t.pump();
      await first.up();
      await second.up();
      await t.pump();
      expect(app.canvas.offset, before);
      expect(app.canvas.scale, scale);
      expect(t.getSize(body).width, greaterThan(rulerWidth));
      expect(app.blocks.where((b) => b.type == BlockType.ink), isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets(
        'a ruler takes over an already resting page finger without zooming the page',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.select);
      app.setRulerVisible(true);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListenableBuilder(
                  listenable: app,
                  builder: (_, __) => PageCanvas(state: app)))));
      await t.pump();
      await t.pump();

      final body = find.byKey(const ValueKey('ruler-body'));
      final rulerCenter = t.getCenter(body);
      final canvasOffset = app.canvas.offset;
      final canvasScale = app.canvas.scale;
      final rulerWidth = t.getSize(body).width;

      // The page contact arrived first. Touching the ruler with the second
      // finger must transfer that contact to the ruler instead of forming a
      // canvas pinch with it.
      final pageFinger = await t.startGesture(
          rulerCenter + const Offset(0, 120),
          pointer: 31,
          kind: PointerDeviceKind.touch);
      final rulerFinger = await t.startGesture(rulerCenter,
          pointer: 32, kind: PointerDeviceKind.touch);
      await pageFinger.moveBy(const Offset(0, 60));
      await t.pump();
      await rulerFinger.up();
      await pageFinger.up();
      await t.pump();

      expect(app.canvas.offset, canvasOffset);
      expect(app.canvas.scale, canvasScale);
      expect(t.getSize(body).width, greaterThan(rulerWidth));

      // Windows can additionally dispatch a precision-touchpad pan/zoom
      // stream while a direct ruler gesture is active. It is a duplicate input
      // family, not an instruction to move the page.
      final heldRulerFinger = await t.startGesture(rulerCenter,
          pointer: 41, kind: PointerDeviceKind.touch);
      final trackpad = TestPointer(42, PointerDeviceKind.trackpad);
      await t.sendEventToBinding(
          trackpad.panZoomStart(rulerCenter + const Offset(0, 120)));
      await t.sendEventToBinding(trackpad.panZoomUpdate(
          rulerCenter + const Offset(0, 120),
          pan: const Offset(0, 90),
          scale: 1.5));
      await t.sendEventToBinding(trackpad.panZoomEnd());
      await t.pump();
      await heldRulerFinger.up();

      expect(app.canvas.offset, canvasOffset);
      expect(app.canvas.scale, canvasScale);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });
}
