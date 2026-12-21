import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/store/repository.dart';

import '../support/sqlite.dart';

void main() {
  final haveSqlite = initSqliteForTests();
  late Directory tmp;
  late Repository repo;
  late FlashcardStore store;
  late String a, b;

  setUp(() async {
    if (!haveSqlite) return;
    tmp = Directory.systemTemp.createTempSync('onote_fc_');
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

  test('create and list: folders first, then sets, by name', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    store.createDeck(a, null, 'zeta');
    store.createFolder(a, null, 'Zoo');
    store.createDeck(a, null, 'Alpha set');
    store.createFolder(a, null, ' apple ');
    expect(store.children(a, null).map((i) => i.name),
        ['apple', 'Zoo', 'Alpha set', 'zeta']);
    expect(store.children(b, null), isEmpty);
  });

  test('names: trimmed, not empty, max 120, no duplicate of same kind', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    store.createFolder(a, null, 'X');
    expect(() => store.createFolder(a, null, ' X '),
        throwsA(isA<StudyException>()));
    expect(() => store.createFolder(a, null, '  '),
        throwsA(isA<StudyException>()));
    expect(() => store.createDeck(a, null, 'n' * 121),
        throwsA(isA<StudyException>()));
    // same name, other kind, is fine
    store.createDeck(a, null, 'X');
  });

  test('rename checks conflicts but allows keeping its own name', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final x = store.createDeck(a, null, 'X');
    store.createDeck(a, null, 'Y');
    expect(() => store.rename(x, 'Y'), throwsA(isA<StudyException>()));
    expect(store.rename(x, 'X ').name, 'X');
    expect(store.rename(x, 'Z').name, 'Z');
  });

  test('delete removes the item and everything below', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'F');
    final g = store.createFolder(a, f.id, 'G');
    store.createDeck(a, g.id, 'D');
    store.createDeck(a, null, 'Keep');
    store.delete(f);
    expect(store.children(a, null).map((i) => i.name), ['Keep']);
    expect(store.children(a, f.id), isEmpty);
    expect(store.get(a, g.id), isNull);
    // soft delete: rows stay
    final n = repo.containerFor(a).select(
        'SELECT COUNT(*) FROM flashcard_items WHERE deleted_at IS NOT NULL');
    expect(n.first.columnAt(0), 3);
  });

  test('move: into a folder, not into itself or a subfolder', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'F');
    final g = store.createFolder(a, f.id, 'G');
    final d = store.createDeck(a, null, 'D');
    expect(store.move(d, a, g.id).parentId, g.id);
    expect(() => store.move(f, a, f.id), throwsA(isA<StudyException>()));
    expect(() => store.move(f, a, g.id), throwsA(isA<StudyException>()));
    expect(store.move(g, a, null).parentId, isNull);
  });

  test('move: name conflict in target', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'F');
    store.createDeck(a, f.id, 'D');
    final d = store.createDeck(a, null, 'D');
    expect(() => store.move(d, a, f.id), throwsA(isA<StudyException>()));
  });

  test('move to another notebook keeps the whole content', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'F');
    final g = store.createFolder(a, f.id, 'G');
    final d = store.createDeck(a, g.id, 'D');
    repo.containerFor(a).execute(
        'UPDATE flashcard_items SET json=? WHERE id=?',
        ['{"cards":[{"id":"c1","front":"f","back":"b"}],"settings":{}}', d.id]);
    final moved = store.move(f, b, null);
    expect(moved.notebookId, b);
    expect(store.children(a, null), isEmpty);
    expect(store.children(b, null).single.id, f.id);
    final g2 = store.children(b, f.id).single;
    expect(g2.id, g.id);
    final d2 = store.children(b, g2.id).single;
    expect(d2.id, d.id);
    expect(d2.cards.single.front, 'f');
    expect(store.deckCount(moved), 1);
  });

  test('search over all notebooks, case-insensitive, any depth', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final f = store.createFolder(a, null, 'Französisch');
    store.createDeck(a, f.id, 'Lektion 1');
    store.createDeck(b, null, 'franz Reste');
    store.createDeck(b, null, 'Mathe');
    expect(store.search('FRANZ').map((i) => i.name).toSet(),
        {'Französisch', 'franz Reste'});
    expect(store.search('lektion'), hasLength(1));
    expect(store.search(' '), isEmpty);
  });

  test('table is created in a notebook that was made before it existed',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    repo.containerFor(a).execute('DROP TABLE flashcard_items');
    repo.dispose();
    repo = await Repository.openAt(tmp);
    store = FlashcardStore(repo);
    store.createDeck(a, null, 'Neu');
    expect(store.children(a, null).single.name, 'Neu');
  });
}
