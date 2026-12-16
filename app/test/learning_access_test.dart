import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/api/learning_access.dart';
import 'package:openote/api/pdf_region_text.dart';
import 'package:pdfrx/pdfrx.dart' show PdfPageRawText, PdfRect;
import 'package:openote/export/pdf_vector_export.dart';
import 'package:openote/ink/handwriting_profile.dart';
import 'package:openote/model/tags.dart';
import 'package:openote/store/notebook_writer.dart' show sha256Hex;
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/state/page_protection.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/learning_access_dialog.dart';

import 'support/sqlite.dart';

// Only this loopback integration test bypasses the widget binding's fake HTTP.
class _LoopbackHttp extends HttpOverrides {}

Map<String, dynamic> body(Map<String, dynamic> result) =>
    jsonDecode((result['content'] as List).first['text'])
        as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Repository repo;
  late AppState app;
  late LearningAccess access;
  Future<void> Function()? beforePdfPrepared;
  Future<PdfRegionText> Function()? pdfText;
  late String first;
  late String second;
  Object? settings;
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());
  setUp(() async {
    if (!haveSqlite) return;
    beforePdfPrepared = null;
    pdfText = null;
    directory = Directory.systemTemp.createTempSync('openote-learning-');
    repo = await Repository.openAt(directory);
    final notebook = await repo.createNotebook('Learning');
    app = AppState(repo);
    await app.selectNotebook(notebook.id);
    first = app.pageId!;
    second = TreeNode(
            kind: NodeKind.page,
            parentId: app.node(first)!.parentId,
            title: 'Second page',
            position: 'a1')
        .id;
    repo.upsertNode(
        notebook.id,
        TreeNode(
            id: second,
            kind: NodeKind.page,
            parentId: app.node(first)!.parentId,
            title: 'Second page',
            position: 'a1'));
    repo.writePage(
        notebook.id,
        second,
        [
          Block(
              type: BlockType.text,
              x: 64,
              y: 100,
              content: {'text': 'Second page stored material'})
        ],
        PageProps());
    app.reloadNodes();
    app.blocks = [
      Block(
          type: BlockType.text,
          x: 64,
          y: 100,
          content: {'text': 'Unsaved first page algebra'})
    ];
    settings = {'port': 0}; // Use OS-assigned ports in parallel tests.
    access = LearningAccess(app,
        readSettings: () => settings,
        writeSettings: (value) => settings = value,
        renderSheet: (_, __, ___) async => Uint8List.fromList([1, 2, 3]),
        extractPdfRegion: (bytes, block, region) async {
          expect(bytes, [1, 2, 3]);
          expect(block.content['page'], 0);
          expect(region, const Rect.fromLTWH(70, 180, 400, 290));
          return pdfText == null
              ? (lines: const <PdfTextLine>[], truncated: false)
              : await pdfText!();
        },
        preparePdf: (bytes, hash,
            {required x, required y, required width}) async {
          expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
          await beforePdfPrepared?.call();
          return [
            Block(
                type: BlockType.image,
                x: x,
                y: y,
                w: width,
                h: width * 1.4,
                content: {'pdf': 'sha256:$hash', 'page': 0})
          ];
        });
    // A saved port of zero is deliberately not accepted in production. Start
    // the test listener on zero explicitly before enabling a sharing mode.
    access.port = 0;
  });
  tearDown(() async {
    if (!haveSqlite) return;
    await access.stop();
    access.dispose();
    app.cancelPendingSave();
    await repo.flushWorkspace();
    app.dispose();
    await Future<void>.delayed(Duration.zero);
    directory.deleteSync(recursive: true);
  });

  Future<void> enable() async {
    await access.start();
    expect(access.error, isNull);
    expect(access.running, isTrue);
  }

  test('startup grants workspace access and includes the guide', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await expectLater(access.call('read_page', {}), throwsFormatException);
    await enable();
    expect(body(await access.call('get_openote_guide', {}))['guide'],
        contains('expectedRevision'));
    await expectLater(access.call('read_page', {'notebookId': 'missing'}),
        throwsFormatException);
    expect(body(await access.call('read_page', {}))['text'],
        contains('Unsaved first'));
    expect(
        body(await access.call('list_pages', {'limit': 1}))['nextOffset'], 1);
    expect(body(await access.call('list_pages', {'offset': 1}))['pages'],
        hasLength(1));
  });

  test('one call creates a notebook with a named seed and usable revision',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final selectedNotebook = app.notebookId;
    await expectLater(
        access.call('create_notebook', {
          'title': 'Invalid seed',
          'pageTitle': ' ',
        }),
        throwsFormatException);
    expect(repo.notebooks.any((b) => b.title == 'Invalid seed'), isFalse);
    final created = body(await access.call('create_notebook', {
      'title': 'Exercises',
      'sectionTitle': 'Linear functions',
      'pageTitle': 'Worksheet',
    }));
    final nb = created['notebookId'] as String;
    final tree = repo.loadNodes(nb);
    expect(tree.map((n) => n.title),
        unorderedEquals(['Linear functions', 'Worksheet']));
    expect(tree.singleWhere((n) => n.id == created['pageId']).parentId,
        created['sectionId']);
    expect(app.notebookId, selectedNotebook);
    expect(app.pageId, first);
    final target = {'notebookId': nb, 'pageId': created['pageId']};
    await access.call('edit_page', {
      ...target,
      'expectedRevision': created['revision'],
      'operations': [
        {'op': 'insert', 'type': 'text', 'x': 64, 'y': 120, 'text': 'Ready'}
      ],
    });
    final page = body(await access.call('create_page', {
      'notebookId': nb,
      'sectionId': created['sectionId'],
      'title': 'Follow-up',
    }));
    final followUp = body(await access.call('list_blocks', {
      'notebookId': nb,
      'pageId': page['pageId'],
    }));
    expect(page['revision'], followUp['revision']);
  });

  test('lookup can omit previews and reading one block omits its neighbours',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final original = app.blocks.single;
    app.blocks.add(Block(
        type: BlockType.text,
        x: 200,
        y: 120,
        content: {'text': 'Target block'}));
    final compact = body(await access.call('list_pages', {'previews': false}));
    expect((compact['pages'] as List).every((p) => !p.containsKey('preview')),
        isTrue);
    final focused =
        body(await access.call('read_page', {'blockId': app.blocks.last.id}));
    expect(focused['text'], contains('Target block'));
    expect(focused['text'], isNot(contains(original.content['text'])));
    // The page revision must not skip a block this client never read.
    final whole = body(await access.call('read_page', {}));
    final block = body(await access.call('read_page',
        {'blockId': app.blocks.last.id, 'ifRevision': whole['revision']}));
    expect(block['unchanged'], isNull);
    expect(
        body(await access.call('read_page', {
          'blockId': app.blocks.last.id,
          'ifRevision': block['textRevision'],
        }))['unchanged'],
        isTrue);
    await expectLater(
        access.call('read_page', {
          'blockId': 'missing',
          'ifRevision': focused['revision'],
        }),
        throwsFormatException);
  });

  test('PDF region text keeps characters outside the basic plane aligned', () {
    // PDFium gives one box per character; an emoji is two UTF-16 units.
    final raw = PdfPageRawText('a\u{1F600}b', const [
      PdfRect(0, 10, 5, 0),
      PdfRect(10, 10, 15, 0),
      PdfRect(20, 10, 25, 0),
    ]);
    final read = pdfTextInRegion(raw, const Rect.fromLTRB(0, 0, 100, 20),
        (r) => Rect.fromLTRB(r.left, 0, r.right, 10));
    expect(read.lines.single.text, 'a\u{1F600}b');
    expect(read.lines.single.bounds.right, 25);
  });

  test(
      'PDF crop returns positions, gives a scan fallback, and revokes pending reads',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final nb = app.notebookId!;
    final hash =
        app.importBlob(nb, Uint8List.fromList([1, 2, 3]), 'application/pdf');
    final block = Block(
        type: BlockType.image,
        x: 64,
        y: 120,
        content: {'pdf': hash, 'page': 0});
    app.blocks.add(block);
    final args = {
      'notebookId': nb,
      'pageId': first,
      'blockId': block.id,
      'x': 70,
      'y': 180,
      'width': 400,
      'height': 290
    };
    expect(
        body(await access.call('read_pdf_region', args))['needsImage'], true);
    const line = (text: '7', bounds: Rect.fromLTWH(121, 190, 8, 18));
    pdfText = () async => (lines: [line], truncated: false);
    final result = body(await access.call('read_pdf_region', args));
    expect((result['lines'] as List).single,
        {'text': '7', 'x': 121, 'y': 190, 'width': 8, 'height': 18});
    final started = Completer<void>();
    final waiting = Completer<PdfRegionText>();
    pdfText = () {
      started.complete();
      return waiting.future;
    };
    final rejected = expectLater(
        access.call('read_pdf_region', args), throwsFormatException);
    await started.future;
    app.protectNode(first, 'test-passcode', UnlockPolicy.session);
    expect(app.unlockNode(first, 'test-passcode'), true);
    waiting.complete((lines: [line], truncated: false));
    await rejected;
  });

  test('creates, edits and undoes on another notebook without navigating',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final original = app.notebookId!;
    final other = await repo.createNotebook('Other');
    final sections =
        body(await access.call('list_sections', {'notebookId': other.id}))[
            'sections'] as List;
    final created = body(await access.call('create_page', {
      'notebookId': other.id,
      'sectionId': sections.first['sectionId'],
      'title': 'Lernzettel',
    }));
    final target = {'notebookId': other.id, 'pageId': created['pageId']};
    final initial = body(await access.call('list_blocks', target));
    final changed = body(await access.call('edit_page', {
      ...target,
      'expectedRevision': initial['revision'],
      'operations': [
        {
          'op': 'insert',
          'type': 'text',
          'x': 64,
          'y': 110,
          'text': 'New lesson'
        },
        {'op': 'insert', 'type': 'graph', 'x': 450, 'y': 110, 'latex': 'y=x^2'},
        {
          'op': 'insert',
          'type': 'flashcard',
          'x': 64,
          'y': 300,
          'front': 'Question',
          'back': 'Answer'
        },
      ],
    }));
    expect(app.notebookId, original);
    expect(app.pageId, first);
    final persisted = repo.readPage(other.id, created['pageId'] as String);
    expect(persisted.blocks.map((b) => b.type),
        [BlockType.text, BlockType.graph, BlockType.flashcard]);
    expect(body(await access.call('read_page', target))['text'],
        contains('New lesson'));
    expect(
        body(await access.call('search_pages', {'query': 'new lesson'}))[
            'matches'],
        hasLength(1));
    expect(body(await access.call('list_pages', {}))['pages'],
        contains(containsPair('pageId', created['pageId'])));
    await access.call(
        'undo_page_edit', {...target, 'expectedRevision': changed['revision']});
    expect(
        repo.readPage(other.id, created['pageId'] as String).blocks, isEmpty);
  });

  test('a batch fails atomically and one native undo takes back a valid batch',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final target = {'notebookId': app.notebookId!, 'pageId': first};
    final initial = body(await access.call('list_blocks', target));
    final id = app.blocks.single.id;
    final change = {
      ...target,
      'expectedRevision': initial['revision'],
      'operations': [
        {'op': 'update', 'blockId': id, 'text': 'Replaced'},
        {'op': 'move', 'blockId': id, 'x': 400},
      ]
    };
    await expectLater(
        access.call('edit_page', {
          ...change,
          'operations': [
            ...change['operations'] as List,
            {'op': 'delete', 'blockId': 'bad'}
          ],
        }),
        throwsFormatException);
    expect(app.blocks.single.content['text'], contains('Unsaved first'));
    expect(app.blocks.single.x, 64);
    final revisionBefore = app.docRevision;
    await access.call('edit_page', change);
    expect(repo.readPage(app.notebookId!, first).blocks.single.content['text'],
        'Replaced');
    expect(app.docRevision, revisionBefore + 1);
    expect(app.blocks.single.content['text'], 'Replaced');
    expect(app.blocks.single.x, 400);
    await expectLater(access.call('edit_page', change), throwsFormatException);
    app.undo();
    expect(app.blocks.single.content['text'], contains('Unsaved first'));
    expect(app.blocks.single.x, 64);
  });

  test('real HTTP endpoint returns live text to an MCP client', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final uri = Uri.parse(access.url!);
    final client = _LoopbackHttp().createHttpClient(null);
    try {
      expect(
          access.clientConfig,
          '[mcp_servers.openote]\nurl = "$uri"\n'
          'http_headers = { Authorization = "${access.authorizationHeader}" }\n');
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.headers.set('Authorization', access.authorizationHeader);
      request.headers.set('Accept', 'application/json, text/event-stream');
      request.write(jsonEncode({
        'jsonrpc': '2.0',
        'id': 42,
        'method': 'tools/call',
        'params': {'name': 'read_page'}
      }));
      final response = await request.close();
      expect(response.statusCode, 200);
      final result = jsonDecode(await utf8.decoder.bind(response).join());
      expect(result['id'], 42);
      expect(body((result['result'] as Map).cast<String, dynamic>())['text'],
          contains('Unsaved first page algebra'));
    } finally {
      client.close(force: true);
    }

    await access.stop();
    await expectLater(
        Socket.connect(uri.host, uri.port, timeout: const Duration(seconds: 2)),
        throwsA(isA<SocketException>()));
    await enable();
    expect(access.url, uri.toString());
    final connection = await Socket.connect(uri.host, uri.port);
    connection.destroy();
  });

  test(
      'split focus determines current page and book reads both unsaved editors',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final split = await app.createSplitEditor();
    await split.selectPage(second);
    split.blocks.single.content['text'] = 'Unsaved split material';
    app.focusLearningEditor(split);
    await enable();
    expect(body(await access.call('get_context', {}))['currentPageId'], second);
    expect(body(await access.call('read_page', {}))['text'],
        contains('Unsaved split'));
    expect(body(await access.call('read_page', {'pageId': first}))['text'],
        contains('Unsaved first'));
    app.focusLearningEditor(app);
  });

  test('pending editor text is readable without modifying its stored block',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final controller = TextEditingController(text: 'Still typing this');
    final block = app.blocks.single;
    app.setActiveEditor(controller, block, 'text');
    await enable();
    expect(body(await access.call('read_page', {}))['text'],
        contains('Still typing this'));
    expect(block.content['text'], contains('Unsaved first'));
    app.clearActiveEditor(block.id);
    controller.dispose();
  });

  test('locked pages are excluded from listing, search, text and images',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    app.protectNode(second, 'test-passcode', UnlockPolicy.session);
    expect(body(await access.call('list_pages', {}))['total'], 1);
    expect(
        body(await access.call('search_pages', {'query': 'stored material'}))[
            'matches'],
        isEmpty);
    await expectLater(
        access.call('read_page', {'pageId': second}), throwsFormatException);
    await expectLater(access.call('read_page_image', {'pageId': second}),
        throwsFormatException);
  });

  test('a local unlock in another pane never grants MCP access', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final split = await app.createSplitEditor();
    await split.selectPage(second);
    app.protectNode(first, 'first-passcode', UnlockPolicy.session);
    app.focusLearningEditor(split);
    await enable();
    await expectLater(
        access.call('read_page', {'pageId': first}), throwsFormatException);
    split.reloadProtection();
    expect(split.unlockNode(first, 'first-passcode'), true);
    expect(split.isLocked(first), isFalse);
    await expectLater(
        access.call('read_page', {'pageId': first}), throwsFormatException);
    await expectLater(access.call('read_page_image', {'pageId': first}),
        throwsFormatException);
    expect(body(await access.call('list_pages', {}))['total'], 1);
    app.protectNode(first, 'new-passcode', UnlockPolicy.session);
    await expectLater(
        access.call('read_page', {'pageId': first}), throwsFormatException);
    app.focusLearningEditor(app);
  });

  test(
      'long text has bounded continuations, unchanged revision and change detection',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    app.blocks.single.content['text'] = 'word ' * 5000;
    await enable();
    final firstPart = body(await access.call('read_page', {'maxChars': 256}));
    expect((firstPart['text'] as String).length, 256);
    expect(firstPart['nextOffset'], 256);
    final next =
        body(await access.call('read_page', {'offset': 256, 'maxChars': 256}));
    expect(next['revision'], firstPart['revision']);
    expect(
        body(await access.call(
            'read_page', {'ifRevision': firstPart['revision']}))['unchanged'],
        true);
    app.blocks.single.content['text'] = 'Changed';
    final changed = body(
        await access.call('read_page', {'ifRevision': firstPart['revision']}));
    expect(changed['revision'], isNot(firstPart['revision']));
    expect(changed['text'], contains('Changed'));
    await expectLater(
        access.call('read_page', {'maxChars': 1000000}), throwsFormatException);
    await expectLater(
        access.call('read_page', {'offset': -1}), throwsFormatException);
  });

  test(
      'search includes live text and PDF source text without dumping ink arrays',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    app.blocks.add(Block(
        type: BlockType.image,
        x: 0,
        y: 200,
        content: {'sourceText': 'Photosynthesis from PDF'}));
    app.blocks.add(
        Block(type: BlockType.ink, x: 0, y: 300, content: {'strokes': []}));
    await enable();
    expect(
        body(
            await access.call('search_pages', {'query': 'algebra'}))['matches'],
        hasLength(1));
    expect(
        body(await access.call('search_pages', {'query': 'photosynthesis'}))[
            'matches'],
        hasLength(1));
    final text = body(await access.call('read_page', {}));
    expect(text['hasVisuals'], true);
    expect(text['text'], contains('read_page_image'));
    expect(text['text'], isNot(contains('"strokes"')));
  });

  test('image sheets are cached by content, invalidated by edits', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    var renders = 0;
    await access.stop();
    access.dispose();
    access = LearningAccess(app,
        readSettings: () => null,
        writeSettings: (_) {},
        renderSheet: (snapshot, sheet, size) async {
          renders++;
          expect(
              snapshot.blocks.single.content['text'], contains('first page'));
          return Uint8List.fromList([1, 2, 3]);
        })
      ..port = 0;
    await enable();
    final result = await access.call('read_page_image', {});
    expect((result['content'] as List)[1]['type'], 'image');
    expect(body(result)['totalSheets'], 1);
    await access.call('read_page_image', {});
    expect(renders, 1);
    app.blocks.single.content['text'] = 'Modified first page';
    await access.call('read_page_image', {});
    expect(renders, 2);
    await expectLater(
        access.call('read_page_image', {'sheet': 100}), throwsFormatException);
  });

  for (final change in ['lock', 'off']) {
    test('async image response is revoked after $change changes', () async {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final rendering = Completer<Uint8List>();
      final started = Completer<void>();
      await access.stop();
      access.dispose();
      access = LearningAccess(app,
          readSettings: () => null,
          writeSettings: (_) {},
          renderSheet: (_, __, ___) {
            started.complete();
            return rendering.future;
          })
        ..port = 0;
      await enable();
      final image = access.call('read_page_image', {});
      final rejected = expectLater(image, throwsFormatException);
      await started.future;
      if (change == 'lock') {
        app.protectNode(first, 'test-passcode', UnlockPolicy.session);
      }
      if (change == 'off') await access.stop();
      rendering.complete(Uint8List.fromList([1, 2, 3]));
      await rejected;
    });
  }

  test('long and wide page images provide bounded sheets and detailed crops',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    app.blocks.add(Block(
        type: BlockType.text,
        x: 1500,
        y: 5000,
        w: 500,
        content: {'text': 'Far right and bottom'}));
    final full = PdfPageSnapshot.capture(app, first, expandCanvas: true);
    expect(full.pageProps.pageWidth, greaterThanOrEqualTo(2024));
    expect(snapshotSheetCount(full), greaterThan(1));
    final oneSheet =
        await buildSnapshotPdf(full, title: 'Long page', sheetIndex: 0);
    expect(latin1.decode(oneSheet), contains('/Count 1'));
    final crop = PdfPageSnapshot.capture(app, first,
        region: const Rect.fromLTWH(1500, 4900, 500, 500));
    expect(snapshotSheetCount(crop), 1);
    final cropped =
        await buildSnapshotPdf(crop, title: 'Detail', sheetIndex: 0);
    expect(latin1.decode(cropped), contains('/Count 1'));
    await enable();
    final result = body(await access.call('read_page_image',
        {'x': 1500, 'y': 4900, 'width': 500, 'height': 500}));
    expect(result['totalSheets'], 1);
    await expectLater(
        access.call('read_page_image', {'x': 10}), throwsFormatException);
    await expectLater(
        access.call('read_page_image',
            {'x': 0, 'y': 0, 'width': 100, 'height': 100, 'sheet': 0}),
        throwsFormatException);
  });

  test('snapshot freezes text, images and page title before asynchronous work',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final hash = app.addBlob(Uint8List.fromList([1, 2, 3]), 'image/png');
    app.blocks.add(
        Block(type: BlockType.image, x: 0, y: 200, content: {'blob': hash}));
    final snapshot = PdfPageSnapshot.capture(app, first, linkedTitles: false);
    app.blocks.first.content['text'] = 'Changed';
    app.node(first)!.title = 'Changed title';
    final other = await repo.createNotebook('Other');
    await app.selectNotebook(other.id);
    expect(snapshot.blocks.first.content['text'], contains('Unsaved first'));
    expect(snapshot.blob(hash), [1, 2, 3]);
    expect(snapshot.node(first)!.title, isNot('Changed title'));
    expect(snapshot.node(second), isNull);
  });

  test('legacy read-only credentials are replaced once', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final legacy = 'a' * 43;
    settings = {'token': legacy};
    await enable();
    final header = access.authorizationHeader;
    final firstPort = access.port;
    expect(header, isNot('Bearer $legacy'));
    await access.stop();
    access.dispose();
    access = LearningAccess(app,
        readSettings: () => settings,
        writeSettings: (value) => settings = value);
    await enable();
    expect(access.authorizationHeader, header);
    expect(access.port, firstPort);
    expect((settings as Map)['version'], 2);
  });

  test('inherited protection survives local unlock across notebooks and edits',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final nb = app.notebookId!;
    final section = app.node(first)!.parentId!;
    final target = {'notebookId': nb, 'pageId': first};
    final known = body(await access.call('list_blocks', target));
    app.protectNode(section, 'test-passcode', UnlockPolicy.session);
    expect(app.unlockNode(section, 'test-passcode'), isTrue);
    expect(app.isLocked(first), isFalse);
    expect(body(await access.call('get_context', {}))['currentPageId'], isNull);
    final other = await repo.createNotebook('Other');
    await app.selectNotebook(other.id);
    expect(body(await access.call('list_pages', {'notebookId': nb}))['pages'],
        isEmpty);
    expect(
        body(
            await access.call('list_sections', {'notebookId': nb}))['sections'],
        isEmpty);
    for (final name in ['read_page', 'read_page_image', 'list_blocks']) {
      await expectLater(access.call(name, target), throwsFormatException);
    }
    await expectLater(
        access.call('create_page',
            {'notebookId': nb, 'sectionId': section, 'title': 'Hidden'}),
        throwsFormatException);
    final expected = {...target, 'expectedRevision': known['revision']};
    await expectLater(
        access.call('edit_page', {
          ...expected,
          'operations': [
            {
              'op': 'insert',
              'type': 'text',
              'x': 64,
              'y': 120,
              'text': 'Hidden'
            }
          ],
        }),
        throwsFormatException);
    await expectLater(
        access.call('undo_page_edit', expected), throwsFormatException);
    await expectLater(access.call('import_pdf', {...expected, 'pdfBase64': ''}),
        throwsFormatException);
  });

  test('subpages inherit a passcode even on a different notebook', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final nb = app.notebookId!;
    final parent = app.node(first)!;
    final child = app.node(second)!;
    parent.position = 'a001';
    child
      ..position = 'a002'
      ..level = 1;
    repo.upsertNode(nb, parent);
    repo.upsertNode(nb, child);
    app.reloadNodes();
    app.protectNode(first, 'test-passcode', UnlockPolicy.session);
    expect(app.unlockNode(first, 'test-passcode'), isTrue);
    expect(app.isLocked(second), isFalse);
    final other = await repo.createNotebook('Other');
    await app.selectNotebook(other.id);
    expect(body(await access.call('list_pages', {'notebookId': nb}))['pages'],
        isEmpty);
    await expectLater(
        access.call('read_page', {'notebookId': nb, 'pageId': second}),
        throwsFormatException);
  });

  test('imports a PDF printout by bytes and adds an overlay by canvas position',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final target = {'notebookId': app.notebookId!, 'pageId': second};
    final initial = body(await access.call('list_blocks', target));
    final pdf = pw.Document()
      ..addPage(pw.Page(build: (_) => pw.Text('Worksheet')));
    final imported = body(await access.call('import_pdf', {
      ...target,
      'expectedRevision': initial['revision'],
      'pdfBase64': base64Encode(await pdf.save()),
      'x': 60,
      'y': 300,
      'width': 600,
    }));
    final printout = (imported['pdfBlocks'] as List).single as Map;
    expect(printout['pdfPage'], 0);
    expect(printout['width'], 600);
    expect(app.pageId, first);
    await access.call('edit_page', {
      ...target,
      'expectedRevision': imported['revision'],
      'operations': [
        {'op': 'insert', 'type': 'math', 'x': 95, 'y': 352, 'latex': '2+2=4'}
      ],
    });
    final blocks = repo.readPage(app.notebookId!, second).blocks;
    expect(blocks.firstWhere((b) => b.type == BlockType.image).y, 300);
    expect(blocks.firstWhere((b) => b.type == BlockType.math).content['latex'],
        '2+2=4');
  });

  test(
      'a background edit preserves the other canvas and becomes native Undo on open',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    app.learning.port = 0;
    await app.learning.start();
    final liveRevision = app.docRevision;
    final target = {'notebookId': app.notebookId!, 'pageId': second};
    final initial = body(await app.learning.call('list_blocks', target));
    await app.learning.call('edit_page', {
      ...target,
      'expectedRevision': initial['revision'],
      'operations': [
        {
          'op': 'insert',
          'type': 'text',
          'x': 64,
          'y': 320,
          'text': 'New lesson'
        },
      ],
    });
    expect(app.docRevision, liveRevision);
    expect(app.pageId, first);
    await app.selectPage(second);
    expect(app.blocks, hasLength(2));
    app.undo();
    expect(app.blocks.single.content['text'], contains('stored material'));
    await app.learning.stop();
  });

  test('MyHandwrite revisions survive persistence and support MCP undo',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final profile = HandwritingProfile();
    final sample = Stroke(
        tool: 'pen',
        colorHex: 'auto',
        size: 2.5,
        strokeStart: 0,
        x: [20, 60],
        y: [48, 112],
        p: [.3, .7],
        t: [0, 40]);
    for (final character in profile.pendingCharacters) {
      profile.addSample(character, [sample]);
    }
    app.saveHandwritingProfile(profile);
    await enable();
    final target = {'notebookId': app.notebookId!, 'pageId': first};
    final initial = body(await access.call('list_blocks', target));
    final edited = body(await access.call('edit_page', {
      ...target,
      'expectedRevision': initial['revision'],
      'operations': [
        {
          'op': 'insert',
          'type': 'handwriting',
          'x': 140,
          'y': 350,
          'text': 'abc',
          'height': 28
        },
      ],
    }));
    expect(app.blocks.last.type, BlockType.ink);
    await app.selectPage(second);
    expect(repo.readPage(app.notebookId!, first).blocks.last.content['ink'],
        isA<Map>());
    await app.selectPage(first);
    final loaded = body(await access.call('list_blocks', target));
    expect(loaded['revision'], edited['revision']);
    await access.call(
        'undo_page_edit', {...target, 'expectedRevision': loaded['revision']});
    expect(app.blocks.single.type, BlockType.text);
  });

  test('rejects unsafe placement and preserves tags and formula source on edit',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final b = app.blocks.single;
    final hash = 'a' * 64;
    b.content['text'] = 'Header\nTask\n![photo](sha256:$hash)';
    NoteTag.writeInto(b.content, [NoteTag(kind: TagKind.todo, line: 1)]);
    final formula = Block(
        type: BlockType.math,
        x: 200,
        y: 250,
        content: {'latex': '1+1', 'linearSource': '1+1'});
    app.blocks.add(formula);
    final target = {'notebookId': app.notebookId!, 'pageId': first};
    final initial = body(await access.call('list_blocks', target));
    final expected = {...target, 'expectedRevision': initial['revision']};
    await expectLater(
        access.call('edit_page', {
          ...expected,
          'operations': [
            {'op': 'move', 'blockId': b.id, 'y': 0}
          ],
        }),
        throwsFormatException);
    await expectLater(
        access.call('edit_page', {
          ...expected,
          'operations': [
            {'op': 'update', 'blockId': b.id, 'text': "sha256:${'b' * 64}"}
          ],
        }),
        throwsFormatException);
    await expectLater(
        access.call('edit_page', {
          ...expected,
          'operations': [
            {'op': 'update', 'blockId': b.id, 'text': "![photo](${'b' * 64})"},
          ],
        }),
        throwsFormatException);
    await access.call('edit_page', {
      ...expected,
      'operations': [
        {
          'op': 'update',
          'blockId': b.id,
          'replaceText': {'from': 'Header', 'to': 'New line\nHeader'}
        },
        {'op': 'update', 'blockId': formula.id, 'latex': '2+2'},
      ],
    });
    expect(NoteTag.listFrom(app.blocks.first.content).single.line, 2);
    expect(app.blocks.first.content['text'], contains('sha256:$hash'));
    expect(app.blocks.last.content['latex'], '2+2');
    expect(app.blocks.last.content.containsKey('linearSource'), isFalse);
  });

  test('a passcode added during PDF preparation prevents storing its bytes',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await enable();
    final started = Completer<void>();
    final resume = Completer<void>();
    beforePdfPrepared = () {
      started.complete();
      return resume.future;
    };
    final nb = app.notebookId!;
    final target = {'notebookId': nb, 'pageId': second};
    final initial = body(await access.call('list_blocks', target));
    final bytes = await (pw.Document()
          ..addPage(pw.Page(build: (_) => pw.Text('Worksheet'))))
        .save();
    final pending = access.call('import_pdf', {
      ...target,
      'expectedRevision': initial['revision'],
      'pdfBase64': base64Encode(bytes),
    });
    final rejected = expectLater(pending, throwsFormatException);
    await started.future;
    app.protectNode(second, 'test-passcode', UnlockPolicy.session);
    expect(app.unlockNode(second, 'test-passcode'), isTrue);
    resume.complete();
    await rejected;
    expect(repo.readPage(nb, second).blocks.single.type, BlockType.text);
    expect(repo.containerBlob(nb, sha256Hex(bytes)), isNull);
  });

  testWidgets('connection settings fit a narrow window in German',
      (tester) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await tester.runAsync(enable);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('de'),
      supportedLocales: const [Locale('de'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
          body: Center(
              child: SizedBox(
                  width: 240, child: LearningConnectionPanel(access: access)))),
    ));
    expect(find.text('MCP läuft auf diesem Gerät.'), findsOneWidget);
    expect(find.text('MCP-Konfiguration kopieren'), findsOneWidget);
    expect(find.text(access.url!), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
