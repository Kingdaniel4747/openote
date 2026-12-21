import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flow_selection.dart';
import 'package:openote/flashcards/learning.dart';

// Same data as Vokora's tests/flows.test.mjs: folder f > sub > deck d (8 cards).
final folders = [
  const FlowFolderRef('f', null),
  const FlowFolderRef('sub', 'f'),
  const FlowFolderRef('other', null),
];
final decks = [
  FlowDeckRef('d', 'sub', [
    for (var i = 0; i < 8; i++) FlashCard(id: 'c$i', front: 'q$i', back: 'a$i')
  ]),
  FlowDeckRef('e', 'other', [
    for (var i = 0; i < 3; i++) FlashCard(id: 'x$i', front: 'p$i', back: 'b$i')
  ]),
];

FlowSource src(FlowSourceKind k, String id, {String? deck}) =>
    FlowSource(kind: k, notebookId: 'nb', itemId: id, deckId: deck);

void main() {
  group('flowCandidates', () {
    test('a folder takes every deck below it, subfolders included', () {
      final pool = flowCandidates(folders, decks, [src(FlowSourceKind.folder, 'f')]);
      expect(pool.length, 8);
      expect(pool.first.id, 'd:c0');
      expect(pool.first.deckId, 'd');
      expect(pool.first.cardId, 'c0');
    });

    test('a deck takes all its cards; a card only itself', () {
      expect(flowCandidates(folders, decks, [src(FlowSourceKind.deck, 'e')]).length, 3);
      final one = flowCandidates(
          folders, decks, [src(FlowSourceKind.card, 'c0', deck: 'd')]);
      expect([for (final c in one) c.id], ['d:c0']);
    });

    test('overlapping sources never select a card twice', () {
      final pool = flowCandidates(folders, decks, [
        src(FlowSourceKind.folder, 'f'),
        src(FlowSourceKind.deck, 'd'),
        src(FlowSourceKind.card, 'c0', deck: 'd'),
      ]);
      expect(pool.length, 8);
      expect({for (final c in pool) c.id}.length, 8);
    });

    test('unknown sources give nothing; equal card ids in two decks stay apart', () {
      expect(flowCandidates(folders, decks, [src(FlowSourceKind.folder, 'gone')]),
          isEmpty);
      final twin = [
        ...decks,
        const FlowDeckRef('d2', null, [FlashCard(id: 'c0', front: 'z', back: 'z')]),
      ];
      final pool = flowCandidates(folders, twin, [
        src(FlowSourceKind.deck, 'd'),
        src(FlowSourceKind.deck, 'd2'),
      ]);
      expect(pool.where((c) => c.cardId == 'c0').map((c) => c.id),
          ['d:c0', 'd2:c0']);
    });
  });

  group('pickFlowCards', () {
    final pool = flowCandidates(folders, decks, [src(FlowSourceKind.folder, 'f')]);

    test('takes exactly count distinct cards', () {
      final r = pickFlowCards(pool, 4, const [], Random(1))!;
      expect(r.cards.length, 4);
      expect({for (final c in r.cards) c.id}.length, 4);
      expect(r.history, [for (final c in r.cards) c.id]);
    });

    test('too few cards: null, nothing invented', () {
      expect(pickFlowCards(pool, 9, const [], Random(1)), isNull);
      expect(pickFlowCards(const [], 1, const [], Random(1)), isNull);
    });

    test('memory prefers cards that were not chosen for longer', () {
      final first = pickFlowCards(pool, 4, const [], Random(2))!;
      final second = pickFlowCards(pool, 4, first.history, Random(3))!;
      final firstIds = {for (final c in first.cards) c.id};
      expect(second.cards.every((c) => !firstIds.contains(c.id)), isTrue);
      // third round: the first four were chosen longest ago
      final third = pickFlowCards(pool, 4, second.history, Random(4))!;
      expect({for (final c in third.cards) c.id}, firstIds);
    });

    test('memory keeps at most three selections and only cards still in the pool', () {
      var history = <String>[];
      for (var i = 0; i < 10; i++) {
        history = pickFlowCards(pool, 2, history, Random(i))!.history;
        expect(history.length, lessThanOrEqualTo(6));
      }
      final small = flowCandidates(folders, decks, [src(FlowSourceKind.deck, 'e')]);
      final r = pickFlowCards(small, 2, ['d:c0', 'e:x0', ...history], Random(5))!;
      expect(r.history.every((id) => id.startsWith('e:')), isTrue);
      expect(r.history.length, lessThanOrEqualTo(3));
    });
  });
}
