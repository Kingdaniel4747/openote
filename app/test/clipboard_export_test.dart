import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/export/clipboard_export.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

class _NoopRepo implements Repository {
  @override
  Uint8List? getBlob(String notebookId, String hash) => null;

  @override
  final notebooksChanged = ChangeNotifier();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Block _text(String t, double x, double y) =>
    Block(type: BlockType.text, x: x, y: y, w: 200, content: {'text': t});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what copied blocks put on the system clipboard (C10)', () {
    test('Markdown as text and formatted HTML, in reading order', () {
      final out = blocksForClipboard([
        _text('second **bold**', 0, 200),
        _text('# Title\n- one\n- *two*\nsee [docs](https://x.test)', 0, 0),
        Block(type: BlockType.table, x: 0, y: 400, content: {
          'cells': [
            ['h1', 'h2'],
            ['a', 'b'],
          ],
        }),
      ]);
      expect(out.plain.indexOf('# Title'), lessThan(out.plain.indexOf('second')));
      expect(out.plain, contains('second **bold**'),
          reason: 'another Openote box takes the formatting as written');
      expect(out.html, contains('<h1>Title</h1>'));
      expect(out.html, contains('<ul><li>one</li><li><i>two</i></li></ul>'));
      expect(out.html, contains('<a href="https://x.test">docs</a>'));
      expect(out.html, contains('<b>bold</b>'));
      expect(out.html, contains('<th>h1</th>'));
    });

    test('text that looks like HTML stays text', () {
      expect(blocksForClipboard([_text('a < b & c', 0, 0)]).html,
          '<p>a &lt; b &amp; c</p>');
    });

    test('blocks without words add nothing', () {
      final out = blocksForClipboard(
          [Block(type: BlockType.ink, x: 0, y: 0, content: {'strokes': []})]);
      expect(out.plain, isEmpty);
    });
  });

  group('copy and paste on the page', () {
    late AppState app;
    setUp(() {
      final repo = _NoopRepo();
      app = AppState(repo)
        ..notebookId = 'nb'
        ..pageId = 'pg';
      addTearDown(() {
        app.cancelPendingSave();
        app.dispose();
        repo.notebooksChanged.dispose();
      });
    });

    test('copying a box puts its words on the system clipboard (C9)', () async {
      final written = <(String, String)>[];
      app.writeSystemClipboard = (plain, html, _) async {
        written.add((plain, html));
        return false;
      };
      app.readSystemClipboardText = () async => written.lastOrNull?.$1;
      final box = _text('**moved**', 10, 10);
      app.blocks.add(box);
      app.select(box.id);
      app.copySelectedBlocks();
      await pumpEventQueue();
      expect(written.single.$1, '**moved**');
      expect(written.single.$2, '<p><b>moved</b></p>');
      expect(await app.blockClipboardIsNewer('**moved**'), isTrue,
          reason: 'a canvas Ctrl+V still pastes the box itself');
    });

    test('a native block marker distinguishes subsequent external clipboard text',
        () async {
      String? marker;
      app.writeSystemClipboard = (_, __, token) async {
        marker = token;
        return true;
      };
      final box = _text('same words', 10, 10);
      app.blocks.add(box);
      app.select(box.id);
      app.copySelectedBlocks();
      await app.waitForClipboardCopy();
      expect(app.ownsBlockClipboard(marker), isTrue);
      expect(app.ownsBlockClipboard(null), isFalse);
      expect(await app.blockClipboardIsNewer('same words'), isFalse);
    });

    test('Ctrl+V lands under the box last typed in, keeping the layout (C8)',
        () {
      app.readSystemClipboardText = () async => null;
      app.writeSystemClipboard = (_, __, ___) async => false;
      final a = _text('a', 100, 100)..h = 40;
      final b = _text('b', 140, 160);
      final typed = _text('typed', 300, 500)..h = 50;
      app.blocks.addAll([a, b, typed]);
      app.setActiveEditor(TextEditingController(), typed, 'text');
      app.selectMany([a.id, b.id]);
      app.copySelectedBlocks();
      final at = app.pastePointUnderLastEdited()!;
      expect(at, const Offset(300, 564));
      app.pasteBlocks(at: at);
      final pasted =
          app.blocks.where((x) => app.selectedIds.contains(x.id)).toList();
      expect(pasted.map((x) => Offset(x.x, x.y)),
          containsAll([const Offset(300, 564), const Offset(340, 624)]));
    });
  });
}
