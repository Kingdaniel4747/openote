import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/flow_schedule.dart';
import 'package:openote/flashcards/flow_selection.dart';
import 'package:openote/flashcards/flow_store.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/flashcards/study_source.dart';
import 'package:openote/store/repository.dart';

import '../support/sqlite.dart';

void main() {
  final haveSqlite = initSqliteForTests();
  late Directory tmp;
  late Repository repo;
  late FlashcardStore store;
  late FlowStore flows;
  late String a, b;
  late FlashcardItem folder, deck, other;
  var now = DateTime(2026, 12, 7, 10).millisecondsSinceEpoch;

  FlowSource f(FlashcardItem i) => FlowSource(
      kind: i.isFolder ? FlowSourceKind.folder : FlowSourceKind.deck,
      notebookId: i.notebookId,
      itemId: i.id);

  StudyFlow make({int count = 4, List<FlowSource>? sources, FlowSchedule? schedule}) =>
      flows.create(
          name: 'Mix',
          count: count,
          sources: sources ?? [f(folder), f(deck)],
          schedule: schedule);

  setUp(() async {
    if (!haveSqlite) return;
    now = DateTime(2026, 12, 7, 10).millisecondsSinceEpoch;
    tmp = Directory.systemTemp.createTempSync('onote_flow_');
    repo = await Repository.openAt(tmp);
    a = (await repo.createNotebook('Alpha')).id;
    b = (await repo.createNotebook('Beta')).id;
    store = FlashcardStore(repo);
    flows = FlowStore(store, clock: () => now, random: Random(7));
    folder = store.createFolder(a, null, 'F');
    deck = store.createDeck(a, folder.id, 'D');
    store.saveCards(deck, [
      for (var i = 0; i < 8; i++)
        FlashCard(id: 'c$i', front: 'q$i', back: 'a$i')
    ]);
    other = store.createDeck(b, null, 'Other');
    store.saveCards(other, [
      for (var i = 0; i < 3; i++)
        FlashCard(id: 'x$i', front: 'p$i', back: 'b$i')
    ]);
  });
  tearDown(() {
    if (!haveSqlite) return;
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('create: overlapping sources give count distinct cards, stored as a copy',
      () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make();
    expect(flow.cards.length, 4);
    expect({for (final c in flow.cards) c.id}.length, 4);
    expect(flow.notebookId, a);
    expect(flow.cards.first.deckId, deck.id);
    expect(flows.list().single.id, flow.id);
    expect(flows.get(flow.id)!.name, 'Mix');
    final row = repo.containerFor(a).select(
        "SELECT kind, parent_id FROM flashcard_items WHERE id = ?", [flow.id]);
    expect([row.first['kind'], row.first['parent_id']], ['flow', null]);
  });

  test('a flow lives in the book of its first source and mixes books', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make(count: 5, sources: [f(other), f(deck)]);
    expect(flow.notebookId, b);
    expect(flow.cards.any((c) => c.deckId == other.id), isTrue);
    expect(flow.cards.any((c) => c.deckId == deck.id), isTrue);
  });

  test('a flow never shows up in lists or search', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make();
    expect(store.children(a, null).map((i) => i.id), [folder.id]);
    expect(store.folders(a).map((i) => i.id), [folder.id]);
    expect(store.get(a, flow.id), isNull);
    expect(store.findItem(flow.id), isNull);
    expect(store.search('Mix'), isEmpty);
    expect(store.all(a).any((i) => i.id == flow.id), isFalse);
  });

  test('validation: name, count, sources', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    expect(() => flows.create(name: ' ', count: 2, sources: [f(deck)]),
        throwsA(isA<StudyException>()));
    expect(() => flows.create(name: 'x', count: 0, sources: [f(deck)]),
        throwsA(isA<StudyException>()));
    expect(() => flows.create(name: 'x', count: 5001, sources: [f(deck)]),
        throwsA(isA<StudyException>()));
    expect(() => flows.create(name: 'x', count: 2, sources: const []),
        throwsA(isA<StudyException>()));
  });

  test('too few cards: nothing is created', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    expect(() => make(count: 9),
        throwsA(isA<StudyException>().having((e) => e.message, 'message',
            'Not enough cards in the sources.')));
    expect(flows.list(), isEmpty);
  });

  test('reshuffle: new cards, memory avoids the same selection, rounds removed',
      () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make();
    final session = flows.startSession(flow, StudyMode.cards, const StudySettings());
    store.saveSession(session);
    expect(store.sessions(), hasLength(1));
    final renewed = flows.renew(flow);
    final before = {for (final c in flow.cards) c.id};
    expect(renewed.cards.every((c) => !before.contains(c.id)), isTrue);
    expect(store.sessions(), isEmpty);
    expect(renewed.lastRun, now);
    // soft delete: the row stays for sync
    final n = repo.containerFor(a).select(
        'SELECT COUNT(*) FROM flashcard_items '
        "WHERE kind = 'session' AND deleted_at IS NOT NULL");
    expect(n.first.columnAt(0), 1);
  });

  test('the copy stays studyable when the original card or deck is gone', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make(count: 8, sources: [f(deck)]);
    final frozen = [for (final c in flow.cards) (c.id, c.front, c.back)];
    store.saveCards(deck, [const FlashCard(id: 'c0', front: 'changed', back: 'changed')]);
    store.delete(deck);
    final again = flows.get(flow.id)!;
    expect([for (final c in again.cards) (c.id, c.front, c.back)], frozen);
    final s = flows.startSession(again, StudyMode.write, const StudySettings());
    expect(s.cards.length, 8);
  });

  test('renew with too few cards keeps the setup, drops copy and rounds', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make(count: 4, sources: [f(deck)]);
    store.saveSession(flows.startSession(flow, StudyMode.cards, const StudySettings()));
    store.delete(deck);
    final r = flows.renew(flow);
    expect(r.cards, isEmpty);
    expect(r.error, 'Not enough cards in the sources.');
    expect(r.count, 4);
    expect(r.sources.length, 1);
    expect(store.sessions(), isEmpty);
    expect(() => flows.startSession(r, StudyMode.cards, const StudySettings()),
        throwsA(isA<StudyException>()));
  });

  test('update replaces config and selection; too few leaves the error', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make();
    final u = flows.update(flow,
        name: 'Neu', count: 2, sources: [f(other), f(deck)], schedule: null);
    expect(u.name, 'Neu');
    expect(u.cards.length, 2);
    expect(u.notebookId, flow.notebookId, reason: 'stays in its book');
    final bad = flows.update(u,
        name: 'Neu', count: 50, sources: [f(deck)], schedule: null);
    expect(bad.cards, isEmpty);
    expect(bad.error, isNotNull);
    expect(bad.count, 50);
  });

  test('flow rounds: saved below the flow, found by source, restartable', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make();
    final s = flows.startSession(flow, StudyMode.choice, const StudySettings());
    // 4 cards with 4 different answers is enough for multiple choice
    final saved = store.saveSession(s);
    expect(saved.parentId, flow.id);
    expect(saved.notebookId, a);
    expect(saved.source!.flowId, flow.id);
    final src = StudySource.flow(flow.id, title: flow.name);
    expect(store.findSession(src, StudyMode.choice)?.id, saved.id);
    expect(store.findSession(src, StudyMode.cards), isNull);
    expect(flows.roundsOf(flow).single.id, saved.id);
  });

  test('delete removes the flow and its rounds', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = make();
    store.saveSession(flows.startSession(flow, StudyMode.cards, const StudySettings()));
    flows.delete(flow);
    expect(flows.list(), isEmpty);
    expect(store.sessions(), isEmpty);
    expect(store.children(a, null), isNotEmpty, reason: 'originals stay');
  });

  group('renewDue', () {
    const daily = FlowSchedule(
        frequency: FlowFrequency.daily, time: '12:00', day: 1, timeZone: 'x');

    test('manual flows and flows not yet due are left alone', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final manual = make();
      final timed = make(schedule: daily);
      expect(timed.nextRun, isNotNull);
      expect(timed.nextRun, greaterThan(now));
      expect(manual.nextRun, isNull);
      expect(flows.renewDue(), 0);
      expect(flows.get(timed.id)!.lastRun, timed.lastRun);
    });

    test('a due flow renews once, rounds go, next date lies ahead', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final flow = make(schedule: daily);
      store.saveSession(flows.startSession(flow, StudyMode.cards, const StudySettings()));
      now = flow.nextRun! + 1000;
      expect(flows.renewDue(), 1);
      final r = flows.get(flow.id)!;
      expect(r.nextRun, greaterThan(now));
      expect(r.lastRun, now);
      expect(store.sessions(), isEmpty);
      expect(flows.renewDue(), 0);
    });

    test('after days offline exactly one renewal happens', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final flow = make(schedule: daily);
      final first = flow.nextRun!;
      now = first + 4 * 86400000; // missed four dates
      expect(flows.renewDue(), 1);
      final r = flows.get(flow.id)!;
      expect(r.nextRun, greaterThan(now));
      expect(r.nextRun! - now, lessThanOrEqualTo(25 * 3600000));
      expect(flows.renewDue(), 0);
    });

    test('after the sources vanished the due renewal leaves the error', () {
      if (!haveSqlite) return markTestSkipped('sqlite unavailable');
      final flow = make(count: 4, sources: [f(deck)], schedule: daily);
      store.delete(deck);
      now = flow.nextRun! + 1;
      expect(flows.renewDue(), 1);
      final r = flows.get(flow.id)!;
      expect(r.cards, isEmpty);
      expect(r.error, isNotNull);
      expect(r.nextRun, greaterThan(now));
    });
  });

  test('the settings overrides are kept with the flow', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final flow = flows.create(
        name: 'R',
        count: 2,
        sources: [f(deck)],
        settings: const StudySettings(direction: StudyDirection.back)
            .overridesTo(const StudySettings()));
    final s = flows.startSession(flow, StudyMode.cards, const StudySettings());
    expect(s.settings.direction, StudyDirection.back);
  });
}
