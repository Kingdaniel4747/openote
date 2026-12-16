// Consistency pass: copy/paste must carry EVERY block faithfully — the
// clone goes through toJson/fromJson now, because the hand-built copy
// dropped rotation and, worse, rawType + unknownFields: pasting a block a
// newer build had written destroyed its type on the spot.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/canvas/media_drop.dart';

import 'package:openote/core/ids.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/app_shell.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  late Directory tmp;
  late Repository repo;
  late AppState app;

  setUp(() async {
    if (!haveSqlite) return;
    tmp = Directory.systemTemp.createTempSync('onote_paste_');
    repo = await Repository.openAt(tmp);
    final nb = await repo.createNotebook('T');
    app = AppState(repo)
      ..notebookId = nb.id
      ..spellCheckEnabled = false;
    app.reloadNodes();
    final page = app.nodes.firstWhere((n) => n.kind == NodeKind.page);
    await app.selectPage(page.id);
  });

  tearDown(() {
    if (!haveSqlite) return;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('Ctrl+C and Ctrl+V paste a mixed selection onto a new page',
      (tester) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final png = File('assets/icon/openote_icon.png').readAsBytesSync();
    final preview = app.addBlob(png, 'image/png');
    final pdf = app.addBlob(Uint8List.fromList('%PDF-test'.codeUnits), 'application/pdf');
    final originals = [
      app.addBlock(Block(type: BlockType.table, x: 100, y: 180, w: 200,
          content: {'cells': [['Answer', '42']]})),
      app.addBlock(Block(type: BlockType.image, x: 350, y: 180, w: 160, h: 120,
          content: {'blob': 'sha256:$preview', 'mime': 'image/png'})),
      app.addBlock(Block(type: BlockType.image, x: 350, y: 340, w: 160, h: 120,
          content: {'blob': 'sha256:$preview', 'pdf': 'sha256:$pdf', 'page': 0})),
    ];
    final source = app.pageId;
    String? marker;
    app.writeSystemClipboard = (plain, html, token) async {
      marker = token;
      return true;
    };
    await tester.pumpWidget(MaterialApp(home: AppShell(
      app: app,
      readClipboard: () async =>
          (kind: PasteResult.image, text: null, blockToken: marker),
    )));
    await tester.pumpAndSettle();
    app.selectMany(originals.map((b) => b.id));
    await tester.pump();

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await chord(LogicalKeyboardKey.keyC);
    expect(app.ownsBlockClipboard(marker), isTrue);
    await tester.runAsync(app.addPage);
    await tester.pumpAndSettle();
    expect(app.pageId, isNot(source));
    expect(app.titleEditing, isTrue);
    expect(app.blocks, isEmpty);
    await chord(LogicalKeyboardKey.keyV);

    expect(app.blocks.map((b) => b.type), [BlockType.table, BlockType.image, BlockType.image]);
    expect(app.blocks.first.content['cells'], [['Answer', '42']]);
    expect(app.blocks.last.content['pdf'], 'sha256:$pdf');
    expect(app.blocks[1].content['blob'], 'sha256:$preview');
    expect(app.blocks.map((b) => b.id), isNot(contains(anyOf(originals.map((b) => b.id)))));
    expect(app.node(app.pageId)?.title, 'Untitled page');
    expect(app.titleEditing, isFalse);
    app.cancelPendingSave();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('a picture pasted into another notebook brings its bytes', () async {
    if (!haveSqlite) return;
    final png = Uint8List.fromList(List.generate(64, (i) => i));
    final inline = Uint8List.fromList(List.generate(64, (i) => 200 - i));
    final hash = app.addBlob(png, 'image/png');
    final inlineHash = app.addBlob(inline, 'image/png');
    final image = Block.fromJson({
      'id': newId(),
      'type': 'image',
      'x': 10.0,
      'y': 10.0,
      'w': 100.0,
      'content': {'blob': 'sha256:$hash', 'mime': 'image/png'},
    });
    final text = Block.fromJson({
      'id': newId(),
      'type': 'text',
      'x': 10.0,
      'y': 200.0,
      'w': 300.0,
      'content': {'md': 'see ![](sha256:$inlineHash)'},
    });
    app.addBlock(image, recordUndo: false);
    app.addBlock(text, recordUndo: false);
    app.selectMany([image.id, text.id]);
    app.copySelectedBlocks();

    final other = await repo.createNotebook('Other');
    await app.selectNotebook(other.id);
    final page = app.nodes.firstWhere((n) => n.kind == NodeKind.page);
    await app.selectPage(page.id);
    expect(repo.getBlob(other.id, hash), isNull);

    app.pasteBlocks();
    expect(repo.getBlob(other.id, hash), png);
    expect(repo.getBlob(other.id, inlineHash), inline);
  });

  test('a from-the-future block survives copy → paste whole', () {
    if (!haveSqlite) return;
    // A block type this build has never heard of, with a field it has
    // never heard of — exactly what a newer Openote would write.
    final exotic = Block.fromJson({
      'id': newId(),
      'type': 'hologram',
      'x': 10.0,
      'y': 200.0,
      'w': 300.0,
      'rotation': 45.0,
      'content': {'beam': 3},
      'future_field': 'kept',
    });
    app.addBlock(exotic, recordUndo: false);

    app.selectMany([exotic.id]);
    app.copySelectedBlocks();
    app.pasteBlocks();

    final pasted = app.blocks.firstWhere((b) => b.id != exotic.id);
    expect(pasted.id, isNot(exotic.id), reason: 'fresh identity');
    final j = pasted.toJson();
    expect(j['type'], 'hologram',
        reason: 'rawType carries the unknown type — paste must not '
            'flatten it to "unknown"');
    expect(j['future_field'], 'kept',
        reason: 'unknownFields ride along');
    expect(pasted.rotation, 45.0);
    expect(pasted.x, exotic.x + 28, reason: 'offset placement still applies');
    expect(pasted.content['beam'], 3);
  });

  test('ink still re-anchors: stroke ids fresh, coordinates offset', () {
    if (!haveSqlite) return;
    final ink = Block.fromJson({
      'id': newId(),
      'type': 'ink',
      'x': 50.0,
      'y': 300.0,
      'w': 100.0,
      'content': {
        'strokes': [
          {
            'id': 'stroke-1',
            'x': [50.0, 60.0],
            'y': [300.0, 310.0],
          }
        ]
      },
    });
    app.addBlock(ink, recordUndo: false);
    app.selectMany([ink.id]);
    app.copySelectedBlocks();
    app.pasteBlocks();

    final pasted = app.blocks.firstWhere((b) => b.id != ink.id);
    final stroke = (pasted.content['strokes'] as List).first as Map;
    expect(stroke['id'], isNot('stroke-1'));
    expect((stroke['x'] as List).first, 50.0 + 28);
    expect((stroke['y'] as List).first, 300.0 + 28);
  });
}
