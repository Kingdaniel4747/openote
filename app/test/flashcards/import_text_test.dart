// JSON import (parseImport); other formats are converted by an AI.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/import/import_text.dart';
import 'package:openote/flashcards/learning.dart';

List<(String, String)> pairs(String text) =>
    [for (final c in parseImport(text)) (c.front, c.back)];

Matcher failsWith(Pattern p) => throwsA(
    isA<StudyException>().having((e) => e.toString(), 'message', contains(p)));

void main() {
  test('JSON cards, with and without a Markdown code fence', () {
    const json = '{"cards":[{"front":"la rue","back":"die Straße"},'
        '{"front":" aller ","back":"gehen,\\nlaufen"}]}';
    final expected = [('la rue', 'die Straße'), ('aller', 'gehen,\nlaufen')];
    expect(pairs(json), expected);
    expect(pairs('```json\n$json\n```'), expected);
    expect(pairs('```\n$json\n```\n'), expected);
  });

  test('broken JSON and missing fields are reported, nothing is dropped', () {
    expect(() => parseImport('{"cards": ['), failsWith('not valid JSON'));
    expect(() => parseImport('{"cards": []}'), failsWith('“cards” list'));
    expect(() => parseImport('[1,2]'), failsWith('“cards” list'));
    expect(() => parseImport('{"cards":[{"front":"a","back":"b"},{"front":"c"}]}'),
        failsWith('Card 2: front and back'));
    expect(() => parseImport('{"cards":[{"front":1,"back":"b"}]}'),
        failsWith('Card 1'));
  });

  test('limits: empty, too many cards, too long a side', () {
    expect(() => parseImport('  \n '), failsWith('At least one card'));
    String json(int n, String back) => jsonEncode({
          'cards': [for (var i = 0; i < n; i++) {'front': 'a$i', 'back': back}]
        });
    expect(() => parseImport(json(5001, 'b')), failsWith('at most 5,000'));
    expect(() => parseImport(json(1, 'x' * 2001)), failsWith('Card 1'));
    expect(pairs(json(1, 'x' * 2000)).length, 1);
  });

  test('text that is not JSON is refused', () {
    expect(() => parseImport('la rue\tdie Straße'), failsWith('not valid JSON'));
  });
}
