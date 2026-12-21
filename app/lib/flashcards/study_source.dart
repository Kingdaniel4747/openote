// What a learning round studies: one card set, one folder (with everything
// below it), any mix of them, or the card copy of a flow. Pure Dart; stored
// inside the session JSON.

typedef SourceItem = ({String id, bool folder});

class StudySource {
  const StudySource(this.items, {this.title, this.deckCount = 0, this.flowId});

  /// The card copy of flow [flowId]; [items] stays empty.
  const StudySource.flow(String this.flowId, {this.title})
      : items = const [],
        deckCount = 0;

  /// Set for a flow round.
  final String? flowId;

  /// In the order the user picked them; the first one decides which notebook
  /// keeps the saved round.
  final List<SourceItem> items;

  /// Name of the only item; null for a mixed selection (shown as "N decks").
  final String? title;

  /// How many card sets were studied (for the "N decks" title).
  final int deckCount;

  /// Same source = same key, whatever the order was.
  String get key => flowId != null
      ? 'w:$flowId'
      : ([for (final i in items) '${i.folder ? 'f' : 'd'}:${i.id}']..sort())
          .join(',');

  Map<String, Object?> toJson() => {
        'items': [
          for (final i in items) {'id': i.id, 'folder': i.folder}
        ],
        'title': title,
        'decks': deckCount,
        if (flowId != null) 'flow': flowId,
      };

  static StudySource? tryFromJson(Object? json) {
    try {
      final m = json as Map;
      return StudySource(
        [
          for (final i in m['items'] as List)
            (id: (i as Map)['id'] as String, folder: i['folder'] as bool)
        ],
        title: m['title'] as String?,
        deckCount: (m['decks'] as int?) ?? 0,
        flowId: m['flow'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}
