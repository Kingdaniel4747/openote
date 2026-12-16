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
