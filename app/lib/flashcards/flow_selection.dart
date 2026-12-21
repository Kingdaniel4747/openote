// Which cards a flow draws from and how it picks them (Vokora's
// shared/flow-selection.js plus the selection memory of server/flows.mjs).
// Pure Dart; randomness is injectable.
import 'dart:math';

import 'learning.dart';

enum FlowSourceKind { folder, deck, card }

/// One thing a flow draws from. [itemId] is the folder, deck or card id;
/// a card also names its [deckId]. [notebookId] tells where to look it up.
class FlowSource {
  const FlowSource(
      {required this.kind,
      required this.notebookId,
      required this.itemId,
      this.deckId});
  final FlowSourceKind kind;
  final String notebookId;
  final String itemId;
  final String? deckId;

  Map<String, Object?> toJson() => {
        'notebookId': notebookId,
        'itemId': itemId,
        'kind': kind.name,
        if (deckId != null) 'deckId': deckId,
      };

  static FlowSource? tryFromJson(Object? json) {
    try {
      final m = json as Map;
      final kind =
          FlowSourceKind.values.where((k) => k.name == m['kind']).first;
      final deck = m['deckId'] as String?;
      if (kind == FlowSourceKind.card && deck == null) return null;
      return FlowSource(
          kind: kind,
          notebookId: m['notebookId'] as String,
          itemId: m['itemId'] as String,
          deckId: deck);
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is FlowSource &&
      other.kind == kind &&
      other.notebookId == notebookId &&
      other.itemId == itemId &&
      other.deckId == deckId;
  @override
  int get hashCode => Object.hash(kind, notebookId, itemId, deckId);
}

class FlowFolderRef {
  const FlowFolderRef(this.id, this.parent);
  final String id;
  final String? parent;
}

class FlowDeckRef {
  const FlowDeckRef(this.id, this.parent, this.cards);
  final String id;
  final String? parent;
  final List<FlashCard> cards;
}

/// A card of a flow: an independent copy; [id] is "deckId:cardId".
class FlowCard {
  const FlowCard(
      {required this.deckId,
      required this.cardId,
      required this.front,
      required this.back});
  final String deckId;
  final String cardId;
  final String front;
  final String back;
  String get id => '$deckId:$cardId';

  Map<String, Object?> toJson() => {
        'id': id,
        'front': front,
        'back': back,
        'sourceDeckId': deckId,
        'sourceCardId': cardId,
      };

  static FlowCard? tryFromJson(Object? json) {
    try {
      final m = json as Map;
      return FlowCard(
          deckId: m['sourceDeckId'] as String,
          cardId: m['sourceCardId'] as String,
          front: m['front'] as String,
          back: m['back'] as String);
    } catch (_) {
      return null;
    }
  }

  FlashCard get asCard => FlashCard(id: id, front: front, back: back);
}

/// Every card the [sources] stand for, each once (overlaps collapse), in
/// deck order. Folders include all subfolders.
List<FlowCard> flowCandidates(List<FlowFolderRef> folders,
    List<FlowDeckRef> decks, List<FlowSource> sources) {
  final folderIds = {
    for (final s in sources)
      if (s.kind == FlowSourceKind.folder) s.itemId
  };
  final deckIds = {
    for (final s in sources)
      if (s.kind == FlowSourceKind.deck) s.itemId
  };
  final cardKeys = {
    for (final s in sources)
      if (s.kind == FlowSourceKind.card) '${s.deckId}:${s.itemId}'
  };
  var changed = true;
  while (changed) {
    changed = false;
    for (final f in folders) {
      if (f.parent != null &&
          folderIds.contains(f.parent) &&
          folderIds.add(f.id)) {
        changed = true;
      }
    }
  }
  return [
    for (final d in decks)
      for (final c in d.cards)
        if (folderIds.contains(d.parent) ||
            deckIds.contains(d.id) ||
            cardKeys.contains('${d.id}:${c.id}'))
          FlowCard(deckId: d.id, cardId: c.id, front: c.front, back: c.back)
  ];
}

typedef FlowPick = ({List<FlowCard> cards, List<String> history});

/// [count] distinct cards from [pool]; cards never chosen, or chosen longest
/// ago ([history], oldest first), come first, ties are random. Null when the
/// pool is too small. The returned history keeps at most three selections'
/// worth of ids, only for cards still in the pool; it holds no results.
FlowPick? pickFlowCards(List<FlowCard> pool, int count, List<String> history,
    [Random? random]) {
  if (count < 1 || pool.length < count) return null;
  final rnd = random ?? Random();
  final rank = {for (var i = 0; i < history.length; i++) history[i]: i + 1};
  final keyed = [for (final c in pool) (card: c, tie: rnd.nextInt(1 << 24))]
    ..sort((a, b) {
      final r = (rank[a.card.id] ?? 0).compareTo(rank[b.card.id] ?? 0);
      return r != 0 ? r : a.tie.compareTo(b.tie);
    });
  final cards = [for (final k in keyed.take(count)) k.card];
  final poolIds = {for (final c in pool) c.id};
  final chosen = {for (final c in cards) c.id};
  final kept = [
    for (final id in history)
      if (poolIds.contains(id) && !chosen.contains(id)) id,
    for (final c in cards) c.id,
  ];
  final limit = min(pool.length, count * 3);
  return (
    cards: cards,
    history: kept.length > limit ? kept.sublist(kept.length - limit) : kept
  );
}
