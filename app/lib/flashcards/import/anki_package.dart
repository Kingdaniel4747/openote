// Reads the text of an Anki package (.apkg) for the import preview. Port of
// Vokora's server/anki.mjs, but local: ZIP with `archive`, the collection is
// read with SQLite from a temp file. Only the first two non-empty fields of
// each note become a card; media is not imported.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../store/sqlite_backend.dart';
import '../learning.dart';
import 'import_text.dart';

const _maxCollection = 512 * 1024 * 1024;

class AnkiResult {
  AnkiResult(this.cards,
      {this.cloze = 0, this.noText = 0, this.tooLong = 0, this.name = ''});
  final List<ImportCard> cards;

  /// Cloze notes, notes without two text fields (only media), overlong notes.
  final int cloze, noText, tooLong;
  final String name;
  int get skipped => cloze + noText + tooLong;
}

/// Newer Anki writes a zstd-compressed collection.anki21b and keeps a
/// placeholder collection.anki2. [zstd] decodes it; without one only the
/// older collections can be read.
Uint8List _collectionBytes(Uint8List bytes, Uint8List Function(Uint8List)? zstd) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
    if (archive.isEmpty) throw const FormatException('empty');
  } catch (_) {
    throw const StudyException('The file is not a valid Anki package (.apkg).');
  }
  ArchiveFile? find(String n) {
    final f = archive.findFile(n);
    return f != null && f.isFile && f.size <= _maxCollection ? f : null;
  }

  Uint8List content(ArchiveFile f) => Uint8List.fromList(f.content as List<int>);
  final b = find('collection.anki21b');
  final legacy = find('collection.anki21') ?? find('collection.anki2');
  if (b == null && legacy == null) {
    throw const StudyException('No collection was found in the Anki package.');
  }
  if (b != null && zstd != null) {
    try {
      return zstd(content(b));
    } catch (_) {
      throw const StudyException(
          'The Anki collection in the package cannot be unpacked.');
    }
  }
  // collection.anki2 next to an anki21b is only a "please update" note.
  final real = b != null ? find('collection.anki21') : legacy;
  if (real == null) {
    throw const StudyException(
        'This Anki package uses the newer compressed format, which this version cannot read yet. In Anki, export again with “Support older Anki versions” ticked.');
  }
  return content(real);
}

String _deckName(dynamic db) {
  List<String> names;
  try {
    names = [
      for (final r in db.select('SELECT name FROM decks'))
        (r['name'] as String).replaceAll('\x1f', '::')
    ];
  } catch (_) {
    try {
      final json = db.select('SELECT decks FROM col').first['decks'] as String;
      names = [
        for (final d in (jsonDecode(json) as Map).values) d['name'] as String
      ];
    } catch (_) {
      return '';
    }
  }
  names = [for (final n in names) if (n != 'Default') n];
  return names.length == 1 ? names.first.split('::').last : '';
}

AnkiResult readAnkiPackage(Uint8List bytes,
    {Uint8List Function(Uint8List)? zstd}) {
  final data = _collectionBytes(bytes, zstd);
  final dir = Directory.systemTemp.createTempSync('openote_anki_');
  dynamic db;
  try {
    final file = '${dir.path}${Platform.pathSeparator}collection.sqlite';
    File(file).writeAsBytesSync(data);
    try {
      db = openSqliteFile(file, readOnly: true);
      db.select('SELECT 1 FROM notes LIMIT 1');
    } catch (_) {
      throw const StudyException(
          'The Anki collection in the package is damaged or has an unknown format.');
    }
    final cards = <ImportCard>[];
    var cloze = 0, noText = 0, tooLong = 0;
    for (final row in db.select('SELECT flds FROM notes ORDER BY id')) {
      final flds = '${row['flds']}';
      // Cloze notes have no separate answer side.
      if (RegExp(r'\{\{c\d+::').hasMatch(flds)) {
        cloze++;
        continue;
      }
      final fields =
          [for (final f in flds.split('\x1f')) stripHtml(f)].where((f) => f.isNotEmpty).toList();
      if (fields.length < 2) {
        noText++;
      } else if (fields[0].length > 2000 || fields[1].length > 2000) {
        tooLong++;
      } else {
        cards.add(ImportCard(fields[0], fields[1]));
      }
    }
    if (cards.isEmpty) {
      throw const StudyException(
          'The Anki package has no notes with a text front and back.');
    }
    if (cards.length > 5000) {
      throw StudyException(
          'The Anki package contains {n} cards. A deck holds at most 5,000.',
          {'n': cards.length});
    }
    return AnkiResult(cards,
        cloze: cloze, noText: noText, tooLong: tooLong, name: _deckName(db));
  } finally {
    try {
      db?.dispose();
    } catch (_) {}
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}
