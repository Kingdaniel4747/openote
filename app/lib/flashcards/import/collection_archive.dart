// File exchange of Vokora: one card set as JSON, the whole collection as a
// ZIP with collection.json (format "vokora", version 1; hierarchy via
// id/parent, cards as id/front/back, no settings). Openote adds the notebooks
// as the top folders. Ports of the export in Vokora's server/app.mjs and the
// import in src/Settings.jsx.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../core/ids.dart';
import '../../model/models.dart';
import '../flashcard_store.dart';
import '../learning.dart';

const maxArchiveBytes = 8 * 1024 * 1024;

class ArchiveFolder {
  ArchiveFolder(this.id, this.name, this.parent);
  final String id, name;
  final String? parent;
}

class ArchiveDeck {
  ArchiveDeck(this.id, this.name, this.parent, this.cards);
  final String id, name;
  final String? parent;
  final List<FlashCard> cards;
}

class CollectionArchive {
  CollectionArchive(this.folders, this.decks);
  final List<ArchiveFolder> folders;
  final List<ArchiveDeck> decks;
}

/// One card set, readable again by the card import.
String exportDeckJson(FlashcardItem deck) => const JsonEncoder.withIndent('  ')
    .convert({
  'format': 'vokora',
  'version': 1,
  'name': deck.name,
  'cards': [
    for (final c in deck.cards) {'front': c.front, 'back': c.back}
  ],
});

/// All notebooks' folders and card sets; each notebook is a top folder.
Uint8List exportCollectionZip(
    FlashcardStore store, List<NotebookRef> notebooks) {
  final folders = <Map<String, Object?>>[];
  final decks = <Map<String, Object?>>[];
  for (final nb in notebooks) {
    folders.add({'id': nb.id, 'name': nb.title, 'parent': null});
    void walk(String? parentId) {
      for (final item in store.children(nb.id, parentId)) {
        final parent = parentId ?? nb.id;
        if (item.isFolder) {
          folders.add({'id': item.id, 'name': item.name, 'parent': parent});
          walk(item.id);
        } else {
          decks.add({
            'id': item.id,
            'name': item.name,
            'parent': parent,
            'cards': [
              for (final c in item.cards)
                {'id': c.id, 'front': c.front, 'back': c.back}
            ],
          });
        }
      }
    }

    walk(null);
  }
  final json = utf8.encode(const JsonEncoder.withIndent('  ').convert({
    'format': 'vokora',
    'version': 1,
    'folders': folders,
    'decks': decks,
  }));
  final archive = Archive()..addFile(ArchiveFile('collection.json', json.length, json));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

StudyException _unsupported() =>
    const StudyException('This collection format is not supported.');

String _name(Object? v) {
  if (v is! String || v.trim().isEmpty) throw _unsupported();
  final t = v.trim();
  return t.length > 120 ? t.substring(0, 120) : t;
}

/// Reads and checks a collection ZIP (Vokora or Openote), up to 8 MB.
CollectionArchive readCollectionZip(Uint8List bytes) {
  if (bytes.length > maxArchiveBytes) {
    throw const StudyException('This version imports ZIP files up to 8 MB.');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const StudyException('The ZIP file is damaged.');
  }
  final file = archive.findFile('collection.json');
  if (file == null || !file.isFile || file.size > maxArchiveBytes) {
    throw const StudyException(
        'This ZIP does not contain a supported Vokora collection.');
  }
  final Object? value;
  try {
    value = jsonDecode(utf8.decode(file.content as List<int>));
  } catch (_) {
    throw _unsupported();
  }
  if (value is! Map ||
      value['format'] != 'vokora' ||
      value['version'] != 1 ||
      value['folders'] is! List ||
      value['decks'] is! List) {
    throw _unsupported();
  }
  final folders = <ArchiveFolder>[];
  for (final f in value['folders'] as List) {
    if (f is! Map || f['id'] is! String) throw _unsupported();
    folders.add(ArchiveFolder(f['id'] as String, _name(f['name']),
        f['parent'] is String ? f['parent'] as String : null));
  }
  final byId = {for (final f in folders) f.id: f};
  if (byId.length != folders.length) throw _unsupported();
  // Every parent chain must end at the root; a loop would hide its folders.
  for (final f in folders) {
    final seen = <String>{f.id};
    var p = f.parent;
    while (p != null && byId.containsKey(p)) {
      if (!seen.add(p)) throw _unsupported();
      p = byId[p]!.parent;
    }
  }
  final decks = <ArchiveDeck>[];
  for (final d in value['decks'] as List) {
    if (d is! Map || d['cards'] is! List) throw _unsupported();
    final cards = <FlashCard>[];
    final list = d['cards'] as List;
    if (list.length > 5000) {
      throw const StudyException('A deck may contain at most 5,000 cards.');
    }
    for (var i = 0; i < list.length; i++) {
      final c = list[i];
      final front = c is Map && c['front'] is String ? (c['front'] as String).trim() : '';
      final back = c is Map && c['back'] is String ? (c['back'] as String).trim() : '';
      if (front.isEmpty || back.isEmpty) {
        throw StudyException(
            'Card {n}: front and back must both contain text.', {'n': i + 1});
      }
      if (front.length > 2000 || back.length > 2000) {
        throw StudyException(
            'Card {n}: a side may contain at most 2,000 characters.',
            {'n': i + 1});
      }
      cards.add(FlashCard(id: newId(), front: front, back: back));
    }
    decks.add(ArchiveDeck(
        (d['id'] is String ? d['id'] : newId()) as String,
        _name(d['name']),
        d['parent'] is String ? d['parent'] as String : null,
        cards));
  }
  return CollectionArchive(folders, decks);
}
