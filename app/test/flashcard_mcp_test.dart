import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/api/learning_access.dart';
import 'package:openote/flashcards/flow_selection.dart';
import 'package:openote/flashcards/flow_store.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/flashcards/study_source.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

Map<String, dynamic> body(Map<String, dynamic> result) =>
    jsonDecode((result['content'] as List).first['text'])
        as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final haveSqlite = initSqliteForTests();
  late Directory dir;
  late Repository repo;
  late AppState app;
  late LearningAccess access;
  late String nb;
  var notified = 0;

  setUp(() async {
    if (!haveSqlite) return;
    dir = Directory.systemTemp.createTempSync('openote-fc-mcp-');
    repo = await Repository.openAt(dir);
    nb = (await repo.createNotebook('Spanisch')).id;
    app = AppState(repo);
    await app.selectNotebook(nb);
    notified = 0;
    app.addListener(() => notified++);
    access = LearningAccess(app,
        readSettings: () => {'port': 0}, writeSettings: (_) {});
    access.port = 0;
    await access.start();
  });
  tearDown(() async {
    if (!haveSqlite) return;
    await access.stop();
    access.dispose();
    app.cancelPendingSave();
    await repo.flushWorkspace();
    app.dispose();
    await Future<void>.delayed(Duration.zero);
    dir.deleteSync(recursive: true);
  });

  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> args) async =>
      body(await access.call(name, args));

  Future<String> deck(List<Map<String, String>> cards,
      {String name = 'Lektion 8', String? parent}) async {
    final r = await call('create_flashcard_deck', {
      'notebookId': nb,
      if (parent != null) 'parentId': parent,
      'name': name,
      'cards': cards
    });
    return r['id'] as String;
  }

  test('list shows the tree without rounds and card contents', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final folder = (await call('create_flashcard_folder',
        {'notebookId': nb, 'name': 'Buch 1'}))['id'] as String;
    final id = await deck([
      {'front': 'casa', 'back': 'Haus'}
    ], parent: folder);
    final stored = app.flashcards.get(nb, id)!;
    app.flashcards.saveSession(app.flashcards.startSession(
        StudySource([(id: id, folder: false)]),
        StudyMode.cards,
        const StudySettings()));
    final tree = await call('list_flashcards', {});
    final book = (tree['notebooks'] as List).single as Map;
    expect(book['name'], 'Spanisch');
    final f = (book['children'] as List).single as Map;
    expect(f['kind'], 'folder');
    final d = (f['children'] as List).single as Map;
    expect(d, {'id': id, 'name': 'Lektion 8', 'kind': 'deck', 'cardCount': 1});
    expect(stored.cards.length, 1);
    expect(jsonEncode(tree).contains('casa'), isFalse);
    expect(
        (await call('list_flashcards', {'notebookId': nb}))['notebooks'],
        hasLength(1));
  });

  test('a flow is not listed', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final id = await deck([
      {'front': 'casa', 'back': 'Haus'}
    ]);
    FlowStore(app.flashcards).create(name: 'Mein Flow', count: 1, sources: [
      FlowSource(kind: FlowSourceKind.deck, notebookId: nb, itemId: id)
    ]);
    final tree = await call('list_flashcards', {});
    expect(jsonEncode(tree).contains('Mein Flow'), isFalse);
    final book = (tree['notebooks'] as List).single as Map;
    expect(book['children'], hasLength(1));
  });

  test('a deck with cards is created in one call and can be read', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final before = notified;
    final r = await call('create_flashcard_deck', {
      'notebookId': nb,
      'name': 'Lektion 8',
      'cards': [
        {'front': ' casa ', 'back': 'Haus'},
        {'front': 'perro', 'back': 'Hund; Rüde'}
      ]
    });
    expect(r['added'], 2);
    expect(notified, greaterThan(before));
    final read = await call('read_flashcard_deck', {'deckId': r['id']});
    expect(read['name'], 'Lektion 8');
    expect(read['path'], 'Spanisch');
    expect((read['cards'] as List).map((c) => c['front']), ['casa', 'perro']);
  });

  test('read shows the folder path', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final folder = (await call('create_flashcard_folder',
        {'notebookId': nb, 'name': 'Buch 1'}))['id'];
    final id = await deck([], parent: folder as String);
    expect((await call('read_flashcard_deck', {'deckId': id}))['path'],
        'Spanisch / Buch 1');
  });

  test('edit skips duplicates, updates and deletes', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final id = await deck([
      {'front': 'a', 'back': '1'},
      {'front': 'b', 'back': '2'},
      {'front': 'c', 'back': '3'}
    ]);
    final cards = (await call('read_flashcard_deck', {'deckId': id}))['cards']
        as List;
    final r = await call('edit_flashcards', {
      'deckId': id,
      'add': [
        {'front': 'a', 'back': '1'},
        {'front': 'd', 'back': '4'},
        {'front': 'd', 'back': '4'}
      ],
      'update': [
        {'id': cards[1]['id'], 'back': 'zwei'}
      ],
      'delete': [cards[2]['id']]
    });
    expect(r, {
      'added': 1,
      'updated': 1,
      'deleted': 1,
      'skippedDuplicates': 2,
      'cardCount': 3
    });
    final now = (await call('read_flashcard_deck', {'deckId': id}))['cards']
        as List;
    expect(now.map((c) => '${c['front']}:${c['back']}'), ['a:1', 'b:zwei', 'd:4']);
  });

  test('an invalid card stores nothing and names the index', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final id = await deck([
      {'front': 'a', 'back': '1'}
    ]);
    await expectLater(
        access.call('edit_flashcards', {
          'deckId': id,
          'add': [
            {'front': 'ok', 'back': 'ok'},
            {'front': 'x', 'back': '  '}
          ]
        }),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('add[1]'))));
    await expectLater(
        access.call('edit_flashcards', {
          'deckId': id,
          'add': [
            {'front': 'new', 'back': 'new'}
          ],
          'delete': ['missing']
        }),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('delete[0]'))));
    await expectLater(
        access.call('create_flashcard_deck', {
          'notebookId': nb,
          'name': 'Neu',
          'cards': [
            {'front': 'x', 'back': 'y' * 2001}
          ]
        }),
        throwsA(isA<FormatException>()));
    expect(
        ((await call('read_flashcard_deck', {'deckId': id}))['cards'] as List)
            .length,
        1);
    final tree = await call('list_flashcards', {});
    expect(
        (((tree['notebooks'] as List).single as Map)['children'] as List)
            .length,
        1); // "Neu" was not left behind
  });

  test('write tools are marked as writing, read tools as read-only', () {
    final byName = {for (final t in LearningAccess.tools) t['name']: t};
    for (final n in ['list_flashcards', 'read_flashcard_deck']) {
      expect(byName[n]!['annotations']['readOnlyHint'], isTrue);
    }
    for (final n in [
      'create_flashcard_folder',
      'create_flashcard_deck',
      'edit_flashcards'
    ]) {
      expect(byName[n]!['annotations']['readOnlyHint'], isFalse);
    }
  });

  test('a notebook in the recycle bin is not offered', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final id = await deck([
      {'front': 'a', 'back': 'b'}
    ]);
    final other = (await repo.createNotebook('Zweites')).id;
    app.notebooks
        .firstWhere((n) => n.id == other)
        .deletedAt = DateTime.now().millisecondsSinceEpoch;
    final names = ((await call('list_flashcards', {}))['notebooks'] as List)
        .map((b) => b['name']);
    expect(names, ['Spanisch']);
    await expectLater(
        access.call('create_flashcard_deck', {'notebookId': other, 'name': 'X'}),
        throwsFormatException);
    app.notebooks.firstWhere((n) => n.id == nb).deletedAt = 1;
    await expectLater(
        access.call('read_flashcard_deck', {'deckId': id}), throwsFormatException);
  });
}
