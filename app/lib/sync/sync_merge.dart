import 'dart:convert';
import 'dart:typed_data';

import '../store/notebook_writer.dart' show sha256Hex;

/// Three-way merge for synced items.
///
/// `base` is the version both sides started from (null when unknown, e.g. the
/// first sync of a notebook that already exists on two devices). With a base,
/// deletions are honoured: a block one side removed and the other left alone
/// stays removed. Without one, nothing is deleted (both sides' blocks are kept).
/// An edit always beats a deletion. When both sides changed the same block
/// differently, the newer version stays in place and the other is kept as a
/// copy beside it, so no writing is ever lost silently.

/// Merges two `page_mirror` JSON documents block by block.
String mergePageJson(String? base, String local, String remote) {
  final l = jsonDecode(local) as Map<String, dynamic>;
  final r = jsonDecode(remote) as Map<String, dynamic>;
  final b = base == null ? null : jsonDecode(base) as Map<String, dynamic>;

  Map<String, Map<String, dynamic>> byId(Map<String, dynamic>? page) => {
        for (final block in (page?['blocks'] as List? ?? const []))
          if (block is Map && block['id'] is String)
            block['id'] as String: block.cast<String, dynamic>(),
      };
  final lb = byId(l), rb = byId(r), bb = byId(b);

  // Losing sides of real conflicts, kept as copies.
  final copies = <Map<String, dynamic>>[];

  Map<String, dynamic>? pick(String id) {
    final mine = lb[id], theirs = rb[id], old = bb[id];
    if (mine != null && theirs != null) {
      if (_same(mine, theirs)) return mine;
      if (old != null && _same(mine, old)) return theirs;
      if (old != null && _same(theirs, old)) return mine;
      final winner = _newer(mine, theirs);
      // Only a clash of what the block SAYS needs a copy; position, size or
      // other details simply take the newer side.
      final mc = mine['content'], tc = theirs['content'], oc = old?['content'];
      final bothWrote = !_same(mc, tc) &&
          (old == null || (!_same(mc, oc) && !_same(tc, oc)));
      if (bothWrote) {
        copies.add(_conflictCopy(identical(winner, mine) ? theirs : mine));
      }
      return winner;
    }
    final only = mine ?? theirs!;
    // Present on one side only: unchanged from the base means the other side
    // deleted it; anything else is an addition or an edit, which is kept.
    if (old != null && _same(only, old)) return null;
    return only;
  }

  final blocks = <Map<String, dynamic>>[];
  for (final id in [...lb.keys, ...rb.keys.where((id) => !lb.containsKey(id))]) {
    final block = pick(id);
    if (block != null) blocks.add(block);
  }
  for (final copy in copies) {
    if (!blocks.any((b) => b['id'] == copy['id'])) blocks.add(copy);
  }

  final merged = Map<String, dynamic>.of(l);
  merged['page'] = _mergeValue(b?['page'], l['page'], r['page'],
      () => _latest(lb.values) >= _latest(rb.values));
  merged['blocks'] = blocks;
  return jsonEncode(merged);
}

/// Merges one tree-node row (`nodes` table): the newer `updated_at` wins.
String mergeNodeJson(String local, String remote) {
  final l = jsonDecode(local) as Map<String, dynamic>;
  final r = jsonDecode(remote) as Map<String, dynamic>;
  return jsonEncode(_newer(l, r, key: 'updated_at'));
}

/// JSON with all map keys sorted, so equal data always has equal text (and
/// equal hashes) on every device.
String canonicalJson(Object? value) => jsonEncode(_sorted(value));

Object? _sorted(Object? v) => v is Map
    ? {for (final k in (v.keys.map((k) => '$k').toList()..sort())) k: _sorted(v[k])}
    : v is List
        ? [for (final e in v) _sorted(e)]
        : v;

/// Merges one `flashcard_items` row (see FlashcardStore.syncRows).
///
/// Folders and card sets merge field by field (a clash: the newer row wins).
/// Cards of a set merge by id like page blocks, but a copy of the losing card
/// is placed right behind the winner. A delete loses against any change made
/// on the other side since [base]; without a base nothing is deleted while
/// one side is alive. Study rounds and flows (`session`, `flow`) are taken as
/// a whole from the newer side.
String mergeFlashcardJson(String? base, String local, String remote) {
  final l = jsonDecode(local) as Map<String, dynamic>;
  final r = jsonDecode(remote) as Map<String, dynamic>;
  final b = base == null ? null : jsonDecode(base) as Map<String, dynamic>;
  final kind = l['kind'];
  if (kind == 'session' || kind == 'flow' || kind != r['kind']) {
    final w = Map<String, dynamic>.of(_newer(l, r));
    return canonicalJson(w);
  }
  final localNewer = identical(_newer(l, r), l);
  bool newer() => localNewer;

  final merged = <String, dynamic>{'kind': kind};
  for (final f in const ['name', 'parentId']) {
    merged[f] = _mergeValue(b?[f], l[f], r[f], newer);
  }

  final lj = _asMap(l['json']), rj = _asMap(r['json']), bj = b == null ? null : _asMap(b['json']);
  final json = <String, dynamic>{};
  for (final k in {...lj.keys, ...rj.keys}.where((k) => k != 'cards')) {
    final v = _mergeValue(bj?[k], lj[k], rj[k], newer);
    if (v != null) json[k] = v;
  }
  if (kind == 'deck') {
    json['cards'] = _mergeCards(bj?['cards'], lj['cards'], rj['cards'], newer);
  }
  merged['json'] = json;

  // Deleted: only when the other side did not change anything since the base.
  final ld = l['deletedAt'], rd = r['deletedAt'];
  Object? deletedAt;
  if (ld != null && rd != null) {
    deletedAt = (ld as num) > (rd as num) ? ld : rd;
  } else if (ld != null || rd != null) {
    final alive = ld == null ? l : r;
    final changed = b == null || !_sameContent(alive, b);
    deletedAt = changed ? null : (ld ?? rd);
  }
  merged['deletedAt'] = deletedAt;
  final tl = l['updatedAt'] as num? ?? 0, tr = r['updatedAt'] as num? ?? 0;
  merged['updatedAt'] = tl > tr ? tl : tr;
  return canonicalJson(merged);
}

Map<String, dynamic> _asMap(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

bool _sameContent(Map<String, dynamic> a, Map<String, dynamic> b) =>
    ['kind', 'parentId', 'name', 'json'].every((k) => _same(a[k], b[k]));

List<Map<String, dynamic>> _mergeCards(
    dynamic base, dynamic local, dynamic remote, bool Function() localIsNewer) {
  Map<String, Map<String, dynamic>> byId(dynamic cards) => {
        for (final c in (cards as List? ?? const []))
          if (c is Map && c['id'] is String) c['id'] as String: c.cast<String, dynamic>(),
      };
  final lc = byId(local), rc = byId(remote), bc = byId(base);
  final ids = [...lc.keys, ...rc.keys.where((id) => !lc.containsKey(id))];
  final out = <Map<String, dynamic>>[];
  for (final id in ids) {
    final mine = lc[id], theirs = rc[id], old = bc[id];
    if (mine != null && theirs != null) {
      if (_same(mine, theirs)) {
        out.add(mine);
      } else if (old != null && _same(mine, old)) {
        out.add(theirs);
      } else if (old != null && _same(theirs, old)) {
        out.add(mine);
      } else {
        final mineWins = localIsNewer();
        out.add(mineWins ? mine : theirs);
        out.add(_cardCopy(mineWins ? theirs : mine));
      }
      continue;
    }
    final only = mine ?? theirs!;
    // One side only: unchanged from the base = deleted by the other side.
    if (old != null && _same(only, old)) continue;
    out.add(only);
  }
  return out;
}

/// The losing version of a card, with an id derived from its content so every
/// device makes the same copy.
Map<String, dynamic> _cardCopy(Map<String, dynamic> card) {
  final digest = sha256Hex(Uint8List.fromList(utf8.encode(canonicalJson(card)))).substring(0, 12);
  return {...card, 'id': '${card['id']}-conflict-$digest'};
}

/// The losing version of a block, moved a little so both stay visible. The id
/// is derived from its content, so every device makes the same copy.
Map<String, dynamic> _conflictCopy(Map<String, dynamic> block) {
  final copy = Map<String, dynamic>.of(block);
  final digest = sha256Hex(Uint8List.fromList(utf8.encode(jsonEncode(block))))
      .substring(0, 12);
  copy['id'] = '${block['id']}-conflict-$digest';
  for (final axis in const ['x', 'y']) {
    if (copy[axis] is num) copy[axis] = (copy[axis] as num) + 24;
  }
  return copy;
}

dynamic _mergeValue(dynamic base, dynamic local, dynamic remote, bool Function() localIsNewer) {
  if (_same(local, remote)) return local;
  if (_same(local, base)) return remote;
  if (_same(remote, base)) return local;
  return localIsNewer() ? local : remote;
}

int _latest(Iterable<Map<String, dynamic>> blocks) => blocks.fold(
    0, (m, b) => (b['updatedAt'] as num? ?? 0) > m ? (b['updatedAt'] as num).toInt() : m);

/// Newer timestamp wins; a tie is broken by the text form so every device
/// picks the same side.
Map<String, dynamic> _newer(Map<String, dynamic> a, Map<String, dynamic> b,
    {String key = 'updatedAt'}) {
  final ta = a[key] as num? ?? 0, tb = b[key] as num? ?? 0;
  if (ta != tb) return ta > tb ? a : b;
  return jsonEncode(a).compareTo(jsonEncode(b)) >= 0 ? a : b;
}

bool _same(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
