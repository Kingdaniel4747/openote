// Flashcard folders, card sets and study rounds (kind 'session'), stored in
// the notebook container's own table `flashcard_items` (see
// store/database.dart). Not part of `nodes`. Rounds (kind 'session') and
// flows (kind 'flow', see flow_store.dart) never show up as items of the
// collection: every listing below leaves both out.
import 'dart:convert';

import 'dart:math';

import 'package:sqlite3/common.dart';

import '../core/ids.dart';
import '../store/repository.dart';
import 'import/collection_archive.dart';
import 'learning.dart';
import 'study_source.dart';

enum FlashcardKind { folder, deck }

class FlashcardItem {
  const FlashcardItem({
    required this.id,
    required this.notebookId,
    required this.kind,
    required this.parentId,
    required this.name,
    required this.cards,
    required this.updatedAt,
    this.settings = const {},
  });
  final String id;
  final String notebookId;
  final FlashcardKind kind;

  /// null = directly in the notebook.
  final String? parentId;
  final String name;

  /// Empty for folders.
  final List<FlashCard> cards;
  final int updatedAt;

  /// Only what differs from the personal defaults (see [StudySettings.overridesTo]).
  final Map<String, Object?> settings;

  bool get isFolder => kind == FlashcardKind.folder;

  /// The settings this deck is studied with.
  StudySettings effectiveSettings(StudySettings defaults) =>
      StudySettings.fromJson(settings, defaults);
}

/// A study round as stored: [session] holds the whole state (see
/// [StudySession.toJson]); [parentId] is the card set or folder it belongs to,
/// null for a round over several items.
class SavedSession {
  const SavedSession({
    required this.id,
    required this.notebookId,
    required this.parentId,
    required this.session,
    required this.updatedAt,
  });
  final String id;
  final String notebookId;
  final String? parentId;
  final StudySession session;
  final int updatedAt;

  StudySource? get source => StudySource.tryFromJson(session.source);
}

class FlashcardStore {
  FlashcardStore(this.repo);
  final Repository repo;

  CommonDatabase _db(String nb) => repo.containerFor(nb);
  static int _now() => DateTime.now().millisecondsSinceEpoch;

  FlashcardItem _row(String nb, Row r) {
    final kind =
        r['kind'] == 'folder' ? FlashcardKind.folder : FlashcardKind.deck;
    var cards = <FlashCard>[];
    var settings = <String, Object?>{};
    if (kind == FlashcardKind.deck) {
      final json = jsonDecode(r['json'] as String);
      if (json is Map && json['settings'] is Map) {
        settings = Map<String, Object?>.from(json['settings'] as Map);
      }
      cards = [
        for (final c in (json is Map ? json['cards'] as List? : null) ?? [])
          FlashCard(
              id: c['id'] as String,
              front: c['front'] as String,
              back: c['back'] as String)
      ];
    }
    return FlashcardItem(
        id: r['id'] as String,
        notebookId: nb,
        kind: kind,
        parentId: r['parent_id'] as String?,
        name: r['name'] as String,
        cards: cards,
        settings: settings,
        updatedAt: r['updated_at'] as int);
  }

  List<FlashcardItem> _select(String nb, String where, [List<Object?> args = const []]) {
    final rows = _db(nb).select(
        "SELECT * FROM flashcard_items WHERE deleted_at IS NULL "
        "AND kind NOT IN ('session','flow') AND ($where)",
        args);
    final items = [for (final r in rows) _row(nb, r)];
    items.sort((a, b) {
      if (a.kind != b.kind) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return items;
  }

  /// Every folder and card set of the notebook, any depth (no rounds, no flows).
  List<FlashcardItem> all(String notebookId) => _select(notebookId, '1');

  /// Folders first, then card sets, each by name (case-insensitive).
  List<FlashcardItem> children(String notebookId, String? parentId) =>
      parentId == null
          ? _select(notebookId, 'parent_id IS NULL')
          : _select(notebookId, 'parent_id = ?', [parentId]);

  FlashcardItem? get(String notebookId, String id) {
    final r = _select(notebookId, 'id = ?', [id]);
    return r.isEmpty ? null : r.first;
  }

  /// Every folder of the notebook (for move targets).
  List<FlashcardItem> folders(String notebookId) =>
      _select(notebookId, "kind = 'folder'");

  /// Folders from the notebook root down to [id]'s parent folder chain,
  /// including [id] itself when it is a folder.
  List<FlashcardItem> path(String notebookId, String? id) {
    final result = <FlashcardItem>[];
    final seen = <String>{};
    var cur = id;
    while (cur != null && seen.add(cur)) {
      final it = get(notebookId, cur);
      if (it == null) break;
      result.insert(0, it);
      cur = it.parentId;
    }
    return result;
  }

  /// Card sets anywhere below [folder].
  int deckCount(FlashcardItem folder) {
    final r = _db(folder.notebookId).select('''
      WITH RECURSIVE sub(id) AS (
        SELECT id FROM flashcard_items WHERE parent_id = ? AND deleted_at IS NULL
        UNION SELECT f.id FROM flashcard_items f JOIN sub ON f.parent_id = sub.id
          WHERE f.deleted_at IS NULL)
      SELECT COUNT(*) FROM flashcard_items
      WHERE id IN (SELECT id FROM sub) AND kind = 'deck' ''', [folder.id]);
    return r.first.columnAt(0) as int;
  }

  String _checkName(String raw) {
    final name = raw.trim();
    if (name.isEmpty) throw const StudyException('Please enter a name.');
    if (name.length > 120) {
      throw const StudyException('The name may have at most 120 characters.');
    }
    return name;
  }

  void _checkFree(String nb, String? parentId, FlashcardKind kind,
      String name, String? exceptId) {
    final clash = children(nb, parentId).any(
        (c) => c.kind == kind && c.name == name && c.id != exceptId);
    if (clash) {
      throw StudyException('“{name}” already exists in the target folder.', {'name': name});
    }
  }

  FlashcardItem _create(
      FlashcardKind kind, String nb, String? parentId, String rawName) {
    final name = _checkName(rawName);
    _checkFree(nb, parentId, kind, name, null);
    final id = newId();
    _db(nb).execute(
        'INSERT INTO flashcard_items(id,kind,parent_id,name,json,updated_at) '
        'VALUES(?,?,?,?,?,?)',
        [
          id,
          kind.name,
          parentId,
          name,
          kind == FlashcardKind.deck ? '{"cards":[],"settings":{}}' : '{}',
          _now()
        ]);
    return get(nb, id)!;
  }

  FlashcardItem createFolder(String nb, String? parentId, String name) =>
      _create(FlashcardKind.folder, nb, parentId, name);

  FlashcardItem createDeck(String nb, String? parentId, String name) =>
      _create(FlashcardKind.deck, nb, parentId, name);

  FlashcardItem rename(FlashcardItem item, String rawName) {
    final name = _checkName(rawName);
    _checkFree(item.notebookId, item.parentId, item.kind, name, item.id);
    _db(item.notebookId).execute(
        'UPDATE flashcard_items SET name=?, updated_at=? WHERE id=?',
        [name, _now(), item.id]);
    return get(item.notebookId, item.id)!;
  }

  /// [item] and everything below it (non-deleted), item first.
  List<Row> _subtree(CommonDatabase db, String id) => db.select('''
    WITH RECURSIVE sub(id) AS (
      SELECT ? UNION
      SELECT f.id FROM flashcard_items f JOIN sub ON f.parent_id = sub.id
        WHERE f.deleted_at IS NULL)
    SELECT * FROM flashcard_items WHERE id IN (SELECT id FROM sub)
      AND deleted_at IS NULL''', [id]);

  void _inTransaction(CommonDatabase db, void Function() body) {
    db.execute('BEGIN IMMEDIATE');
    try {
      body();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  FlashcardItem move(
      FlashcardItem item, String targetNotebookId, String? targetParentId) {
    final src = _db(item.notebookId);
    final dst = _db(targetNotebookId);
    final tree = _subtree(src, item.id);
    if (tree.isEmpty) {
      throw const StudyException('This item no longer exists.');
    }
    if (targetParentId != null) {
      final target = get(targetNotebookId, targetParentId);
      if (target == null || !target.isFolder) {
        throw const StudyException('The target folder no longer exists.');
      }
      if (targetNotebookId == item.notebookId &&
          tree.any((r) => r['id'] == targetParentId)) {
        throw const StudyException(
            'A folder cannot be moved into itself or one of its subfolders.');
      }
    }
    _checkFree(targetNotebookId, targetParentId, item.kind, item.name, item.id);
    final now = _now();
    if (targetNotebookId == item.notebookId) {
      src.execute(
          'UPDATE flashcard_items SET parent_id=?, updated_at=? WHERE id=?',
          [targetParentId, now, item.id]);
    } else {
      final ids = [for (final r in tree) r['id'] as String];
      _inTransaction(dst, () {
        for (final r in tree) {
          dst.execute(
              'INSERT OR REPLACE INTO flashcard_items'
              '(id,kind,parent_id,name,json,updated_at,deleted_at) '
              'VALUES(?,?,?,?,?,?,NULL)',
              [
                r['id'],
                r['kind'],
                r['id'] == item.id ? targetParentId : r['parent_id'],
                r['name'],
                r['json'],
                now
              ]);
        }
      });
      _inTransaction(src, () {
        src.execute(
            'UPDATE flashcard_items SET deleted_at=?, updated_at=? '
            'WHERE id IN (${ids.map((_) => '?').join(',')})',
            [now, now, ...ids]);
      });
    }
    return get(targetNotebookId, item.id)!;
  }

  /// Replaces all cards of [deck] (order kept). Refuses the whole list when a
  /// card is invalid, so nothing is half written.
  FlashcardItem saveCards(FlashcardItem deck, List<FlashCard> cards) {
    if (deck.isFolder) {
      throw const StudyException('Only a deck has cards.');
    }
    if (cards.length > 5000) {
      throw const StudyException('A deck may contain at most 5,000 cards.');
    }
    final ids = <String>{};
    final clean = <FlashCard>[];
    for (var i = 0; i < cards.length; i++) {
      final c = cards[i];
      final front = c.front.trim(), back = c.back.trim();
      if (front.isEmpty || back.isEmpty) {
        throw StudyException(
            'Card {n}: front and back must both contain text.', {'n': i + 1});
      }
      if (front.length > 2000 || back.length > 2000) {
        throw StudyException(
            'Card {n}: a side may contain at most 2,000 characters.',
            {'n': i + 1});
      }
      if (c.id.isEmpty || !ids.add(c.id)) {
        throw const StudyException('Invalid card ID.');
      }
      clean.add(FlashCard(id: c.id, front: front, back: back));
    }
    return _writeDeck(deck, cards: clean);
  }

  /// Adds a whole collection ZIP as a new top folder of [nb] (name [baseName],
  /// numbered when taken), in one transaction, with new IDs. Existing items
  /// stay. Parents that are not in the archive fall back to the new folder;
  /// equal names next to each other get " (2)", " (3)" …
  FlashcardItem importCollection(
      String nb, String baseName, CollectionArchive archive) {
    final taken = {
      for (final c in children(nb, null))
        if (c.isFolder) c.name
    };
    var rootName = baseName, n = 2;
    while (taken.contains(rootName)) {
      rootName = '$baseName ${n++}';
    }
    final rootId = newId();
    final ids = {for (final f in archive.folders) f.id: newId()};
    String parentOf(String? old) =>
        old == null ? rootId : (ids[old] ?? rootId);
    final used = <String, Set<String>>{};
    String unique(String parent, String kind, String name) {
      final set = used.putIfAbsent('$parent/$kind', () => {});
      var out = name, i = 2;
      while (!set.add(out)) {
        out = '$name (${i++})';
      }
      return out;
    }

    final now = _now();
    final db = _db(nb);
    const sql = 'INSERT INTO flashcard_items(id,kind,parent_id,name,json,updated_at) '
        'VALUES(?,?,?,?,?,?)';
    _inTransaction(db, () {
      db.execute(sql,
          [rootId, 'folder', null, rootName, '{}', now]);
      for (final f in archive.folders) {
        final parent = parentOf(f.parent);
        db.execute(sql, [
          ids[f.id], 'folder', parent, unique(parent, 'folder', f.name), '{}', now
        ]);
      }
      for (final d in archive.decks) {
        final parent = parentOf(d.parent);
        db.execute(sql, [
          newId(), 'deck', parent, unique(parent, 'deck', d.name),
          jsonEncode({
            'cards': [
              for (final c in d.cards) {'id': c.id, 'front': c.front, 'back': c.back}
            ],
            'settings': <String, Object?>{},
          }),
          now
        ]);
      }
    });
    return get(nb, rootId)!;
  }

  /// Stores [settings] as differences from the personal [defaults].
  FlashcardItem saveDeckSettings(
          FlashcardItem deck, StudySettings settings, StudySettings defaults) =>
      _writeDeck(deck, settings: settings.overridesTo(defaults));

  FlashcardItem _writeDeck(FlashcardItem deck,
      {List<FlashCard>? cards, Map<String, Object?>? settings}) {
    final current = get(deck.notebookId, deck.id);
    if (current == null || current.isFolder) {
      throw const StudyException('This item no longer exists.');
    }
    final cs = cards ?? current.cards;
    _db(deck.notebookId).execute(
        'UPDATE flashcard_items SET json=?, updated_at=? WHERE id=?', [
      jsonEncode({
        'cards': [
          for (final c in cs) {'id': c.id, 'front': c.front, 'back': c.back}
        ],
        'settings': settings ?? current.settings,
      }),
      _now(),
      deck.id
    ]);
    return get(deck.notebookId, deck.id)!;
  }

  void delete(FlashcardItem item) {
    final db = _db(item.notebookId);
    final ids = [for (final r in _subtree(db, item.id)) r['id'] as String];
    if (ids.isEmpty) return;
    final now = _now();
    _inTransaction(db, () {
      db.execute(
          'UPDATE flashcard_items SET deleted_at=?, updated_at=? '
          'WHERE id IN (${ids.map((_) => '?').join(',')})',
          [now, now, ...ids]);
    });
  }

  // ── Study rounds ──────────────────────────────────────────────────────

  /// The item with [id] in any notebook (ids are unique).
  FlashcardItem? findItem(String id) {
    for (final nb in repo.notebooks) {
      final it = get(nb.id, id);
      if (it != null) return it;
    }
    return null;
  }

  void _decksBelow(FlashcardItem folder, Map<String, FlashcardItem> out) {
    for (final c in children(folder.notebookId, folder.id)) {
      if (c.isFolder) {
        _decksBelow(c, out);
      } else {
        out.putIfAbsent(c.id, () => c);
      }
    }
  }

  /// The card sets a source stands for (folders resolved, each set once).
  List<FlashcardItem> decksOf(StudySource source) {
    final out = <String, FlashcardItem>{};
    for (final it in source.items) {
      final item = findItem(it.id);
      if (item == null) {
        throw const StudyException('A selected deck no longer exists.');
      }
      if (item.isFolder) {
        _decksBelow(item, out);
      } else {
        out.putIfAbsent(item.id, () => item);
      }
    }
    return out.values.toList();
  }

  /// A fresh round (not saved). One card set studies with its own settings,
  /// anything else with the personal [defaults]. Card ids become
  /// "deckId:cardId", so equal ids in two sets stay apart.
  StudySession startSession(
      StudySource source, StudyMode mode, StudySettings defaults,
      [Random? random]) {
    final decks = decksOf(source);
    final single = source.items.length == 1 && !source.items.first.folder;
    final settings = single ? decks.first.effectiveSettings(defaults) : defaults;
    final title = source.items.length == 1 ? findItem(source.items.first.id)!.name : null;
    return createSession(
      [
        for (final d in decks)
          for (final c in d.cards)
            FlashCard(id: '${d.id}:${c.id}', front: c.front, back: c.back)
      ],
      mode,
      settings,
      StudySource(source.items, title: title, deckCount: decks.length).toJson(),
      random,
    );
  }

  SavedSession? _session(String nb, Row r) {
    try {
      final session = StudySession.tryFromJson(jsonDecode(r['json'] as String));
      if (session == null) return null;
      return SavedSession(
          id: r['id'] as String,
          notebookId: nb,
          parentId: r['parent_id'] as String?,
          session: session,
          updatedAt: r['updated_at'] as int);
    } catch (_) {
      return null;
    }
  }

  /// All saved rounds of all notebooks, newest first. Damaged ones are left out.
  List<SavedSession> sessions() {
    final all = <SavedSession>[];
    for (final nb in repo.notebooks) {
      final rows = _db(nb.id).select(
          "SELECT * FROM flashcard_items WHERE kind = 'session' "
          'AND deleted_at IS NULL');
      for (final r in rows) {
        final s = _session(nb.id, r);
        if (s != null) all.add(s);
      }
    }
    all.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return all;
  }

  /// The round of [source] in [mode], if one was started.
  SavedSession? findSession(StudySource source, StudyMode mode) {
    for (final s in sessions()) {
      if (s.session.mode == mode && s.source?.key == source.key) return s;
    }
    return null;
  }

  /// Writes the round; a new one is kept in the notebook of its first item,
  /// below that item when it is the only one. Pass [existing] to update.
  SavedSession saveSession(StudySession session, {SavedSession? existing}) {
    final source = StudySource.tryFromJson(session.source);
    if (source == null || (source.items.isEmpty && source.flowId == null)) {
      throw const StudyException('This item no longer exists.');
    }
    final json = jsonEncode(session.toJson());
    if (existing != null) {
      _db(existing.notebookId).execute(
          'UPDATE flashcard_items SET json=?, updated_at=? WHERE id=?',
          [json, _now(), existing.id]);
      return _reload(existing.notebookId, existing.id);
    }
    final flowId = source.flowId;
    if (flowId != null) {
      // A flow round lives in the flow's notebook, below the flow.
      for (final nb in repo.notebooks) {
        final found = _db(nb.id).select(
            "SELECT 1 FROM flashcard_items WHERE id = ? AND kind = 'flow' "
            'AND deleted_at IS NULL',
            [flowId]);
        if (found.isEmpty) continue;
        final id = newId();
        _db(nb.id).execute(
            'INSERT INTO flashcard_items(id,kind,parent_id,name,json,updated_at) '
            "VALUES(?,'session',?,?,?,?)",
            [id, flowId, source.title ?? '', json, _now()]);
        return _reload(nb.id, id);
      }
      throw const StudyException('This item no longer exists.');
    }
    final first = findItem(source.items.first.id);
    if (first == null) {
      throw const StudyException('A selected deck no longer exists.');
    }
    final id = newId();
    _db(first.notebookId).execute(
        'INSERT INTO flashcard_items(id,kind,parent_id,name,json,updated_at) '
        "VALUES(?,'session',?,?,?,?)",
        [
          id,
          source.items.length == 1 ? first.id : null,
          source.title ?? '',
          json,
          _now()
        ]);
    return _reload(first.notebookId, id);
  }

  SavedSession _reload(String nb, String id) => _session(
      nb,
      _db(nb)
          .select('SELECT * FROM flashcard_items WHERE id = ?', [id]).first)!;

  /// Removes a round (a finished or ended one).
  void deleteSession(SavedSession s) {
    final now = _now();
    _db(s.notebookId).execute(
        'UPDATE flashcard_items SET deleted_at=?, updated_at=? WHERE id=?',
        [now, now, s.id]);
  }

  // ── Sync (lib/sync/) ──────────────────────────────────────────────────

  /// Every row of the notebook's `flashcard_items` (folders, sets, rounds,
  /// flows, and soft-deleted ones as tombstones), by id. Shape: `{kind,
  /// parentId, name, json (decoded), updatedAt, deletedAt}`.
  Map<String, Map<String, dynamic>> syncRows(String notebookId) => {
        for (final r in _db(notebookId).select('SELECT * FROM flashcard_items'))
          r['id'] as String: _syncMap(r)
      };

  /// One row as [syncRows] gives it, null when there is none.
  Map<String, dynamic>? syncRow(String notebookId, String id) {
    final r = _db(notebookId)
        .select('SELECT * FROM flashcard_items WHERE id = ?', [id]);
    return r.isEmpty ? null : _syncMap(r.first);
  }

  Map<String, dynamic> _syncMap(Row r) => {
        'kind': r['kind'],
        'parentId': r['parent_id'],
        'name': r['name'],
        'json': _decode(r['json'] as String),
        'updatedAt': r['updated_at'],
        'deletedAt': r['deleted_at'],
      };

  static Object? _decode(String json) {
    try {
      return jsonDecode(json);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// Writes a row as another device (or a merge) made it, timestamps kept.
  void applySyncedRow(String notebookId, String id, Map<String, dynamic> row) =>
      _db(notebookId).execute(
          'INSERT OR REPLACE INTO flashcard_items'
          '(id,kind,parent_id,name,json,updated_at,deleted_at) VALUES(?,?,?,?,?,?,?)',
          [
            id,
            row['kind'],
            row['parentId'],
            row['name'],
            jsonEncode(row['json'] ?? {}),
            row['updatedAt'],
            row['deletedAt'],
          ]);

  /// Name search over all notebooks not in the trash, like Vokora
  /// (case-insensitive substring; folders and card sets, any depth).
  List<FlashcardItem> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return [
      for (final nb in repo.notebooks)
        ..._select(nb.id, '1').where((i) => i.name.toLowerCase().contains(q))
    ];
  }
}
