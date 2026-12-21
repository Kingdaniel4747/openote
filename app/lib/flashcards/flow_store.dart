// Flows (Vokora's "Flows"): a named, repeatable selection of cards drawn from
// any folders, card sets and single cards, with an optional renewal
// schedule. A flow is one row of `flashcard_items` with kind 'flow' and no
// parent, in the notebook of its first source. Its card copy is independent
// of the originals. Study rounds of a flow are ordinary rounds (kind
// 'session') with the flow as parent. Renewal runs locally, not on a server.
import 'dart:convert';
import 'dart:math';

import 'package:sqlite3/common.dart';

import '../core/ids.dart';
import 'flashcard_store.dart';
import 'flow_schedule.dart';
import 'flow_selection.dart';
import 'learning.dart';
import 'study_source.dart';

/// English key of the error shown when the sources hold too few cards.
const flowNotEnoughCards = 'Not enough cards in the sources.';

class StudyFlow {
  const StudyFlow({
    required this.id,
    required this.notebookId,
    required this.name,
    required this.count,
    required this.sources,
    required this.schedule,
    required this.settings,
    required this.cards,
    required this.history,
    required this.error,
    required this.lastRun,
    required this.nextRun,
    required this.updatedAt,
  });
  final String id;
  final String notebookId;
  final String name;
  final int count;
  final List<FlowSource> sources;
  final FlowSchedule? schedule;

  /// Only what differs from the personal defaults.
  final Map<String, Object?> settings;

  /// The current independent copy; empty after a failed renewal.
  final List<FlowCard> cards;

  /// Selection memory: card ids, oldest first (see [pickFlowCards]).
  final List<String> history;

  /// English key of the last renewal's problem, if any.
  final String? error;
  final int? lastRun;
  final int? nextRun;
  final int updatedAt;

  StudySettings effectiveSettings(StudySettings defaults) =>
      StudySettings.fromJson(settings, defaults);
}

class FlowStore {
  FlowStore(this.store,
      {int Function()? clock,
      int Function(int utcMs) offsetAt = deviceOffsetMinutes,
      Random? random})
      : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _offsetAt = offsetAt,
        _random = random;
  final FlashcardStore store;
  final int Function() _clock;
  final int Function(int) _offsetAt;
  final Random? _random;

  CommonDatabase _db(String nb) => store.repo.containerFor(nb);

  StudyFlow? _parse(String nb, Row r) {
    try {
      final j = jsonDecode(r['json'] as String) as Map;
      return StudyFlow(
        id: r['id'] as String,
        notebookId: nb,
        name: r['name'] as String,
        count: j['count'] as int,
        sources: [
          for (final s in j['sources'] as List)
            if (FlowSource.tryFromJson(s) case final src?) src
        ],
        schedule: FlowSchedule.tryFromJson(j['schedule']),
        settings: Map<String, Object?>.from((j['settings'] as Map?) ?? {}),
        cards: [
          for (final c in j['cards'] as List)
            if (FlowCard.tryFromJson(c) case final card?) card
        ],
        history: [for (final h in (j['history'] as List?) ?? []) h as String],
        error: j['error'] as String?,
        lastRun: j['lastRun'] as int?,
        nextRun: j['nextRun'] as int?,
        updatedAt: r['updated_at'] as int,
      );
    } catch (_) {
      return null; // damaged rows are left out
    }
  }

  /// All flows of all notebooks, by name.
  List<StudyFlow> list() {
    final out = <StudyFlow>[];
    for (final nb in store.repo.notebooks) {
      final rows = _db(nb.id).select(
          "SELECT * FROM flashcard_items WHERE kind = 'flow' "
          'AND deleted_at IS NULL');
      for (final r in rows) {
        final f = _parse(nb.id, r);
        if (f != null) out.add(f);
      }
    }
    out.sort((a, b) {
      final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return out;
  }

  StudyFlow? get(String id) => list().where((f) => f.id == id).firstOrNull;

  // ── Validation and selection ──────────────────────────────────────────

  String _name(String raw) {
    final name = raw.trim();
    if (name.isEmpty) throw const StudyException('Please enter a name.');
    if (name.length > 120) {
      throw const StudyException('The name may have at most 120 characters.');
    }
    return name;
  }

  void _check(int count, List<FlowSource> sources) {
    if (count < 1 || count > 5000) {
      throw const StudyException('Choose 1 to 5,000 cards.');
    }
    if (sources.isEmpty || sources.length > 10000) {
      throw const StudyException('Choose sources.');
    }
  }

  /// Every card the [sources] stand for right now.
  List<FlowCard> pool(List<FlowSource> sources) {
    final folders = <FlowFolderRef>[];
    final decks = <FlowDeckRef>[];
    for (final nb in {for (final s in sources) s.notebookId}) {
      if (!store.repo.notebooks.any((n) => n.id == nb)) continue;
      for (final i in store.all(nb)) {
        if (i.isFolder) {
          folders.add(FlowFolderRef(i.id, i.parentId));
        } else {
          decks.add(FlowDeckRef(i.id, i.parentId, i.cards));
        }
      }
    }
    return flowCandidates(folders, decks, sources);
  }

  Map<String, Object?> _json({
    required int count,
    required List<FlowSource> sources,
    required FlowSchedule? schedule,
    required Map<String, Object?> settings,
    required List<FlowCard> cards,
    required List<String> history,
    required String? error,
    required int? lastRun,
    required int? nextRun,
  }) =>
      {
        'count': count,
        'sources': [for (final s in sources) s.toJson()],
        'schedule': schedule?.toJson(),
        'settings': settings,
        'cards': [for (final c in cards) c.toJson()],
        'history': history,
        'error': error,
        'lastRun': lastRun,
        'nextRun': nextRun,
      };

  int? _next(FlowSchedule? schedule, int now) =>
      schedule == null ? null : nextRun(schedule, now, offsetAt: _offsetAt);

  // ── Create, change, renew, delete ─────────────────────────────────────

  /// A new flow with its first selection. Refuses (and stores nothing) when
  /// the sources hold fewer than [count] cards.
  StudyFlow create({
    required String name,
    required int count,
    required List<FlowSource> sources,
    FlowSchedule? schedule,
    Map<String, Object?> settings = const {},
  }) {
    final clean = _name(name);
    _check(count, sources);
    final book = sources.first.notebookId;
    if (!store.repo.notebooks.any((n) => n.id == book)) {
      throw const StudyException('A selected deck no longer exists.');
    }
    final pick = pickFlowCards(pool(sources), count, const [], _random);
    if (pick == null) throw const StudyException(flowNotEnoughCards);
    final now = _clock();
    final id = newId();
    _db(book).execute(
        'INSERT INTO flashcard_items(id,kind,parent_id,name,json,updated_at) '
        "VALUES(?,'flow',NULL,?,?,?)",
        [
          id,
          clean,
          jsonEncode(_json(
              count: count,
              sources: sources,
              schedule: schedule,
              settings: settings,
              cards: pick.cards,
              history: pick.history,
              error: null,
              lastRun: now,
              nextRun: _next(schedule, now))),
          now
        ]);
    return get(id)!;
  }

  /// Saves a changed setup and replaces the selection (and removes the
  /// rounds). With too few cards the setup is kept, the copy is dropped and
  /// [StudyFlow.error] says why.
  StudyFlow update(
    StudyFlow flow, {
    required String name,
    required int count,
    required List<FlowSource> sources,
    required FlowSchedule? schedule,
    Map<String, Object?>? settings,
  }) {
    final clean = _name(name);
    _check(count, sources);
    return _renew(flow,
        name: clean,
        count: count,
        sources: sources,
        schedule: schedule,
        settings: settings ?? flow.settings);
  }

  /// A new selection with the flow's own setup ("Reshuffle", scheduled renewal).
  StudyFlow renew(StudyFlow flow) => _renew(flow);

  StudyFlow _renew(StudyFlow flow,
      {String? name,
      int? count,
      List<FlowSource>? sources,
      FlowSchedule? schedule,
      Map<String, Object?>? settings}) {
    final current = get(flow.id);
    if (current == null) {
      throw const StudyException('This item no longer exists.');
    }
    final cfgSources = sources ?? current.sources;
    final cfgCount = count ?? current.count;
    final cfgSchedule = sources == null ? current.schedule : schedule;
    final now = _clock();
    final candidates = pool(cfgSources);
    final pick = pickFlowCards(candidates, cfgCount, current.history, _random);
    final poolIds = {for (final c in candidates) c.id};
    final db = _db(current.notebookId);
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
          'UPDATE flashcard_items SET deleted_at=?, updated_at=? '
          "WHERE kind = 'session' AND parent_id = ? AND deleted_at IS NULL",
          [now, now, current.id]);
      db.execute(
          'UPDATE flashcard_items SET name=?, json=?, updated_at=? WHERE id=?', [
        name ?? current.name,
        jsonEncode(_json(
            count: cfgCount,
            sources: cfgSources,
            schedule: cfgSchedule,
            settings: settings ?? current.settings,
            cards: pick?.cards ?? const [],
            history: pick?.history ??
                [for (final h in current.history) if (poolIds.contains(h)) h],
            error: pick == null ? flowNotEnoughCards : null,
            lastRun: now,
            nextRun: _next(cfgSchedule, now))),
        now,
        current.id
      ]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return get(current.id)!;
  }

  /// Renews every flow whose date has come: at most once each, however long
  /// the app was closed. Returns how many were renewed.
  int renewDue() {
    final now = _clock();
    var n = 0;
    for (final f in list()) {
      final due = f.nextRun;
      if (f.schedule != null && due != null && due <= now) {
        _renew(f);
        n++;
      }
    }
    return n;
  }

  /// Soft-deletes the flow and its rounds. The original cards stay.
  void delete(StudyFlow flow) {
    final now = _clock();
    final db = _db(flow.notebookId);
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
          'UPDATE flashcard_items SET deleted_at=?, updated_at=? '
          'WHERE id = ? OR (kind = \'session\' AND parent_id = ?)',
          [now, now, flow.id, flow.id]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ── Rounds ────────────────────────────────────────────────────────────

  /// Saved rounds of [flow].
  List<SavedSession> roundsOf(StudyFlow flow) =>
      [for (final s in store.sessions()) if (s.parentId == flow.id) s];

  /// A fresh round (not saved) over the flow's current copy.
  StudySession startSession(StudyFlow flow, StudyMode mode, StudySettings defaults,
      [Random? random]) {
    if (mode == StudyMode.test) {
      throw const StudyException('Flows do not support the vocabulary test.');
    }
    final current = get(flow.id);
    if (current == null) {
      throw const StudyException('This item no longer exists.');
    }
    if (current.cards.isEmpty) {
      throw StudyException(current.error ?? 'This deck has no cards yet.');
    }
    return createSession(
      [for (final c in current.cards) c.asCard],
      mode,
      current.effectiveSettings(defaults),
      StudySource.flow(current.id, title: current.name).toJson(),
      random,
    );
  }
}
