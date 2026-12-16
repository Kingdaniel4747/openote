// Canvas touch and block-resize regression coverage:
//
//   "On touch screens, by default dragging with a finger should pan around
//    the page, it shouldn't be the selector tool."
//   "[Boxes] should automatically stop growing before going off the screen
//    (with a small amount of buffer room)."
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kMiddleMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/block_view.dart';
import 'package:openote/canvas/canvas_controller.dart';
import 'package:openote/canvas/page_canvas.dart';
import 'package:openote/canvas/page_title_view.dart';
import 'package:openote/editor/text_block_view.dart';
import 'package:openote/editor/image_block_view.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  group('where an auto-width box stops growing', () {
    test('far from the edge, the ordinary clamp wins and the edge is moot', () {
      expect(autoWidthEdgeCap(blockX: 100, viewportRightPage: 2000), isNull);
    });

    test('near the edge, the box stops a buffer short of it', () {
      expect(autoWidthEdgeCap(blockX: 600, viewportRightPage: 1000),
          1000 - 24 - 600);
    });

    test('hard against the edge, a usable minimum beats a sliver', () {
      expect(autoWidthEdgeCap(blockX: 990, viewportRightPage: 1000),
          TextBlockView.minAutoW,
          reason: 'a 10px text box is worse than poking past the edge');
    });
  });

  group('a selection box takes what it covers (D11)', () {
    const box = Rect.fromLTWH(100, 100, 200, 100);
    test('grazing a corner leaves it behind', () {
      expect(marqueeCatches(const Rect.fromLTWH(0, 0, 120, 120), box), isFalse);
    });
    test('covering most of it takes it', () {
      expect(marqueeCatches(const Rect.fromLTWH(0, 0, 250, 300), box), isTrue);
    });
    test('a line with no area is caught by touching it', () {
      expect(
          marqueeCatches(const Rect.fromLTWH(0, 0, 150, 150),
              const Rect.fromLTWH(100, 100, 200, 0)),
          isTrue);
    });
  });

  group('on the canvas', () {
    late Repository repo;
    late Directory tmp;
    late AppState app;

    setUp(() async {
      if (!haveSqlite) return;
      tmp = Directory.systemTemp.createTempSync('onote_canvas_');
      repo = await Repository.openAt(tmp);
      final nb = await repo.createNotebook('Canvas');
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

    Future<void> pump(WidgetTester t) async {
      // Runs before the framework's no-pending-timers check, unlike the group
      // tearDown: a save that settles after the test body re-arms the 400 ms
      // workspace write.
      addTearDown(app.cancelPendingSave);
      // A PDF page that never renders keeps its 30 s load timeout armed after
      // the widget is gone; unmount and let it (and gesture timers) expire.
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 31));
      });
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: PageCanvas(state: app),
          ),
        ),
      ));
      await t.pump(); // the post-frame view restore
      await t.pump();
    }

    void makePdfPage() {
      app.addBlock(Block(
        type: BlockType.image,
        x: AppState.pageLeftMargin,
        y: AppState.contentTop,
        w: 960,
        h: 1200,
        content: {'pdf': 'sha256:fixture', 'page': 0},
      ));
      app.setPdfEditorView(true);
    }

    testWidgets('a page dragged onto the page becomes a link where it fell',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      late String other;
      await t.runAsync(() async {
        await app.addPage();
        other = app.pageId!;
        app.renameNode(other, 'Elsewhere');
        await app.selectPage(app.pagesOf(app.node(other)!.parentId!).first.id);
      });
      t.view.physicalSize = const Size(1000, 600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      addTearDown(app.cancelPendingSave);
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 31));
      });
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Row(children: [
            SizedBox(
              width: 200,
              child: Draggable<String>(
                data: other,
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: const SizedBox.shrink(),
                child: const Text('Elsewhere row'),
              ),
            ),
            SizedBox(width: 800, height: 600, child: PageCanvas(state: app)),
          ]),
        ),
      ));
      await t.pump();
      await t.pump();

      const drop = Offset(200 + 420, 450);
      final drag =
          await t.startGesture(t.getCenter(find.text('Elsewhere row')));
      await drag.moveTo(const Offset(300, 300));
      await t.pump();
      await drag.moveTo(drop);
      await t.pump();
      await drag.up();
      await t.pump();

      final link = app.blocks.singleWhere((b) =>
          b.type == BlockType.text &&
          '${b.content['text']}'.contains('[[Elsewhere|$other]]'));
      final at = app.canvas.screenToPage(drop - const Offset(200, 0));
      // smartTextPosition lifts a box 12px and snaps it to neighbours.
      expect(link.y, closeTo(at.dy, 24),
          reason: 'it lands where it was dropped');
      expect(link.x, closeTo(at.dx, 60));
    });

    testWidgets('side grips are centered on the stroke and width snaps live',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final image = app.addBlock(
          Block(type: BlockType.image, x: 200, y: 200, w: 180, h: 120));
      app.addBlock(
          Block(type: BlockType.image, x: 200, y: 390, w: 225, h: 150));
      app.select(image.id);
      await pump(t);
      Finder grip(MouseCursor cursor, Size size) => find.descendant(
          of: find.byWidgetPredicate((w) => w is MouseRegion && w.cursor == cursor),
          matching: find.byWidgetPredicate((w) =>
              w is Container && w.constraints?.smallest == size));
      final right = grip(SystemMouseCursors.resizeLeftRight, const Size(10, 28));
      final bottom = grip(SystemMouseCursors.resizeUpDown, const Size(28, 10));
      final selectedBlock = find.ancestor(of: right, matching: find.byType(BlockView));
      final frame = t.getRect(find.descendant(
          of: selectedBlock,
          matching: find.byWidgetPredicate(
              (w) => w is SizedBox && w.key is GlobalKey)).first);
      expect(t.getCenter(right).dx, closeTo(frame.right - app.canvas.scale, .01));
      expect(t.getCenter(bottom).dy, closeTo(frame.bottom - app.canvas.scale, .01));
      final gesture = await t.startGesture(t.getCenter(right));
      await gesture.moveBy(Offset(38 * app.canvas.scale, 0));
      await gesture.moveBy(Offset(3 * app.canvas.scale, 0));
      await t.pump();
      expect(image.w, closeTo(225, .01));
      expect(app.alignGuides, isNotEmpty);
      await gesture.up();
      await t.pump();
      expect(image.w, closeTo(225, .01));
      expect(app.alignGuides, isEmpty);
      app.cancelPendingSave();
    });

    testWidgets('bottom-right rotation handle rotates media and supports undo',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final image = app.addBlock(
          Block(type: BlockType.image, x: 200, y: 200, w: 180, h: 120));
      app.select(image.id);
      await pump(t);
      final handle = find.byKey(const ValueKey('block-corner-grip'));
      expect(handle, findsOneWidget);
      final start = t.getCenter(handle);
      final center = t.getCenter(find.byType(ImageBlockView));
      final radial = start - center;
      final tangent = Offset(-radial.dy, radial.dx) / radial.distance;
      final gesture = await t.startGesture(start);
      await gesture.moveBy(radial / radial.distance * 32);
      expect(image.w, greaterThan(180));
      expect(image.rotation, 0);
      await t.pump();
      await gesture.moveBy(tangent * 30);
      await gesture.moveBy(tangent * 35);
      await t.pump();
      await gesture.up();
      expect(image.rotation, isNot(0));
      expect(Block.fromJson(image.toJson()).rotation, image.rotation);
      app.undo();
      expect(app.blocks.firstWhere((b) => b.id == image.id).rotation, 0);
      await t.pump();
      app.cancelPendingSave();
    });

    testWidgets('bottom-right rotation starts gently from a straight object',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final image = app.addBlock(Block(
          type: BlockType.image, x: 250, y: 250, w: 180, h: 120, rotation: 90));
      app.select(image.id);
      await pump(t);
      final frame = find.ancestor(
          of: find.byType(ImageBlockView),
          matching: find
              .byWidgetPredicate((w) => w is SizedBox && w.key is GlobalKey));
      final center = t.getCenter(frame);
      final handle = t.widget<GestureDetector>(
          find.byKey(const ValueKey('block-corner-grip')));
      // Exercise exact sub-degree updates independently of drag slop.
      handle.onPanStart!(
          DragStartDetails(globalPosition: center + const Offset(600, 0)));
      void turn(double degrees) {
        final angle = degrees * math.pi / 180;
        handle.onPanUpdate!(DragUpdateDetails(
            globalPosition:
                center + Offset(math.cos(angle), math.sin(angle)) * 600));
      }

      turn(.8);
      expect(image.rotation, 90);
      turn(1.2);
      expect(image.rotation, closeTo(91.2, .001));
      turn(1.4);
      expect(image.rotation, closeTo(91.4, .001));
      turn(2.2);
      expect(image.rotation, closeTo(92.2, .001));
      turn(1.4);
      expect(image.rotation, 90);
      turn(1.8);
      expect(image.rotation, 90);
      turn(2.2);
      expect(image.rotation, closeTo(92.2, .001));
      handle.onPanEnd!(DragEndDetails());
      app.undo();
      expect(app.blocks.firstWhere((b) => b.id == image.id).rotation, 90);
      await t.pump();
      app.cancelPendingSave();
    });

    for (final pdf in [false, true]) {
      for (final target in [0.0, 90.0, 180.0, 270.0]) {
        testWidgets(
            '${pdf ? 'PDF' : 'image'} rotation snaps at $target degrees and releases in both directions',
            (t) async {
          if (!haveSqlite) return markTestSkipped('sqlite unavailable');
          final initial = (target - 30) % 360;
          // PDF pages use the same persistent image preview as normal images.
          final preview = app.addBlob(
              File('assets/icon/openote_icon.png').readAsBytesSync(),
              'image/png');
          final image = app.addBlock(Block(
              type: BlockType.image,
              x: 250,
              y: 250,
              w: 180,
              h: 120,
              rotation: initial,
              content: {
                'blob': 'sha256:$preview',
                if (pdf) ...{'pdf': 'sha256:fixture', 'page': 0}
              }));
          app.select(image.id);
          await t.pumpWidget(MaterialApp(
              home: Scaffold(
                  body: AnimatedBuilder(
            animation: app,
            builder: (context, _) => Stack(children: [
              BlockView(block: image, app: app, controller: app.canvas),
            ]),
          ))));
          await t.pumpAndSettle();
          final mediaFrame = find.ancestor(
              of: find.byType(ImageBlockView),
              matching: find.byWidgetPredicate(
                  (w) => w is SizedBox && w.key is GlobalKey));
          final center = t.getCenter(mediaFrame);
          final start = t.getCenter(find.byKey(const ValueKey('block-corner-grip')));
          final gesture = await t.startGesture(start);
          // Cross pan slop before measuring the gesture's starting direction.
          final radial = start - center;
          final tangent = Offset(-radial.dy, radial.dx) / radial.distance;
          await gesture.moveTo(start + tangent * 25);
          // The first accepted drag update can be adjusted by pan slop.
          // A subsequent event supplies an exact pointer position.
          final pointer = start + tangent * 30;
          await gesture.moveTo(pointer);
          await t.pump();
          final vector = pointer - center;
          final pointerAngle = math.atan2(vector.dy, vector.dx);
          final startDegrees = image.rotation;
          Future<void> turnTo(double degrees) async {
            final angle =
                pointerAngle + (degrees - startDegrees) * math.pi / 180;
            await gesture.moveTo(center +
                Offset(math.cos(angle), math.sin(angle)) * vector.distance);
            await t.pump();
          }

          await turnTo(target - 1.4);
          expect(image.rotation, target);
          await turnTo(target + 1.8);
          expect(image.rotation, target,
              reason: 'small movements must not jitter');
          await turnTo(target + 2.2);
          expect(image.rotation, closeTo((target + 2.2) % 360, .001));
          await turnTo(target + 1.4);
          expect(image.rotation, target);
          await turnTo(target - 2.2);
          expect(image.rotation, closeTo((target - 2.2) % 360, .001));
          await turnTo(target - 1);
          await gesture.up();
          expect(image.rotation, target);
          expect(Block.fromJson(image.toJson()).rotation, target);
          app.undo();
          expect(
              app.blocks.firstWhere((b) => b.id == image.id).rotation, initial);
          await t.pump();
          app.cancelPendingSave();
        });
      }
    }

    testWidgets(
        'rotation handles share the image frame and resizing keeps its corner',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final image = app.addBlock(Block(
          type: BlockType.image, x: 250, y: 250, w: 180, h: 120, rotation: 90));
      app.select(image.id);
      await pump(t);
      final handleTransforms = t.widgetList<Transform>(find.ancestor(
          of: find.byKey(const ValueKey('block-corner-grip')), matching: find.byType(Transform)));
      expect(handleTransforms.any((w) => w.transform.storage[1].abs() > .9),
          isTrue);
      final content = find.byType(ImageBlockView);
      final corner = t.getTopLeft(content);
      final resize = find.byWidgetPredicate((w) =>
          w is MouseRegion && w.cursor == SystemMouseCursors.resizeDownRight);
      final radial = t.getCenter(resize) - t.getCenter(content);
      await t.drag(resize, radial / radial.distance * 52);
      expect(image.rotation, 90);
      await t.pump();
      expect((t.getTopLeft(content) - corner).distance, lessThan(.01));
      expect(image.w, greaterThan(180));
      app.cancelPendingSave();
    });

    testWidgets('mouse cursor returns after pen hover while drawing',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.setTool(Tool.pen);
      await pump(t);
      final pen = TestPointer(91, PointerDeviceKind.stylus);
      await t.sendEventToBinding(pen.hover(const Offset(400, 400)));
      await t.pump();
      expect(
          find.byWidgetPredicate(
              (w) => w is MouseRegion && w.cursor == SystemMouseCursors.none),
          findsOneWidget);
      final mouse = TestPointer(92, PointerDeviceKind.mouse);
      await t.sendEventToBinding(mouse.hover(const Offset(420, 400)));
      await t.pump();
      expect(
          find.byWidgetPredicate(
              (w) => w is MouseRegion && w.cursor == SystemMouseCursors.none),
          findsNothing);
    });

    testWidgets('PDF title moves with the page instead of staying fixed',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);

      expect(find.byType(PageTitleView), findsOneWidget);
      final before = t.getTopLeft(find.byType(PageTitleView));
      app.canvas.panBy(const Offset(0, -30));
      await t.pump();
      final after = t.getTopLeft(find.byType(PageTitleView));
      expect(after.dy, closeTo(before.dy - 30, 0.01));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 500));
    });

    testWidgets('PDF trackpad pinch stays under the mouse cursor', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      const cursor = Offset(250, 300);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(mouse.hover(cursor));
      final pagePoint = app.canvas.screenToPage(cursor);

      final trackpad = TestPointer(2, PointerDeviceKind.trackpad);
      const gesturePosition = Offset(600, 450);
      await t.sendEventToBinding(trackpad.panZoomStart(gesturePosition));
      await t.sendEventToBinding(trackpad.panZoomUpdate(gesturePosition,
          pan: const Offset(80, 40), scale: 1.5));
      await t.sendEventToBinding(trackpad.panZoomEnd());
      expect(app.canvas.scale, greaterThan(1));
      final after = app.canvas.screenToPage(cursor);
      expect(after.dx, closeTo(pagePoint.dx, .01));
      expect(after.dy, closeTo(pagePoint.dy, .01));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 500));
    });

    testWidgets('PDF trackpad swipe coasts after the fingers lift', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      final trackpad = TestPointer(2, PointerDeviceKind.trackpad);
      const position = Offset(400, 400);
      await t.sendEventToBinding(trackpad.panZoomStart(position));
      await t.sendEventToBinding(
          trackpad.panZoomUpdate(position, pan: const Offset(0, -80)));
      await t.sendEventToBinding(trackpad.panZoomEnd());
      final liftedAt = app.canvas.offset.dy;
      await t.pump(const Duration(milliseconds: 80));
      expect(app.canvas.offset.dy, lessThan(liftedAt));
      app.canvas.stopMotion();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 500));
    });

    testWidgets('PDF finger swipe coasts after release', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      final finger = await t.startGesture(const Offset(400, 400),
          kind: PointerDeviceKind.touch);
      // The canvas times touch moves with the wall clock, which fake async
      // does not advance. Without a real gap, a fast machine measures 0 µs
      // between down and move and no fling velocity exists.
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await finger.moveBy(const Offset(0, -80));
      await finger.up();
      final liftedAt = app.canvas.offset.dy;
      await t.pump(const Duration(milliseconds: 80));
      expect(app.canvas.offset.dy, lessThan(liftedAt));
      app.canvas.stopMotion();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 500));
    });

    testWidgets('a brief resting touch does not pan or fling the page',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      final before = app.canvas.offset;
      final finger = await t.startGesture(const Offset(400, 400),
          kind: PointerDeviceKind.touch);
      await finger.moveBy(const Offset(3, 4));
      await finger.up();
      await t.pump(const Duration(milliseconds: 80));
      expect(app.canvas.offset, before);
      app.cancelPendingSave();
    });

    testWidgets('a quick finger swipe moves immediately', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      final before = app.canvas.offset;
      final finger = await t.startGesture(const Offset(400, 400),
          kind: PointerDeviceKind.touch);
      await finger.moveBy(const Offset(0, -260));
      expect(app.canvas.offset.dy, lessThan(before.dy));
      await finger.up();
      app.canvas.stopMotion();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('three resting contacts cannot pan or zoom the page',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      final before = app.canvas.offset;
      final scale = app.canvas.scale;
      final first = await t.startGesture(const Offset(300, 350),
          pointer: 11, kind: PointerDeviceKind.touch);
      final second = await t.startGesture(const Offset(400, 350),
          pointer: 12, kind: PointerDeviceKind.touch);
      final third = await t.startGesture(const Offset(350, 400),
          pointer: 13, kind: PointerDeviceKind.touch);
      await first.moveBy(const Offset(-70, -90));
      await second.moveBy(const Offset(80, -70));
      await t.pump();
      await third.up();
      await first.moveBy(const Offset(-30, -30));
      await second.up();
      await first.up();
      await t.pump();
      expect(app.canvas.offset, before);
      expect(app.canvas.scale, scale);
    });

    testWidgets('PDF mouse wheel stops with its last notch', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      makePdfPage();
      await pump(t);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(pointer.hover(const Offset(400, 400)));
      await t.sendEventToBinding(pointer.scroll(const Offset(0, 32)));
      final afterSignal = app.canvas.offset.dy;
      await t.pump(const Duration(milliseconds: 100));
      expect(app.canvas.offset.dy, afterSignal,
          reason: 'a mouse wheel movement must not continue after release');
      app.cancelPendingSave();
    });

    testWidgets('A FINGER DRAG PANS; IT DOES NOT MARQUEE', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      // A block that a marquee from the centre would certainly catch, so a
      // wrong turn in the drag routing shows up as a selection.
      app.addBlock(Block(
          type: BlockType.text,
          x: 200,
          y: 200,
          w: 300,
          content: {'text': 'catch me', 'autoWidth': false}));
      app.select(null);
      await pump(t);

      final before = app.canvas.offset;
      final g = await t.startGesture(const Offset(400, 300),
          kind: PointerDeviceKind.touch);
      await g.moveBy(const Offset(-120, -60));
      await t.pump();
      await g.up();
      await t.pump();

      expect(app.canvas.offset, isNot(before),
          reason: 'the page moved under the finger');
      expect(app.selectedIds, isEmpty,
          reason: 'and nothing was marquee-selected on the way');
      app.cancelPendingSave();
    });

    testWidgets('DRAGGING THE SCROLL BAR SCROLLS — IT DOES NOT MARQUEE',
        (t) async {
      // The canvas's select handler is a raw Listener, outside the gesture
      // arena — so the bar's GestureDetector winning meant nothing to it,
      // and a drag on the track was also a marquee: "it draws up a box
      // behind it as it goes up". The bar now claims its pointers.
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      // Content far below the fold, so the page is taller than the window
      // (the bar only exists then) and a stray marquee would catch nothing —
      // the tell is the pending→marquee mode itself selecting NOTHING while
      // the page also fails to move. Selection empty AND offset moved is
      // the pass.
      app.addBlock(Block(
          type: BlockType.text,
          x: 100,
          y: 2400,
          w: 300,
          content: {'text': 'far below', 'autoWidth': false}));
      app.select(null);
      await pump(t);

      final before = app.canvas.offset;
      final g = await t.startGesture(const Offset(794, 100),
          kind: PointerDeviceKind.mouse);
      await t.pump();
      // Several small moves, as a real mouse produces: a single big jump is
      // swallowed whole by the drag recognizer's ACCEPT and never arrives
      // as an update.
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(0, 30));
        await t.pump();
      }
      await g.up();
      await t.pump();

      expect(app.canvas.offset.dy, lessThan(before.dy),
          reason: 'dragging the thumb down scrolls the page down');
      expect(app.selectedIds, isEmpty,
          reason: 'and no marquee ran behind the bar');
      app.cancelPendingSave();
    });

    testWidgets('two fingers zoom even when one starts on a box (D14)',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.addBlock(Block(
          type: BlockType.text,
          x: 150,
          y: 150,
          w: 200,
          h: 100,
          content: {'text': 'box', 'autoWidth': false}));
      await pump(t);
      final onBox = app.canvas.pageToScreen(const Offset(250, 200));
      final empty = onBox + const Offset(160, 120);
      final scale = app.canvas.scale;
      final pageUnder = app.canvas.screenToPage((onBox + empty) / 2);
      final a = await t.startGesture(onBox, kind: PointerDeviceKind.touch);
      final b = await t.startGesture(empty, kind: PointerDeviceKind.touch);
      for (var i = 1; i <= 6; i++) {
        await a.moveTo(onBox - Offset(10.0 * i, 8.0 * i));
        await b.moveTo(empty + Offset(10.0 * i, 8.0 * i));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(app.canvas.scale, greaterThan(scale));
      expect(
          (app.canvas.pageToScreen(pageUnder) - (onBox + empty) / 2).distance,
          lessThan(2),
          reason: 'the zoom holds the point it started on');
      await a.up();
      await b.up();
      await t.pump();
    });

    testWidgets('two fingers still pan at the furthest zoom in (D14)',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.addBlock(Block(
          type: BlockType.text,
          x: 100,
          y: 2400,
          w: 300,
          content: {'text': 'far below', 'autoWidth': false}));
      await pump(t);
      app.canvas.jumpTo(CanvasController.maxScale, app.canvas.offset);
      await t.pump();
      const p1 = Offset(300, 300), p2 = Offset(500, 300);
      final before = app.canvas.offset;
      final a = await t.startGesture(p1, kind: PointerDeviceKind.touch);
      final b = await t.startGesture(p2, kind: PointerDeviceKind.touch);
      for (var i = 1; i <= 6; i++) {
        await a.moveTo(p1 + Offset(0, -15.0 * i));
        await b.moveTo(p2 + Offset(0, -15.0 * i));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(app.canvas.offset.dy, lessThan(before.dy));
      await a.up();
      await b.up();
      await t.pump();
    });

    testWidgets('a box moved by finger stays under it when zoomed (D15)',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final box = app.addBlock(Block(
          type: BlockType.text,
          x: 200,
          y: 200,
          w: 200,
          h: 100,
          content: {'text': 'move me', 'autoWidth': false}));
      await pump(t);
      app.canvas.jumpTo(.5, Offset.zero);
      app.select(box.id);
      await t.pump();
      final x0 = box.x;
      final from = app.canvas.pageToScreen(const Offset(300, 250));
      final g = await t.startGesture(from, kind: PointerDeviceKind.touch);
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(from + Offset(10.0 * i, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await t.pump();
      // 100 screen px at 50 % zoom is 200 page px; the touch slop eats a
      // little at the start.
      expect(box.x - x0, inInclusiveRange(150, 205));
    });

    testWidgets('middle drag pans over a PDF slide (D9)', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.addBlock(Block(
          type: BlockType.image,
          x: 100,
          y: 100,
          w: 600,
          h: 2000,
          content: {'pdf': 'sha256:fixture', 'page': 0}));
      await pump(t);
      final from = app.canvas.pageToScreen(const Offset(300, 300));
      final middle =
          TestPointer(3, PointerDeviceKind.mouse, null, kMiddleMouseButton);
      await t.sendEventToBinding(middle.down(from));
      final before = app.canvas.offset;
      await t.sendEventToBinding(middle.move(from + const Offset(0, -80)));
      await t.sendEventToBinding(middle.up());
      await t.pump();
      expect(app.canvas.offset.dy, lessThan(before.dy));
    });

    testWidgets(
        'a locked slide is background: a drag on it selects the notes, '
        'a click does not pick it up (D9/D10)', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final slide = app.addBlock(Block(
          type: BlockType.image,
          x: 100,
          y: 100,
          w: 600,
          h: 800,
          content: {'pdf': 'sha256:fixture', 'page': 0, 'locked': true}));
      final note = app.addBlock(Block(
          type: BlockType.text,
          x: 300,
          y: 400,
          w: 200,
          h: 100,
          content: {'text': 'on the slide', 'autoWidth': false}));
      app.select(null);
      await pump(t);

      final g = await t.startGesture(
          app.canvas.pageToScreen(const Offset(250, 350)),
          kind: PointerDeviceKind.mouse);
      await g.moveTo(app.canvas.pageToScreen(const Offset(550, 550)));
      await t.pump();
      await g.up();
      await t.pump();
      expect(app.selectedIds, {note.id},
          reason: 'the box starts on the slide and leaves the slide out');

      await t.tapAt(app.canvas.pageToScreen(const Offset(200, 800)),
          kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 400));
      expect(app.selectedIds, isNot(contains(slide.id)));
      expect(app.blocks.where((b) => b.type == BlockType.text), hasLength(1),
          reason: 'no text box is dropped on the slide');
    });

    test('a PDF locks and unlocks as one document (D10)', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      Block slide(int page, String pdf) => app.addBlock(Block(
          type: BlockType.image,
          x: 0,
          y: page * 900.0,
          w: 600,
          h: 800,
          content: {'pdf': pdf, 'page': page}));
      final a = slide(0, 'sha256:a'), b = slide(1, 'sha256:a');
      final other = slide(0, 'sha256:b');
      expect(app.pdfIsLocked('sha256:a'), isFalse);
      app.setPdfLocked('sha256:a', true);
      expect(a.content['locked'], isTrue);
      expect(b.content['locked'], isTrue);
      expect(other.content['locked'], isNull);
      expect(app.pdfIsLocked('sha256:a'), isTrue);
      app.setPdfLocked('sha256:a', false);
      expect(app.pdfIsLocked('sha256:a'), isFalse);
      expect(b.content.containsKey('locked'), isFalse);
    });

    testWidgets('a mouse drag still marquees', (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final b = app.addBlock(Block(
          type: BlockType.text,
          x: 200,
          y: 300,
          w: 200,
          h: 60,
          content: {'text': 'catch me', 'autoWidth': false}));
      app.select(null);
      await pump(t);

      // Drag a screen rect that certainly covers the block, computed from the
      // live transform so the zoom the canvas restored does not matter.
      final tl = app.canvas.pageToScreen(const Offset(150, 250));
      final br = app.canvas.pageToScreen(const Offset(450, 400));
      final g = await t.startGesture(tl, kind: PointerDeviceKind.mouse);
      await g.moveTo(br);
      await t.pump();
      await g.up();
      await t.pump();

      expect(app.selectedIds, contains(b.id),
          reason: 'pen and mouse keep the selector drag');
      app.cancelPendingSave();
    });

    testWidgets(
        'wheel zooms; Ctrl-wheel scrolls; middle drag pans over a block',
        (t) async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      app.addBlock(Block(
          type: BlockType.text,
          x: 180,
          y: 180,
          w: 300,
          h: 250,
          content: {'text': 'block', 'autoWidth': false}));
      app.addBlock(Block(
          type: BlockType.text,
          x: 100,
          y: 1600,
          w: 300,
          content: {'text': 'below', 'autoWidth': false}));
      await pump(t);

      final wheel = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(wheel.hover(const Offset(400, 300)));
      final scale = app.canvas.scale;
      await t.sendEventToBinding(wheel.scroll(const Offset(0, 120)));
      await t.pump();
      expect(app.canvas.scale, lessThan(scale));
      final beforeScroll = app.canvas.offset;
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendEventToBinding(wheel.scroll(const Offset(0, 120)));
      await t.pump();
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(app.canvas.offset.dy, lessThan(beforeScroll.dy));
      final afterRelease = app.canvas.scale;
      await t.sendEventToBinding(wheel.scroll(const Offset(0, -120)));
      await t.pump();
      expect(app.canvas.scale, greaterThan(afterRelease),
          reason: 'the next wheel event after Ctrl releases must zoom again');

      final from = app.canvas.pageToScreen(const Offset(250, 250));
      final middle =
          TestPointer(2, PointerDeviceKind.mouse, null, kMiddleMouseButton);
      await t.sendEventToBinding(middle.down(from));
      final before = app.canvas.offset;
      await t.sendEventToBinding(middle.move(from + const Offset(-60, -40)));
      await t.sendEventToBinding(middle.up());
      await t.pump();
      expect(app.canvas.offset.dy, lessThan(before.dy));
      app.cancelPendingSave();
    });
  });
}
