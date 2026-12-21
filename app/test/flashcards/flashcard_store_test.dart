import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/core/ids.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/flashcards/study_source.dart';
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

  group('cards and settings of a deck', () {
    test('saveCards keeps order, trims and survives a reload', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = store.createDeck(a, null, 'D');
      final saved = store.saveCards(d, [
        FlashCard(id: newId(), front: ' la rue ', back: 'die Straße'),
        FlashCard(id: newId(), front: 'aller', back: 'gehen'),
      ]);
      expect(saved.cards.map((c) => c.front), ['la rue', 'aller']);
      final again = FlashcardStore(repo).get(a, d.id)!;
      expect(again.cards.map((c) => c.back), ['die Straße', 'gehen']);
      expect(again.cards.first.id, saved.cards.first.id);
    });

    test('saveCards refuses empty sides, long text, duplicate ids, folders', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = store.createDeck(a, null, 'D');
      FlashCard c(String id, String f, String b) =>
          FlashCard(id: id, front: f, back: b);
      expect(() => store.saveCards(d, [c('1', 'x', '  ')]),
          throwsA(isA<StudyException>()));
      expect(() => store.saveCards(d, [c('1', 'x' * 2001, 'y')]),
          throwsA(isA<StudyException>()));
      expect(() => store.saveCards(d, [c('1', 'x', 'y'), c('1', 'a', 'b')]),
          throwsA(isA<StudyException>()));
      expect(
          () => store.saveCards(d, [
                for (var i = 0; i < 5001; i++) c('$i', 'f', 'b')
              ]),
          throwsA(isA<StudyException>()));
      final f = store.createFolder(a, null, 'F');
      expect(() => store.saveCards(f, [c('1', 'x', 'y')]),
          throwsA(isA<StudyException>()));
      // nothing was written by the refused calls
      expect(store.get(a, d.id)!.cards, isEmpty);
    });

    test('saveDeckSettings stores only differences from the defaults', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = store.createDeck(a, null, 'D');
      store.saveCards(d, [const FlashCard(id: '1', front: 'f', back: 'b')]);
      const defaults = StudySettings(testCount: 30);
      var s = store.saveDeckSettings(
          d,
          const StudySettings(
              direction: StudyDirection.back, testCount: 30),
          defaults);
      expect(s.settings, {'direction': 'back'});
      expect(s.cards, hasLength(1)); // cards untouched
      expect(s.effectiveSettings(defaults).direction, StudyDirection.back);
      // follows a changed personal default as long as it is not overridden
      const other = StudySettings(testCount: 7);
      expect(s.effectiveSettings(other).testCount, 7);
      s = store.saveDeckSettings(s, other, other);
      expect(s.settings, isEmpty);
      expect(store.get(a, d.id)!.settings, isEmpty);
    });
  });

  group('study rounds', () {
    const defaults = StudySettings(testCount: 3);

    FlashcardItem deckWith(String nb, String? parent, String name, int n,
        {String prefix = 'w'}) {
      final d = store.createDeck(nb, parent, name);
      return store.saveCards(d, [
        for (var i = 0; i < n; i++)
          FlashCard(id: 'c$i', front: '$prefix-f$i', back: '$prefix-b$i')
      ]);
    }

    StudySource one(FlashcardItem i) => StudySource(
        [(id: i.id, folder: i.isFolder)],
        title: i.name, deckCount: 1);

    test('rounds do not show up as folders, decks, search hits or counts', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final f = store.createFolder(a, null, 'F');
      final d = deckWith(a, f.id, 'Deck', 5);
      final s1 = store.startSession(one(d), StudyMode.cards, defaults);
      store.saveSession(s1);
      store.saveSession(store.startSession(one(f), StudyMode.cards, defaults));
      expect(store.children(a, null).map((i) => i.name), ['F']);
      expect(store.children(a, f.id).map((i) => i.name), ['Deck']);
      expect(store.children(a, d.id), isEmpty);
      expect(store.folders(a).map((i) => i.name), ['F']);
      expect(store.search('Deck').map((i) => i.name), ['Deck']);
      expect(store.deckCount(f), 1);
      expect(store.get(a, store.sessions().first.id), isNull);
      expect(store.sessions(), hasLength(2));
    });

    test('card ids are prefixed with the deck, settings: own deck vs defaults',
        () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = deckWith(a, null, 'D', 5);
      store.saveDeckSettings(d,
          const StudySettings(direction: StudyDirection.back, testCount: 3), defaults);
      final s = store.startSession(one(d), StudyMode.cards, defaults);
      expect(s.cards.every((c) => c.id.startsWith('${d.id}:c')), isTrue);
      expect(s.settings.direction, StudyDirection.back);
      final multi = StudySource(
          [(id: d.id, folder: false), (id: deckWith(a, null, 'E', 4).id, folder: false)],
          deckCount: 2);
      expect(store.startSession(multi, StudyMode.cards, defaults)
              .settings.direction,
          StudyDirection.front);
      expect(store.startSession(multi, StudyMode.cards, defaults).cards, hasLength(9));
    });

    test('a folder studies everything below, a deck in both is counted once',
        () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final f = store.createFolder(a, null, 'F');
      final g = store.createFolder(a, f.id, 'G');
      final d1 = deckWith(a, f.id, 'D1', 3);
      deckWith(a, g.id, 'D2', 2);
      final src = StudySource([(id: f.id, folder: true), (id: d1.id, folder: false)]);
      expect(store.startSession(src, StudyMode.cards, defaults).cards, hasLength(5));
    });

    test('refusals: empty, too few for the test, too few answers, deleted', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final empty = store.createDeck(a, null, 'Leer');
      expect(() => store.startSession(one(empty), StudyMode.cards, defaults),
          throwsA(isA<StudyException>()));
      final three = deckWith(a, null, 'Drei', 3);
      expect(() => store.startSession(one(three), StudyMode.choice, defaults),
          throwsA(isA<StudyException>()));
      expect(() => store.startSession(one(three), StudyMode.test,
              const StudySettings(testCount: 9)),
          throwsA(isA<StudyException>()));
      final gone = deckWith(a, null, 'Weg', 5);
      final src = one(gone);
      store.delete(gone);
      expect(() => store.startSession(src, StudyMode.cards, defaults),
          throwsA(isA<StudyException>()));
    });

    test('one round per source and mode; saving again updates it', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = deckWith(a, null, 'D', 5);
      var s = store.startSession(one(d), StudyMode.cards, defaults);
      final saved = store.saveSession(s);
      expect(store.findSession(one(d), StudyMode.cards)!.id, saved.id);
      expect(store.findSession(one(d), StudyMode.write), isNull);
      s = rateCard(s, true);
      final again = store.saveSession(s, existing: saved);
      expect(again.id, saved.id);
      final reloaded =
          FlashcardStore(repo).findSession(one(d), StudyMode.cards)!;
      expect(reloaded.session.done, hasLength(1));
      expect(reloaded.session.queue, hasLength(4));
      expect(store.sessions(), hasLength(1));
      // another mode is another round, the first stays
      store.saveSession(store.startSession(one(d), StudyMode.write, defaults));
      expect(store.sessions(), hasLength(2));
      store.deleteSession(again);
      expect(store.findSession(one(d), StudyMode.cards), isNull);
      expect(store.sessions(), hasLength(1));
    });

    test('a round of one deck hangs below it: deleting the deck or its folder removes it',
        () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final f = store.createFolder(a, null, 'F');
      final d = deckWith(a, f.id, 'D', 5);
      final other = deckWith(a, null, 'Other', 5);
      store.saveSession(store.startSession(one(d), StudyMode.cards, defaults));
      store.saveSession(store.startSession(one(f), StudyMode.write, defaults));
      store.saveSession(store.startSession(one(other), StudyMode.cards, defaults));
      expect(store.sessions(), hasLength(3));
      store.delete(d);
      expect(store.sessions(), hasLength(2));
      store.delete(f);
      expect(store.sessions().map((s) => s.parentId), [other.id]);
    });

    test('several items: kept in the first one\'s notebook, found in any order',
        () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d1 = deckWith(a, null, 'D1', 3);
      final d2 = deckWith(b, null, 'D2', 3);
      final src = StudySource(
          [(id: d2.id, folder: false), (id: d1.id, folder: false)],
          deckCount: 2);
      final saved = store.saveSession(store.startSession(src, StudyMode.cards, defaults));
      expect(saved.notebookId, b);
      expect(saved.parentId, isNull);
      final swapped = StudySource(src.items.reversed.toList());
      expect(store.findSession(swapped, StudyMode.cards)!.id, saved.id);
      expect(store.sessions().single.session.cards, hasLength(6));
      expect(store.children(b, null).map((i) => i.name), ['D2']);
    });

    test('a damaged round is skipped, not fatal', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = deckWith(a, null, 'D', 5);
      store.saveSession(store.startSession(one(d), StudyMode.cards, defaults));
      repo.containerFor(a).execute(
          "UPDATE flashcard_items SET json='{broken' WHERE kind='session'");
      expect(store.sessions(), isEmpty);
    });
  });

  group('sync rows', () {
    test('syncRows lists every row with parsed json, deleted ones too', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final f = store.createFolder(a, null, 'F');
      final d = store.createDeck(a, f.id, 'D');
      final gone = store.createDeck(a, null, 'Gone');
      store.delete(gone);
      final rows = store.syncRows(a);
      expect(rows.keys, containsAll([f.id, d.id, gone.id]));
      expect(rows[d.id]!['kind'], 'deck');
      expect(rows[d.id]!['parentId'], f.id);
      expect(rows[d.id]!['json'], isA<Map>());
      expect(rows[d.id]!['deletedAt'], isNull);
      expect(rows[gone.id]!['deletedAt'], isNotNull);
      expect(store.syncRows(b), isEmpty);
    });

    test('applySyncedRow inserts, replaces and keeps tombstones', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final d = store.createDeck(a, null, 'D');
      final row = Map<String, dynamic>.of(store.syncRows(a)[d.id]!);
      row['name'] = 'Renamed';
      row['json'] = {
        'cards': [
          {'id': 'c1', 'front': 'Haus', 'back': 'house'}
        ],
        'settings': {}
      };
      row['updatedAt'] = 99;
      store.applySyncedRow(a, d.id, row);
      final got = store.get(a, d.id)!;
      expect((got.name, got.cards.single.front, got.updatedAt), ('Renamed', 'Haus', 99));

      store.applySyncedRow(b, 'new-id', {
        'kind': 'folder', 'parentId': null, 'name': 'Elsewhere',
        'json': <String, dynamic>{}, 'updatedAt': 5, 'deletedAt': null,
      });
      expect(store.get(b, 'new-id')!.name, 'Elsewhere');

      row['deletedAt'] = 120;
      store.applySyncedRow(a, d.id, row);
      expect(store.get(a, d.id), isNull);
      expect(store.syncRows(a)[d.id]!['deletedAt'], 120);
    });
  });
}
