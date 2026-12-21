import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/import/collection_archive.dart';
import 'package:openote/flashcards/import/import_text.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/store/repository.dart';

import '../support/sqlite.dart';

Uint8List zip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((n, b) => a.addFile(ArchiveFile(n, b.length, b)));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

Uint8List collectionZip(Object json) =>
    zip({'collection.json': utf8.encode(jsonEncode(json))});

Matcher failsWith(Pattern p) => throwsA(
    isA<StudyException>().having((e) => e.toString(), 'message', contains(p)));

void main() {
  final haveSqlite = initSqliteForTests();
  late Directory tmp;
  late Repository repo;
  late FlashcardStore store;
  late String a, b;

  setUp(() async {
    if (!haveSqlite) return;
    tmp = Directory.systemTemp.createTempSync('onote_fc_arch_');
    repo = await Repository.openAt(tmp);
    a = (await repo.createNotebook('Alpha')).id;
    b = (await repo.createNotebook('Beta')).id;
    store = FlashcardStore(repo);
  });
  tearDown(() {
    if (!haveSqlite) return;
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  FlashcardItem deck(String nb, String? parent, String name,
      List<(String, String)> cards) {
    final d = store.createDeck(nb, parent, name);
    return store.saveCards(d, [
      for (final (i, c) in cards.indexed)
        FlashCard(id: 'c$name$i', front: c.$1, back: c.$2)
    ]);
  }

  test('deck export is JSON with format/version/name/cards the import reads', () {
    final d = deck(a, null, 'Lektion 8', [('la rue', 'die Straße'), ('a', 'b')]);
    final json = exportDeckJson(d);
    final map = jsonDecode(json) as Map;
    expect(map['format'], 'openote-flashcards');
    expect(map['version'], 1);
    expect(map['name'], 'Lektion 8');
    expect((map['cards'] as List).first, {'front': 'la rue', 'back': 'die Straße'});
    expect([for (final c in parseImport(json)) (c.front, c.back)],
        [('la rue', 'die Straße'), ('a', 'b')]);
  });

  test('collection export: notebooks are top folders, hierarchy by id/parent', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'Französisch');
    deck(a, f.id, 'Lektion 1', [('x', 'y')]);
    deck(b, null, 'Lose', [('p', 'q')]);
    final bytes = exportCollectionZip(store, repo.notebooks);
    final files = ZipDecoder().decodeBytes(bytes);
    expect(files.length, 1);
    final json = jsonDecode(utf8.decode(files.findFile('collection.json')!.content as List<int>)) as Map;
    expect(json['format'], 'openote-flashcards');
    expect(json['version'], 1);
    expect(json.containsKey('settings'), isFalse);
    final folders = (json['folders'] as List).cast<Map>();
    final decks = (json['decks'] as List).cast<Map>();
    final top = folders.where((x) => x['parent'] == null).map((x) => x['name']);
    expect(top, containsAll(['Alpha', 'Beta']));
    final fr = folders.firstWhere((x) => x['name'] == 'Französisch');
    expect(fr['parent'], a);
    final l1 = decks.firstWhere((x) => x['name'] == 'Lektion 1');
    expect(l1['parent'], f.id);
    expect(l1.containsKey('settings'), isFalse);
    expect((l1['cards'] as List).single, {'id': 'cLektion 10', 'front': 'x', 'back': 'y'});
    expect(decks.firstWhere((x) => x['name'] == 'Lose')['parent'], b);
  });

  test('round trip: import into another notebook under “Imported collection”', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'Französisch');
    deck(a, f.id, 'Lektion 1', [('x', 'y')]);
    final archive =
        readCollectionZip(exportCollectionZip(store, repo.notebooks));
    final root = store.importCollection(b, 'Imported collection', archive);
    expect(root.name, 'Imported collection');
    expect(root.parentId, isNull);
    final alpha = store.children(b, root.id).firstWhere((i) => i.name == 'Alpha');
    final fr = store.children(b, alpha.id).single;
    expect(fr.name, 'Französisch');
    final l1 = store.children(b, fr.id).single;
    expect(l1.cards.single.front, 'x');
    // New IDs, existing content untouched.
    expect(l1.id, isNot(f.id));
    expect(l1.cards.single.id, isNot('cLektion 10'));
    expect(store.children(a, f.id).single.name, 'Lektion 1');
    // A second import gets its own root name.
    final second = store.importCollection(b, 'Imported collection', archive);
    expect(second.name, 'Imported collection 2');
  });

  test('refusals: wrong format, missing file, size limits, bad cards', () {
    expect(() => readCollectionZip(zip({'x.txt': [1]})),
        failsWith('does not contain a supported'));
    expect(() => readCollectionZip(collectionZip({'format': 'other', 'version': 1, 'folders': [], 'decks': []})),
        failsWith('format is not supported'));
    expect(() => readCollectionZip(Uint8List(8 * 1024 * 1024 + 1)),
        failsWith('8 MB'));
    expect(
        () => readCollectionZip(collectionZip({
              'format': 'openote-flashcards', 'version': 1, 'folders': [],
              'decks': [
                {'id': 'd', 'name': 'D', 'parent': null, 'cards': [{'id': 'c', 'front': 'a', 'back': ''}]}
              ]
            })),
        failsWith('Card 1'));
    // Cycle in folders.
    expect(
        () => readCollectionZip(collectionZip({
              'format': 'openote-flashcards', 'version': 1, 'decks': [],
              'folders': [
                {'id': '1', 'name': 'A', 'parent': '2'},
                {'id': '2', 'name': 'B', 'parent': '1'},
              ]
            })),
        failsWith('format is not supported'));
  });

  test('Collection ZIP: unknown parent lands in the root, duplicate names get a suffix', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final archive = readCollectionZip(collectionZip({
      'format': 'openote-flashcards', 'version': 1, 'username': 'x',
      'folders': [
        {'id': 'f1', 'name': 'Same', 'parent': null},
        {'id': 'f2', 'name': 'Same', 'parent': null},
      ],
      'decks': [
        {'id': 'd1', 'name': 'Orphan', 'parent': 'gone',
         'settings': {'direction': 'back'},
         'cards': [{'id': 'c1', 'front': 'a', 'back': 'b'}]},
      ]
    }));
    final root = store.importCollection(a, 'Imported collection', archive);
    final names = store.children(a, root.id).map((i) => i.name).toList();
    expect(names, containsAll(['Same', 'Same (2)', 'Orphan']));
    expect(store.children(a, root.id).firstWhere((i) => i.name == 'Orphan').settings, isEmpty);
  });
}
