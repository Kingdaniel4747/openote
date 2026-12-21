// Flashcard folders and card sets, stored in the notebook container's own
// table `flashcard_items` (see store/database.dart). Not part of `nodes`.
import 'dart:convert';

import 'package:sqlite3/common.dart';

import '../core/ids.dart';
import '../store/repository.dart';
import 'learning.dart';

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

  bool get isFolder => kind == FlashcardKind.folder;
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
    if (kind == FlashcardKind.deck) {
      final json = jsonDecode(r['json'] as String);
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
        updatedAt: r['updated_at'] as int);
  }

  List<FlashcardItem> _select(String nb, String where, [List<Object?> args = const []]) {
    final rows = _db(nb).select(
        'SELECT * FROM flashcard_items WHERE deleted_at IS NULL AND ($where)',
        args);
    final items = [for (final r in rows) _row(nb, r)];
    items.sort((a, b) {
      if (a.kind != b.kind) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return items;
  }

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
    if (name.isEmpty) throw const StudyException('Bitte einen Namen eingeben.');
    if (name.length > 120) {
      throw const StudyException('Der Name darf höchstens 120 Zeichen haben.');
    }
    return name;
  }

  void _checkFree(String nb, String? parentId, FlashcardKind kind,
      String name, String? exceptId) {
    final clash = children(nb, parentId).any(
        (c) => c.kind == kind && c.name == name && c.id != exceptId);
    if (clash) {
      throw StudyException('Im Zielordner gibt es bereits „$name“.');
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
      throw const StudyException('Das Element ist nicht mehr vorhanden.');
    }
    if (targetParentId != null) {
      final target = get(targetNotebookId, targetParentId);
      if (target == null || !target.isFolder) {
        throw const StudyException('Der Zielordner ist nicht mehr vorhanden.');
      }
      if (targetNotebookId == item.notebookId &&
          tree.any((r) => r['id'] == targetParentId)) {
        throw const StudyException(
            'Ein Ordner kann nicht in sich selbst oder einen Unterordner verschoben werden.');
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
