import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/sync/sync_merge.dart';

String page(List<Map<String, dynamic>> blocks, {Map<String, dynamic>? props}) =>
    jsonEncode({
      'schema': 'onote-page/1',
      'pageId': 'p1',
      'page': props ?? {'background': 'grid'},
      'blocks': blocks,
    });

Map<String, dynamic> block(String id, String text, int at) =>
    {'id': id, 'type': 'text', 'updatedAt': at, 'content': {'text': text}};

List<String> texts(String json) => [
      for (final b in (jsonDecode(json) as Map)['blocks'] as List)
        (b['content'] as Map)['text'] as String
    ];

void main() {
  flashcardTests();
  test('edits to different blocks on two devices are both kept', () {
    final base = page([block('a', 'A', 1), block('b', 'B', 1)]);
    final local = page([block('a', 'A local', 5), block('b', 'B', 1)]);
    final remote = page([block('a', 'A', 1), block('b', 'B remote', 6)]);
    expect(texts(mergePageJson(base, local, remote)), ['A local', 'B remote']);
  });

  test('a block deleted on one device stays deleted', () {
    final base = page([block('a', 'A', 1), block('b', 'B', 1)]);
    final local = page([block('a', 'A', 1)]);
    final remote = page([block('a', 'A', 1), block('b', 'B', 1)]);
    expect(texts(mergePageJson(base, local, remote)), ['A']);
    expect(texts(mergePageJson(base, remote, local)), ['A']);
  });

  test('an edit beats a deletion', () {
    final base = page([block('a', 'A', 1)]);
    final local = page([]);
    final remote = page([block('a', 'A edited', 4)]);
    expect(texts(mergePageJson(base, local, remote)), ['A edited']);
  });

  test('same block edited on both devices: newer stays, older kept as a copy', () {
    final base = page([block('a', 'A', 1)]);
    final local = page([block('a', 'local', 7)]);
    final remote = page([block('a', 'remote', 9)]);
    final one = mergePageJson(base, local, remote);
    expect(texts(one), ['remote', 'local']);
    // Both devices arrive at the same result, so the copy is not doubled.
    expect(mergePageJson(base, remote, local), one);
    expect(mergePageJson(base, one, one), one);
  });

  test('a block only moved on one device and edited on the other gets no copy', () {
    Map<String, dynamic> at(String text, int x, int time) => {...block('a', text, time), 'x': x};
    final base = page([at('A', 0, 1)]);
    final local = page([at('A', 50, 5)]);
    final remote = page([at('A edited', 0, 6)]);
    expect(texts(mergePageJson(base, local, remote)), ['A edited']);
  });

  test('without a base nothing is deleted', () {
    final local = page([block('a', 'A', 1)]);
    final remote = page([block('b', 'B', 1)]);
    expect(texts(mergePageJson(null, local, remote)), ['A', 'B']);
  });

  test('page settings changed on one side are taken', () {
    final base = page([], props: {'background': 'grid'});
    final local = page([], props: {'background': 'grid'});
    final remote = page([], props: {'background': 'lines'});
    final merged = jsonDecode(mergePageJson(base, local, remote)) as Map;
    expect(merged['page'], {'background': 'lines'});
  });

  test('unknown fields survive a merge', () {
    final local = jsonEncode({
      'schema': 'onote-page/1',
      'pageId': 'p1',
      'future': 42,
      'page': {},
      'blocks': [
        {'id': 'a', 'updatedAt': 1, 'mystery': [1, 2]}
      ],
    });
    final merged = jsonDecode(mergePageJson(null, local, local)) as Map;
    expect(merged['future'], 42);
    expect((merged['blocks'] as List).single['mystery'], [1, 2]);
  });

  test('node rows: newer updated_at wins', () {
    final a = jsonEncode({'id': 'n', 'title': 'Old', 'updated_at': 1});
    final b = jsonEncode({'id': 'n', 'title': 'New', 'updated_at': 2});
    expect(jsonDecode(mergeNodeJson(a, b))['title'], 'New');
    expect(jsonDecode(mergeNodeJson(b, a))['title'], 'New');
  });
}

// ── Flashcards (mergeFlashcardJson) ───────────────────────────────────

Map<String, dynamic> card(String id, String front, [String back = '']) =>
    {'id': id, 'front': front, 'back': back};

String deck(List<Map<String, dynamic>> cards,
        {String name = 'Lektion 8',
        String? parent,
        Map<String, dynamic> settings = const {},
        int at = 1,
        int? deleted}) =>
    canonicalJson({
      'kind': 'deck',
      'parentId': parent,
      'name': name,
      'json': {'cards': cards, 'settings': settings},
      'updatedAt': at,
      'deletedAt': deleted,
    });

String item(String kind, Map<String, dynamic> json,
        {String name = 'x', int at = 1, int? deleted}) =>
    canonicalJson({
      'kind': kind,
      'parentId': null,
      'name': name,
      'json': json,
      'updatedAt': at,
      'deletedAt': deleted,
    });

Map<String, dynamic> parsed(String s) => jsonDecode(s) as Map<String, dynamic>;
List<String> fronts(String s) => [
      for (final c in (parsed(s)['json'] as Map)['cards'] as List)
        c['front'] as String
    ];

void flashcardTests() {
  group('mergeFlashcardJson', () {
    test('new cards of both sides are kept, with and without a base', () {
      final base = deck([card('a', 'A')]);
      final l = deck([card('a', 'A'), card('b', 'B')], at: 5);
      final r = deck([card('a', 'A'), card('c', 'C')], at: 6);
      expect(fronts(mergeFlashcardJson(base, l, r)), ['A', 'B', 'C']);
      expect(fronts(mergeFlashcardJson(null, l, r)), ['A', 'B', 'C']);
    });

    test('a card deleted on one side stays deleted only with a base', () {
      final base = deck([card('a', 'A'), card('b', 'B')]);
      final l = deck([card('a', 'A')], at: 5);
      final r = deck([card('a', 'A'), card('b', 'B')], at: 2);
      expect(fronts(mergeFlashcardJson(base, l, r)), ['A']);
      expect(fronts(mergeFlashcardJson(base, r, l)), ['A']);
      expect(fronts(mergeFlashcardJson(null, l, r)), ['A', 'B']);
    });

    test('editing a card beats deleting it', () {
      final base = deck([card('a', 'A'), card('b', 'B')]);
      final l = deck([card('a', 'A')], at: 5);
      final r = deck([card('a', 'A'), card('b', 'B edited')], at: 6);
      expect(fronts(mergeFlashcardJson(base, l, r)), ['A', 'B edited']);
    });

    test('edits of different cards are both taken', () {
      final base = deck([card('a', 'A'), card('b', 'B')]);
      final l = deck([card('a', 'A1'), card('b', 'B')], at: 5);
      final r = deck([card('a', 'A'), card('b', 'B2')], at: 6);
      expect(fronts(mergeFlashcardJson(base, l, r)), ['A1', 'B2']);
    });

    test('the same card changed differently: newer stays, the other is a copy right behind', () {
      final base = deck([card('a', 'A'), card('b', 'B')]);
      final l = deck([card('a', 'mine'), card('b', 'B')], at: 5);
      final r = deck([card('a', 'theirs'), card('b', 'B')], at: 9);
      final merged = mergeFlashcardJson(base, l, r);
      expect(fronts(merged), ['theirs', 'mine', 'B']);
      final cards = (parsed(merged)['json'] as Map)['cards'] as List;
      expect(cards[1]['id'], isNot('a'));
      // The same on the other device.
      expect(mergeFlashcardJson(base, r, l), merged);
      // Without a base the clash is the same.
      expect(fronts(mergeFlashcardJson(null, l, r)), ['theirs', 'mine', 'B']);
    });

    test('equal changes make no copy', () {
      final base = deck([card('a', 'A')]);
      final l = deck([card('a', 'same')], at: 5);
      final r = deck([card('a', 'same')], at: 6);
      expect(fronts(mergeFlashcardJson(base, l, r)), ['same']);
    });

    test('name, parent and settings merge per field, the newer wins a clash', () {
      final base = deck([], name: 'N', parent: 'f1', settings: {'testCount': 10});
      final l = deck([], name: 'N local', parent: 'f1', settings: {'testCount': 10}, at: 5);
      final r = deck([], name: 'N', parent: 'f2', settings: {'testCount': 30}, at: 6);
      final m = parsed(mergeFlashcardJson(base, l, r));
      expect(m['name'], 'N local');
      expect(m['parentId'], 'f2');
      expect((m['json'] as Map)['settings'], {'testCount': 30});
      final both = parsed(mergeFlashcardJson(
          base, deck([], name: 'L', parent: 'f1', settings: {'testCount': 10}, at: 5),
          deck([], name: 'R', parent: 'f1', settings: {'testCount': 10}, at: 6)));
      expect(both['name'], 'R');
    });

    test('updatedAt of the result is the larger one', () {
      final m = parsed(mergeFlashcardJson(null, deck([], at: 4), deck([], at: 9)));
      expect(m['updatedAt'], 9);
    });

    test('deleted on one side, changed on the other since the base: not deleted', () {
      final base = deck([card('a', 'A')]);
      final gone = deck([card('a', 'A')], at: 5, deleted: 5);
      final edited = deck([card('a', 'A2')], at: 4);
      final m = parsed(mergeFlashcardJson(base, gone, edited));
      expect(m['deletedAt'], isNull);
      expect(fronts(jsonEncode(m)), ['A2']);
      expect(parsed(mergeFlashcardJson(base, edited, gone))['deletedAt'], isNull);
    });

    test('deleted on one side and untouched on the other: deleted', () {
      final base = deck([card('a', 'A')]);
      final gone = deck([card('a', 'A')], at: 5, deleted: 5);
      final same = deck([card('a', 'A')], at: 1);
      expect(parsed(mergeFlashcardJson(base, gone, same))['deletedAt'], 5);
      expect(parsed(mergeFlashcardJson(base, same, gone))['deletedAt'], 5);
    });

    test('without a base nothing is deleted when one side is alive', () {
      final gone = deck([card('a', 'A')], at: 5, deleted: 5);
      final same = deck([card('a', 'A')], at: 1);
      expect(parsed(mergeFlashcardJson(null, gone, same))['deletedAt'], isNull);
      expect(parsed(mergeFlashcardJson(null, gone, gone))['deletedAt'], 5);
    });

    test('a folder only merges its fields', () {
      final base = item('folder', {}, name: 'F');
      final l = item('folder', {}, name: 'F1', at: 5);
      final r = item('folder', {}, name: 'F', at: 6, deleted: 6);
      final m = parsed(mergeFlashcardJson(base, l, r));
      expect(m['name'], 'F1');
      expect(m['deletedAt'], isNull);
    });

    test('rounds and flows: the newer whole item wins, no copies', () {
      for (final kind in ['session', 'flow']) {
        final l = item(kind, {'step': 1}, at: 5);
        final r = item(kind, {'step': 2}, at: 9);
        for (final base in [null, item(kind, {'step': 0})]) {
          final m = parsed(mergeFlashcardJson(base, l, r));
          expect((m['json'] as Map)['step'], 2);
          expect(m['updatedAt'], 9);
          expect(parsed(mergeFlashcardJson(base, r, l)), m);
        }
      }
    });

    test('a delete beats a round only when it is newer', () {
      final live = item('session', {'step': 3}, at: 5);
      final newerDelete = item('session', {'step': 1}, at: 8, deleted: 8);
      final olderDelete = item('session', {'step': 1}, at: 3, deleted: 3);
      expect(parsed(mergeFlashcardJson(null, live, newerDelete))['deletedAt'], 8);
      expect(parsed(mergeFlashcardJson(null, live, olderDelete))['deletedAt'], isNull);
    });

    test('two flow renewals on two devices: the newer one wins', () {
      final base = item('flow', {'renewedAt': 1, 'cards': ['a']});
      final l = item('flow', {'renewedAt': 5, 'cards': ['b']}, at: 5);
      final r = item('flow', {'renewedAt': 7, 'cards': ['c']}, at: 7);
      final m = parsed(mergeFlashcardJson(base, l, r));
      expect((m['json'] as Map)['cards'], ['c']);
    });
  });
}
