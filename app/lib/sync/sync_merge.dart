import 'dart:convert';

/// Three-way merge for synced items.
///
/// `base` is the version both sides started from (null when unknown, e.g. the
/// first sync of a notebook that already exists on two devices). With a base,
/// deletions are honoured: a block one side removed and the other left alone
/// stays removed. Without one, nothing is deleted (both sides' blocks are kept).
/// An edit always beats a deletion, so no writing is ever lost silently.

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

  Map<String, dynamic>? pick(String id) {
    final mine = lb[id], theirs = rb[id], old = bb[id];
    if (mine != null && theirs != null) {
      if (_same(mine, theirs)) return mine;
      if (old != null && _same(mine, old)) return theirs;
      if (old != null && _same(theirs, old)) return mine;
      return _newer(mine, theirs);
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
