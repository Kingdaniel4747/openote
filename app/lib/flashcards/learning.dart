// Flashcard learning logic, ported 1:1 from Vokora (shared/learning.js).
// Pure Dart, no Flutter imports. Randomness is injectable for tests.
import 'dart:math';

import 'compose_pairs.dart';

enum StudyMode { cards, write, choice, test }

enum StudyDirection { front, back, random }

class FlashCard {
  const FlashCard({required this.id, required this.front, required this.back});
  final String id;
  final String front;
  final String back;
}

class StudySettings {
  const StudySettings({
    this.direction = StudyDirection.front,
    this.caseSensitive = false,
    this.testCount = 20,
  });
  final StudyDirection direction;
  final bool caseSensitive;
  final int testCount;

  static const _directionNames = {
    StudyDirection.front: 'front',
    StudyDirection.back: 'back',
    StudyDirection.random: 'random',
  };

  StudySettings copyWith(
          {StudyDirection? direction, bool? caseSensitive, int? testCount}) =>
      StudySettings(
        direction: direction ?? this.direction,
        caseSensitive: caseSensitive ?? this.caseSensitive,
        testCount: testCount ?? this.testCount,
      );

  /// All settings as JSON (a session keeps them all).
  Map<String, Object?> toJson() => {
        'direction': _directionNames[direction],
        'caseSensitive': caseSensitive,
        'testCount': testCount,
      };

  /// Reads settings; anything missing or invalid falls back to [base].
  factory StudySettings.fromJson(Object? json,
      [StudySettings base = const StudySettings()]) {
    if (json is! Map) return base;
    final dir = _directionNames.entries
        .where((e) => e.value == json['direction'])
        .map((e) => e.key)
        .firstOrNull;
    final count = json['testCount'];
    final cs = json['caseSensitive'];
    return StudySettings(
      direction: dir ?? base.direction,
      caseSensitive: cs is bool ? cs : base.caseSensitive,
      testCount:
          count is int && count >= 1 && count <= 5000 ? count : base.testCount,
    );
  }

  /// Only the values that differ from [base] (what a card set stores; the
  /// rest follows the personal defaults).
  Map<String, Object?> overridesTo(StudySettings base) {
    final all = toJson(), ref = base.toJson();
    return {
      for (final k in all.keys)
        if (all[k] != ref[k]) k: all[k]
    };
  }

  @override
  bool operator ==(Object other) =>
      other is StudySettings &&
      other.direction == direction &&
      other.caseSensitive == caseSensitive &&
      other.testCount == testCount;
  @override
  int get hashCode => Object.hash(direction, caseSensitive, testCount);
}

/// A card as asked in one round (direction already applied).
typedef SessionCard = ({String id, String question, String answer});

const _keep = Object();

/// One learning round. `queue`, `done` and `mistakes` hold indexes into
/// [cards]. Immutable: [rateCard] and the `with…` methods return a new
/// session. Everything needed to continue on another day is in here
/// (see [toJson]): Vokora keeps the same fields.
class StudySession {
  const StudySession({
    required this.source,
    required this.mode,
    required this.settings,
    required this.cards,
    required this.queue,
    this.done = const [],
    this.mistakes = const [],
    this.answers = const {},
    this.index = 0,
    this.input = '',
    this.revealed = false,
    this.selected,
  });

  /// What is studied. Opaque JSON-able data owned by the caller.
  final Object? source;
  final StudyMode mode;
  final StudySettings settings;
  final List<SessionCard> cards;
  final List<int> queue;
  final List<int> done;
  final List<int> mistakes;

  /// Test only: typed answer per question index.
  final Map<int, String> answers;

  /// Test only: the question being shown.
  final int index;

  /// Writing mode: what was typed so far.
  final String input;

  /// Card turned over / writing answer shown / choice made.
  final bool revealed;

  /// Multiple choice: the answer text the user picked.
  final String? selected;

  /// The card asked now (index into [cards]); null when nothing is left.
  int? get currentIndex => mode == StudyMode.test
      ? (cards.isEmpty ? null : index)
      : (queue.isEmpty ? null : queue.first);

  /// Finished cards of the round, or non-empty answers of a test.
  int get progress => mode == StudyMode.test
      ? answers.values.where((v) => v.trim().isNotEmpty).length
      : done.length;

  StudySession copyWith({
    List<int>? queue,
    List<int>? done,
    List<int>? mistakes,
    Map<int, String>? answers,
    int? index,
    String? input,
    bool? revealed,
    Object? selected = _keep,
  }) =>
      StudySession(
        source: source,
        mode: mode,
        settings: settings,
        cards: cards,
        queue: queue ?? this.queue,
        done: done ?? this.done,
        mistakes: mistakes ?? this.mistakes,
        answers: answers ?? this.answers,
        index: index ?? this.index,
        input: input ?? this.input,
        revealed: revealed ?? this.revealed,
        selected: identical(selected, _keep) ? this.selected : selected as String?,
      );

  /// Test: stores the answer of question [i].
  StudySession setAnswer(int i, String text) =>
      copyWith(answers: {...answers, i: text});

  /// Test: shows question [i] (kept inside the test).
  StudySession goTo(int i) =>
      copyWith(index: cards.isEmpty ? 0 : i.clamp(0, cards.length - 1));

  Map<String, Object?> toJson() => {
        'source': source,
        'mode': mode.name,
        'settings': settings.toJson(),
        'cards': [
          for (final c in cards)
            {'id': c.id, 'question': c.question, 'answer': c.answer}
        ],
        'queue': queue,
        'done': done,
        'mistakes': mistakes,
        'answers': {for (final e in answers.entries) '${e.key}': e.value},
        'index': index,
        'input': input,
        'revealed': revealed,
        'selected': selected,
      };

  /// Null when [json] is not a usable session (damaged or from the future).
  static StudySession? tryFromJson(Object? json) {
    try {
      return StudySession.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  factory StudySession.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('session');
    final mode = StudyMode.values.where((m) => m.name == json['mode']).first;
    final cards = [
      for (final c in json['cards'] as List)
        (
          id: (c as Map)['id'] as String,
          question: c['question'] as String,
          answer: c['answer'] as String
        )
    ];
    List<int> ints(Object? v) => [for (final i in v as List) i as int];
    final queue = ints(json['queue']), done = ints(json['done']);
    final mistakes = ints(json['mistakes']);
    for (final i in [...queue, ...done, ...mistakes]) {
      if (i < 0 || i >= cards.length) throw const FormatException('index');
    }
    final raw = (json['answers'] as Map?) ?? const {};
    final index = (json['index'] as int?) ?? 0;
    return StudySession(
      source: json['source'],
      mode: mode,
      settings: StudySettings.fromJson(json['settings']),
      cards: cards,
      queue: queue,
      done: done,
      mistakes: mistakes,
      answers: {for (final e in raw.entries) int.parse('${e.key}'): e.value as String},
      index: cards.isEmpty ? 0 : index.clamp(0, cards.length - 1),
      input: (json['input'] as String?) ?? '',
      revealed: (json['revealed'] as bool?) ?? false,
      selected: json['selected'] as String?,
    );
  }
}

/// One line of a handed-in test.
typedef TestResultItem = ({
  String question,
  String answer,
  String given,
  bool correct,
});

class TestResult {
  const TestResult(this.items);
  final List<TestResultItem> items;
  int get correct => items.where((i) => i.correct).length;
}

/// Scores a test: every question in test order, unanswered counts as wrong.
TestResult gradeTest(StudySession session) => TestResult([
      for (var i = 0; i < session.cards.length; i++)
        (
          question: session.cards[i].question,
          answer: session.cards[i].answer,
          given: session.answers[i] ?? '',
          correct: isCorrect(session.answers[i] ?? '', session.cards[i].answer,
              session.settings),
        )
    ]);

/// Refusal with a user-facing reason. [message] is the English text (also the
/// key in `german`); `{name}` placeholders are filled from [args]. Show it
/// with [localized].
class StudyException implements Exception {
  const StudyException(this.message, [this.args = const {}]);
  final String message;
  final Map<String, Object> args;

  /// The text for the UI; [translate] is `tr(context, …)`.
  String localized(String Function(String) translate) {
    var text = translate(message);
    args.forEach((k, v) => text = text.replaceAll('{$k}', '$v'));
    return text;
  }

  @override
  String toString() => localized((s) => s);
}

enum DiffKind { same, wrong, missing, extra }

typedef DiffPart = ({String char, DiffKind kind});

// Dart has no built-in NFC: compose base + combining mark pairs (Latin only).
String _nfc(String text) {
  final out = <String>[];
  for (final r in text.runes) {
    final ch = String.fromCharCode(r);
    final composed = out.isEmpty ? null : composePairs[out.last + ch];
    if (composed != null) {
      out[out.length - 1] = composed;
    } else {
      out.add(ch);
    }
  }
  return out.join();
}

String normalizeAnswer(String value, [bool caseSensitive = false]) {
  final text = _nfc(value)
      .replaceAll(RegExp('[\u2019\u2018\u02bc]'), "'")
      .replaceAll(RegExp('[.,;\\-\u2010\u2011\u2013\u2014]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  return caseSensitive ? text : text.toLowerCase();
}

bool isCorrect(String answer, String expected,
    [StudySettings settings = const StudySettings()]) {
  return normalizeAnswer(answer, settings.caseSensitive) ==
      normalizeAnswer(expected, settings.caseSensitive);
}

List<T> shuffle<T>(Iterable<T> items, [Random? random]) {
  final rnd = random ?? Random();
  final result = [...items];
  for (var i = result.length - 1; i > 0; i--) {
    final j = (rnd.nextDouble() * (i + 1)).floor();
    final tmp = result[i];
    result[i] = result[j];
    result[j] = tmp;
  }
  return result;
}

StudySession createSession(
  List<FlashCard> cards,
  StudyMode mode,
  StudySettings settings,
  Object? source, [
  Random? random,
]) {
  final rnd = random ?? Random();
  if (cards.isEmpty) {
    throw const StudyException('This deck has no cards yet.');
  }
  if (mode == StudyMode.test && cards.length < settings.testCount) {
    throw StudyException(
        'The test is set to {count} cards. {available} are available. Change the number in the settings.',
        {'count': settings.testCount, 'available': cards.length});
  }
  final take = mode == StudyMode.test ? settings.testCount : cards.length;
  final snapshot = <SessionCard>[
    for (final card in shuffle(cards, rnd).take(take))
      () {
        final reverse = settings.direction == StudyDirection.back ||
            (settings.direction == StudyDirection.random && rnd.nextDouble() < 0.5);
        return (
          id: card.id,
          question: reverse ? card.back : card.front,
          answer: reverse ? card.front : card.back,
        );
      }(),
  ];
  if (mode == StudyMode.choice) {
    final distinct = {
      for (final c in snapshot) normalizeAnswer(c.answer, settings.caseSensitive)
    };
    if (distinct.length < 4) {
      throw const StudyException(
          'Multiple choice needs at least four different answers.');
    }
  }
  return StudySession(
    source: source,
    mode: mode,
    settings: settings,
    cards: snapshot,
    queue: [for (var i = 0; i < snapshot.length; i++) i],
  );
}

StudySession rateCard(StudySession session, bool correct, [Random? random]) {
  if (session.queue.isEmpty) return session;
  final current = session.queue.first;
  final remaining = session.queue.sublist(1);
  var queue = remaining;
  var done = session.done;
  var mistakes = session.mistakes;
  if (correct) {
    done = [...done, current];
  } else {
    if (!mistakes.contains(current)) mistakes = [...mistakes, current];
    // Back after 3-7 other cards, fewer when little is left.
    final gap = min(remaining.length, 3 + ((random ?? Random()).nextDouble() * 5).floor());
    queue = [...remaining.take(gap), current, ...remaining.skip(gap)];
  }
  return session.copyWith(
    queue: queue,
    done: done,
    mistakes: mistakes,
    input: '',
    revealed: false,
    selected: null,
  );
}

// 32-bit multiply that stays exact in JS number precision (web build).
int _imul(int a, int b) {
  final lo = (a & 0xFFFF) * b;
  final hi = (((a >> 16) & 0xFFFF) * b) & 0xFFFF;
  return (lo + (hi << 16)) & 0xFFFFFFFF;
}

/// Deterministic generator (same seed as Vokora), so the answer order of a
/// question is stable across devices.
class _Seeded implements Random {
  _Seeded(this._seed);
  int _seed;
  @override
  double nextDouble() {
    _seed = (_imul(_seed, 1664525) + 1013904223) & 0xFFFFFFFF;
    return _seed / 4294967296;
  }

  @override
  int nextInt(int max) => (nextDouble() * max).floor();
  @override
  bool nextBool() => nextDouble() >= 0.5;
}

List<String> choiceOptions(StudySession session, int index) {
  final current = session.cards[index];
  var seed = 2166136261;
  final text = '${current.id}:${session.cards.map((c) => c.id).join(',')}';
  for (final r in text.runes) {
    // JS charCodeAt(0) of a code point: first UTF-16 unit.
    final unit = r > 0xFFFF ? 0xD800 + ((r - 0x10000) >> 10) : r;
    seed = _imul(seed ^ unit, 16777619);
  }
  final random = _Seeded(seed);
  final caseSensitive = session.settings.caseSensitive;
  final own = normalizeAnswer(current.answer, caseSensitive);
  final distinct = <String, String>{};
  for (final card in session.cards) {
    final key = normalizeAnswer(card.answer, caseSensitive);
    if (key != own) distinct.putIfAbsent(key, () => card.answer);
  }
  String? first(String s) => s.isEmpty ? null : s[0].toLowerCase();
  int rank(String t) =>
      (first(t) == first(current.answer) ? 10 : 0) - (t.length - current.answer.length).abs();
  // Stable sort by rank, best first (Dart's sort is not guaranteed stable).
  final shuffled = shuffle(distinct.values, random);
  final order = [for (var i = 0; i < shuffled.length; i++) i]
    ..sort((a, b) {
      final c = rank(shuffled[b]).compareTo(rank(shuffled[a]));
      return c != 0 ? c : a.compareTo(b);
    });
  final distractors = [for (final i in order.take(3)) shuffled[i]];
  return shuffle([current.answer, ...distractors], random);
}

List<DiffPart> characterDiff(String expected, String actual) {
  final a = [for (final r in _nfc(expected).runes) String.fromCharCode(r)];
  final b = [for (final r in _nfc(actual).runes) String.fromCharCode(r)];
  final m = [for (var i = 0; i <= a.length; i++) List<int>.filled(b.length + 1, 0)];
  for (var i = 0; i <= a.length; i++) {
    m[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    m[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      m[i][j] = min(min(m[i - 1][j] + 1, m[i][j - 1] + 1),
          m[i - 1][j - 1] + (a[i - 1] != b[j - 1] ? 1 : 0));
    }
  }
  final result = <DiffPart>[];
  var i = a.length, j = b.length;
  while (i > 0 || j > 0) {
    if (i > 0 && j > 0 && a[i - 1] == b[j - 1]) {
      result.add((char: b[--j], kind: DiffKind.same));
      i--;
    } else if (i > 0 && j > 0 && m[i][j] == m[i - 1][j - 1] + 1) {
      result.add((char: b[--j], kind: DiffKind.wrong));
      i--;
    } else if (i > 0 && m[i][j] == m[i - 1][j] + 1) {
      result.add((char: a[--i], kind: DiffKind.missing));
    } else {
      result.add((char: b[--j], kind: DiffKind.extra));
    }
  }
  return result.reversed.toList();
}
