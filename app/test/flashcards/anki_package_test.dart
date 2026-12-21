// Ported from Vokora's tests/anki.test.mjs. Fixtures are built with the
// bundled sqlite3 and the archive package; the zstd path uses an injected
// decoder (the locked archive 4.0.9 has none).
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/import/anki_package.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/sqlite.dart';

/// A minimal Anki collection with invented notes. [legacy]: old schema with
/// the decks as JSON in `col`.
Uint8List collection(List<List<String>> notes, {required bool legacy}) {
  final dir = Directory.systemTemp.createTempSync('onote_anki_fixture_');
  final file = '${dir.path}/c.sqlite';
  final db = sqlite3.open(file);
  db.execute('CREATE TABLE notes (id INTEGER PRIMARY KEY, flds TEXT)');
  if (legacy) {
    db.execute('CREATE TABLE col (decks TEXT)');
    db.execute('INSERT INTO col VALUES (?)', [
      '{"1":{"name":"Default"},"2":{"name":"Französisch::Lektion 3"}}'
    ]);
  } else {
    db.execute('CREATE TABLE decks (name TEXT)');
    db.execute("INSERT INTO decks VALUES ('Spanisch')");
  }
  db.execute('BEGIN');
  for (var i = 0; i < notes.length; i++) {
    db.execute('INSERT INTO notes VALUES (?,?)', [i + 1, notes[i].join('\x1f')]);
  }
  db.execute('COMMIT');
  db.dispose();
  final bytes = File(file).readAsBytesSync();
  dir.deleteSync(recursive: true);
  return bytes;
}

Uint8List zip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((n, b) => a.addFile(ArchiveFile(n, b.length, b)));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

Matcher failsWith(Pattern p) => throwsA(
    isA<StudyException>().having((e) => e.toString(), 'message', contains(p)));

void main() {
  setUpAll(() => expect(initSqliteForTests(), isTrue));

  test('legacy .apkg: first two text fields, HTML removed, skips counted', () {
    final r = readAnkiPackage(zip({
      'collection.anki2': collection([
        ['la maison', 'das Haus<br>das Zuhause'],
        ['<img src="a.jpg">', ''],
        ['{{c1::Paris}} ist eine Stadt', 'Extra'],
        ['le chat', '<b>die Katze</b> [sound:c.mp3]'],
        ['x' * 2001, 'zu lang'],
      ], legacy: true),
      'media': [0x7b, 0x7d],
    }));
    expect([for (final c in r.cards) (c.front, c.back)],
        [('la maison', 'das Haus\ndas Zuhause'), ('le chat', 'die Katze')]);
    expect((r.cloze, r.noText, r.tooLong, r.skipped), (1, 1, 1, 3));
    expect(r.name, 'Lektion 3');
  });

  test('anki21 wins over the anki2 placeholder', () {
    final r = readAnkiPackage(zip({
      'collection.anki2': collection([
        ['Please update to the latest Anki version', 'x']
      ], legacy: true),
      'collection.anki21': collection([
        ['el perro', 'der Hund']
      ], legacy: false),
    }));
    expect([for (final c in r.cards) c.front], ['el perro']);
    expect(r.name, 'Spanisch');
  });

  test('new .apkg uses the zstd collection when a decoder is given', () {
    final bytes = zip({
      'collection.anki2': collection([
        ['Please update to the latest Anki version', 'x']
      ], legacy: true),
      'collection.anki21b': collection([
        ['el perro', 'der Hund']
      ], legacy: false),
    });
    final r = readAnkiPackage(bytes, zstd: (b) => b);
    expect([for (final c in r.cards) (c.front, c.back)], [('el perro', 'der Hund')]);
  });

  test('anki21b without a decoder: clear message, never the placeholder', () {
    final bytes = zip({
      'collection.anki2': collection([
        ['Please update to the latest Anki version', 'x']
      ], legacy: true),
      'collection.anki21b': [1, 2, 3],
    });
    expect(() => readAnkiPackage(bytes), failsWith('Support older Anki versions'));
  });

  test('broken files are refused with a clear message', () {
    expect(() => readAnkiPackage(Uint8List.fromList('not a zip'.codeUnits)),
        failsWith('not a valid Anki package'));
    expect(() => readAnkiPackage(zip({'other.txt': [120]})),
        failsWith('No collection'));
    expect(() => readAnkiPackage(zip({'collection.anki2': [1, 2, 3, 4]})),
        failsWith('damaged'));
  });

  test('no usable notes and more than 5,000 cards are refused', () {
    expect(
        () => readAnkiPackage(zip({
              'collection.anki2': collection([
                ['<img src="a.jpg">', '']
              ], legacy: true)
            })),
        failsWith('no notes with a text front and back'));
    final many = [for (var i = 0; i < 5001; i++) ['f$i', 'b$i']];
    expect(
        () => readAnkiPackage(
            zip({'collection.anki2': collection(many, legacy: true)})),
        failsWith('5,000'));
  });
}
