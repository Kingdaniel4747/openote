// MCP tools for the flashcard collection (list, read, create folder/deck,
// edit cards). Called by LearningAccess, which owns the access boundary:
// only notebooks that are not in the recycle bin are offered. Flashcards have
// no passcode of their own (protection exists for pages, sections and groups
// only), so there is no further check here. Writes are all-or-nothing: every
// input is validated before the first thing is stored.
import '../core/ids.dart';
import '../flashcards/flashcard_store.dart';
import '../flashcards/import/import_text.dart';
import '../flashcards/learning.dart';
import '../model/models.dart';
import '../state/app_state.dart';

class FlashcardTools {
  FlashcardTools(this.root, this.books);
  final AppState root;
  final Iterable<NotebookRef> Function() books;

  FlashcardStore get _store => root.flashcards;

  static const names = {
    'list_flashcards',
    'read_flashcard_deck',
    'create_flashcard_folder',
    'create_flashcard_deck',
    'edit_flashcards',
  };

  Map<String, dynamic> run(String name, Map<String, dynamic> args) {
    try {
      switch (name) {
        case 'list_flashcards':
          return _list(args['notebook_id'] as String?);
        case 'read_flashcard_deck':
          return _read(args['deck_id'] as String);
        case 'create_flashcard_folder':
          return _createFolder(args);
        case 'create_flashcard_deck':
          return _createDeck(args);
        default:
          return _edit(args);
      }
    } on StudyException catch (e) {
      throw FormatException(e.localized((s) => s));
    }
  }

  NotebookRef _book(String id) {
    final book = books().where((n) => n.id == id).firstOrNull;
    if (book == null) throw const FormatException('Notebook unavailable.');
    return book;
  }

  FlashcardItem _item(String id) {
    for (final book in books()) {
      try {
        final item = _store.get(book.id, id);
        if (item != null) return item;
      } catch (_) {}
    }
    throw const FormatException('Flashcard item unavailable.');
  }

  FlashcardItem _deck(String id) {
    final item = _item(id);
    if (item.isFolder) {
      throw const FormatException('This is a folder, not a card set.');
    }
    return item;
  }

  Map<String, dynamic> _node(FlashcardItem item) => {
        'id': item.id,
        'name': item.name,
        'kind': item.isFolder ? 'folder' : 'deck',
        if (item.isFolder)
          'children': [
            for (final c in _store.children(item.notebookId, item.id)) _node(c)
          ]
        else
          'card_count': item.cards.length,
      };

  Map<String, dynamic> _list(String? notebookId) {
    final selected = notebookId == null
        ? books().toList()
        : [_book(notebookId)];
    final out = <Map<String, dynamic>>[];
    for (final book in selected) {
      try {
        out.add({
          'id': book.id,
          'name': book.title,
          'kind': 'notebook',
          'children': [
            for (final c in _store.children(book.id, null)) _node(c)
          ],
        });
      } catch (_) {
        if (notebookId != null) {
          throw const FormatException('Notebook unavailable.');
        }
      }
    }
    return {'notebooks': out};
  }

  Map<String, dynamic> _read(String deckId) {
    final deck = _deck(deckId);
    final book = _book(deck.notebookId);
    return {
      'id': deck.id,
      'name': deck.name,
      'path': [
        book.title,
        for (final f in _store.path(deck.notebookId, deck.parentId)) f.name
      ].join(' / '),
      'cards': [
        for (final c in deck.cards)
          {'id': c.id, 'front': c.front, 'back': c.back}
      ],
    };
  }

  /// Notebook and optional parent folder of a create call.
  (String, String?) _target(Map<String, dynamic> args) {
    final book = _book(args['notebook_id'] as String);
    final parent = args['parent_id'] as String?;
    if (parent != null) {
      final folder = _store.get(book.id, parent);
      if (folder == null || !folder.isFolder) {
        throw const FormatException('Parent folder unavailable.');
      }
    }
    return (book.id, parent);
  }

  Map<String, dynamic> _createFolder(Map<String, dynamic> args) {
    final (nb, parent) = _target(args);
    final folder =
        _store.createFolder(nb, parent, _name(args['name']));
    root.flashcardsChanged();
    return {'id': folder.id};
  }

  Map<String, dynamic> _createDeck(Map<String, dynamic> args) {
    final (nb, parent) = _target(args);
    final raw = args['cards'];
    final cards = raw == null ? <ImportCard>[] : _cards(raw, 'cards');
    final name = _name(args['name']);
    final deck = _store.createDeck(nb, parent, name);
    try {
      if (cards.isNotEmpty) {
        _store.saveCards(deck, [
          for (final c in cards)
            FlashCard(id: newId(), front: c.front, back: c.back)
        ]);
      }
    } catch (_) {
      _store.delete(deck);
      rethrow;
    }
    root.flashcardsChanged();
    return {'id': deck.id, 'added': cards.length};
  }

  Map<String, dynamic> _edit(Map<String, dynamic> args) {
    final deck = _deck(args['deck_id'] as String);
    final add = args['add'] == null ? <ImportCard>[] : _cards(args['add'], 'add');
    final updates = (args['update'] as List?) ?? const [];
    final deletes = (args['delete'] as List?) ?? const [];
    if (add.isEmpty && updates.isEmpty && deletes.isEmpty) {
      throw const FormatException('Provide add, update or delete.');
    }
    final byId = {for (final c in deck.cards) c.id: c};
    final touched = <String>{};
    final changed = <String, FlashCard>{};
    for (var i = 0; i < updates.length; i++) {
      final u = updates[i];
      final at = 'update[$i]';
      if (u is! Map || u['id'] is! String) {
        throw FormatException('$at: id is required.');
      }
      final id = u['id'] as String;
      final old = byId[id];
      if (old == null) throw FormatException('$at: unknown card.');
      if (!touched.add(id)) throw FormatException('$at: card repeated.');
      if ((u['front'] != null && u['front'] is! String) ||
          (u['back'] != null && u['back'] is! String) ||
          (u['front'] == null && u['back'] == null)) {
        throw FormatException('$at: provide front and/or back as text.');
      }
      final next = FlashCard(
          id: id,
          front: ((u['front'] as String?) ?? old.front).trim(),
          back: ((u['back'] as String?) ?? old.back).trim());
      _checkOne(ImportCard(next.front, next.back), at);
      changed[id] = next;
    }
    final removed = <String>{};
    for (var i = 0; i < deletes.length; i++) {
      final id = deletes[i];
      if (id is! String || !byId.containsKey(id)) {
        throw FormatException('delete[$i]: unknown card.');
      }
      if (touched.contains(id) && !removed.contains(id)) {
        throw FormatException('delete[$i]: card is also updated.');
      }
      if (!removed.add(id)) throw FormatException('delete[$i]: card repeated.');
    }
    final result = <FlashCard>[
      for (final c in deck.cards)
        if (!removed.contains(c.id)) changed[c.id] ?? c
    ];
    final seen = {for (final c in result) (c.front, c.back)};
    var skipped = 0;
    for (final c in add) {
      if (!seen.add((c.front, c.back))) {
        skipped++;
        continue;
      }
      result.add(FlashCard(id: newId(), front: c.front, back: c.back));
    }
    _store.saveCards(deck, result);
    root.flashcardsChanged();
    return {
      'added': add.length - skipped,
      'updated': changed.length,
      'deleted': removed.length,
      'skipped_duplicates': skipped,
      'card_count': result.length,
    };
  }

  String _name(Object? value) => value as String;

  void _checkOne(ImportCard card, String at) {
    try {
      validateCards([card]);
    } on StudyException catch (e) {
      throw FormatException(
          e.localized((s) => s).replaceFirst('Card 1', at));
    }
  }

  List<ImportCard> _cards(Object? raw, String field) {
    if (raw is! List) throw FormatException('$field must be a list.');
    if (raw.length > 5000) {
      throw FormatException('$field: at most 5,000 cards at once.');
    }
    final out = <ImportCard>[];
    for (var i = 0; i < raw.length; i++) {
      final c = raw[i];
      if (c is! Map || c['front'] is! String || c['back'] is! String) {
        throw FormatException('$field[$i]: front and back must be text.');
      }
      final card =
          ImportCard((c['front'] as String).trim(), (c['back'] as String).trim());
      _checkOne(card, '$field[$i]');
      out.add(card);
    }
    return out;
  }
}
