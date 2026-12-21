// Ported from Vokora's tests/import-text.test.mjs (+ JSON cases of
// shared/learning.js parseImport).
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/import/import_text.dart';
import 'package:openote/flashcards/learning.dart';

List<(String, String)> pairs(String text) =>
    [for (final c in parseImport(text)) (c.front, c.back)];

Matcher failsWith(Pattern p) => throwsA(
    isA<StudyException>().having((e) => e.toString(), 'message', contains(p)));

void main() {
  test('Quizlet export with tabs keeps commas inside a side', () {
    expect(pairs('la maison\tdas Haus, das Zuhause\nla rue\tdie Straße\n'),
        [('la maison', 'das Haus, das Zuhause'), ('la rue', 'die Straße')]);
  });

  test('comma and semicolon text, quoted fields and a header row', () {
    expect(
        pairs('Term,Definition\n"to run, to sprint",laufen\ncat,"Katze ""Mieze"""'),
        [('to run, to sprint', 'laufen'), ('cat', 'Katze "Mieze"')]);
    expect(pairs('Hund;dog\nKatze;cat'), [('Hund', 'dog'), ('Katze', 'cat')]);
    // Unquoted extra commas belong to the back side.
    expect(pairs('la maison,das Haus,das Zuhause'),
        [('la maison', 'das Haus, das Zuhause')]);
  });

  test('Anki plain text export: headers, HTML and the guid column', () {
    const text = '#separator:tab\n#html:true\n#guid column:1\n'
        'abc123\tla&nbsp;maison\tdas Haus<br>das Zuhause\n'
        'def456\t<b>le chat</b>\tdie Katze [sound:chat.mp3]\n';
    expect(pairs(text),
        [('la maison', 'das Haus\ndas Zuhause'), ('le chat', 'die Katze')]);
  });

  test('#separator: wins over the guess, named and literal', () {
    expect(pairs('#separator:Semicolon\na,b;c\n'), [('a,b', 'c')]);
    expect(pairs('#separator:|\na|b\n'), [('a', 'b')]);
  });

  test('text import refuses lines without a back side with the line number', () {
    expect(() => parseImport('Hund\tdog\nKatze\t'), failsWith('Line 2'));
    expect(() => parseImport('just one word per line\nanother'),
        failsWith('No separator found'));
    expect(() => parseImport('a\t"unclosed'), failsWith('quotation mark'));
    expect(() => parseImport('#separator:tab\nonly\nb\tc'), failsWith('Line 2'));
  });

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
    final many = List.generate(5001, (i) => 'a$i\tb$i').join('\n');
    expect(() => parseImport(many), failsWith('at most 5,000'));
    expect(() => parseImport('a\t${'x' * 2001}'), failsWith('Line 1'));
    expect(pairs('a\t${'x' * 2000}').length, 1);
  });

  test('stripHtml: breaks, entities, sound tags', () {
    expect(stripHtml('a<br/>b&amp;c&#65;&#x42;&nbsp;d [sound:x.mp3]'),
        'a\nb&cAB d');
    expect(stripHtml('<div>one</div><div>two</div>'), 'one\ntwo');
  });
}
