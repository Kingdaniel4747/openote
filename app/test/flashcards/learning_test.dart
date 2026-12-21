import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/learning.dart';

/// Random that always returns the same value, so shuffles and gaps are fixed.
class _Fixed implements Random {
  _Fixed(this.value);
  final double value;
  @override
  double nextDouble() => value;
  @override
  int nextInt(int max) => (value * max).floor();
  @override
  bool nextBool() => value >= 0.5;
}

const cards = [
  FlashCard(id: 'a', front: 'la rue', back: 'die Straße'),
  FlashCard(id: 'b', front: 'aller', back: 'gehen, laufen'),
  FlashCard(id: 'c', front: 'la maison', back: 'das Haus'),
  FlashCard(id: 'd', front: 'le jardin', back: 'der Garten'),
  FlashCard(id: 'e', front: 'le soleil', back: 'die Sonne'),
];

List<FlashCard> many(int n) =>
    [for (var i = 0; i < n; i++) FlashCard(id: 'c$i', front: 'f$i', back: 'b$i')];

StudySession start(List<FlashCard> c, StudyMode mode, {double r = 0.5}) =>
    createSession(c, mode, const StudySettings(), null, _Fixed(r));

void main() {
  group('isCorrect', () {
    test('tolerates separators but keeps words, order and accents', () {
      expect(isCorrect(' gehen;  laufen. ', 'gehen, laufen'), isTrue);
      expect(isCorrect('gehen, laufen', 'gehen laufen'), isTrue);
      expect(isCorrect('la-rue', 'la rue'), isTrue);
      expect(isCorrect('larue', 'la rue'), isFalse);
      expect(isCorrect('l a r u e', 'la rue'), isFalse);
      expect(isCorrect('laufen gehen', 'gehen, laufen'), isFalse);
      expect(isCorrect('gehen', 'gehen, laufen'), isFalse);
      expect(isCorrect('ecrire', 'écrire'), isFalse);
    });
    test('unifies unicode forms and typographic apostrophes', () {
      expect(isCorrect('écrire', 'e\u0301crire'), isTrue);
      expect(isCorrect('l\u2019eau', "l'eau"), isTrue);
      expect(isCorrect('l\u02bceau', "l'eau"), isTrue);
    });
    test('case depends on the setting', () {
      expect(isCorrect('Haus', 'haus'), isTrue);
      expect(isCorrect('Haus', 'haus', const StudySettings(caseSensitive: true)), isFalse);
      expect(isCorrect('haus', 'haus', const StudySettings(caseSensitive: true)), isTrue);
    });
  });

  group('session', () {
    test('a failed card returns after other cards, progress stays', () {
      final first = start(cards, StudyMode.cards);
      final current = first.queue.first;
      final failed = rateCard(first, false, _Fixed(0));
      expect(failed.done, isEmpty);
      expect(failed.queue.indexOf(current), 3);
      expect(failed.mistakes, [current]);
      final next = rateCard(failed, true);
      expect(next.done.length, 1);
      expect(next.queue.length, 4);
      expect(first.queue.length, 5); // input session is not mutated
    });

    test('gap is 3 to 7 other cards, shorter when few are left', () {
      final s = start(many(20), StudyMode.cards);
      final cur = s.queue.first;
      expect(rateCard(s, false, _Fixed(0)).queue.indexOf(cur), 3);
      expect(rateCard(s, false, _Fixed(0.99)).queue.indexOf(cur), 7);
      var two = start(many(3), StudyMode.cards);
      two = rateCard(two, true);
      final last = two.queue.first;
      expect(rateCard(two, false, _Fixed(0.99)).queue.indexOf(last), 1);
      var one = rateCard(two, true);
      final only = one.queue.first;
      expect(rateCard(one, false, _Fixed(0.99)).queue, [only]);
    });

    test('progress counts distinct finished cards only (5 of 30)', () {
      var s = start(many(30), StudyMode.cards);
      var attempts = 0;
      while (s.done.length < 5) {
        s = rateCard(s, attempts % 3 != 0, _Fixed(0));
        attempts++;
      }
      expect(attempts, greaterThan(5));
      expect(s.done.length, 5);
      expect(s.done.toSet().length, 5);
      expect(s.cards.length, 30);
    });

    test('finishing every card empties the queue; a new round is full', () {
      var s = start(cards, StudyMode.write);
      for (var i = 0; i < cards.length; i++) {
        s = rateCard(s, true);
      }
      expect(s.queue, isEmpty);
      expect(s.done.length, 5);
      expect(start(cards, StudyMode.write).queue.length, 5);
    });

    test('direction back swaps question and answer', () {
      final s = createSession(cards, StudyMode.cards,
          const StudySettings(direction: StudyDirection.back), null, _Fixed(0));
      for (final c in s.cards) {
        final orig = cards.firstWhere((x) => x.id == c.id);
        expect(c.question, orig.back);
        expect(c.answer, orig.front);
      }
    });

    test('test mode takes testCount cards; too few is refused with reason', () {
      expect(
        () => createSession(cards, StudyMode.test, const StudySettings(testCount: 6), null),
        throwsA(isA<StudyException>().having((e) => e.message, 'message', contains('Verfügbar sind 5'))),
      );
      final s = createSession(cards, StudyMode.test, const StudySettings(testCount: 3), null);
      expect(s.cards.length, 3);
      expect(s.cards.map((c) => c.id).toSet().length, 3);
    });

    test('empty deck is refused', () {
      expect(() => createSession([], StudyMode.cards, const StudySettings(), null),
          throwsA(isA<StudyException>()));
    });
  });

  group('multiple choice', () {
    test('needs four distinct answers', () {
      expect(() => createSession(cards.sublist(0, 3), StudyMode.choice, const StudySettings(), null),
          throwsA(isA<StudyException>().having((e) => e.message, 'message', contains('vier unterschiedliche'))));
      final same = [for (final c in cards) FlashCard(id: c.id, front: c.front, back: 'gleich')];
      expect(() => createSession(same, StudyMode.choice, const StudySettings(), null),
          throwsA(isA<StudyException>()));
    });

    test('exactly 4 distinct texts, one correct, stable per question', () {
      final s = createSession(cards, StudyMode.choice, const StudySettings(), null);
      for (var i = 0; i < s.cards.length; i++) {
        final o = choiceOptions(s, i);
        expect(o.length, 4);
        expect(o.toSet().length, 4);
        expect(o.where((t) => t == s.cards[i].answer).length, 1);
        expect(choiceOptions(s, i), o);
      }
    });
  });

  group('characterDiff', () {
    test('one missing middle letter marks only that letter', () {
      expect(characterDiff('gehen', 'gehn'), [
        (char: 'g', kind: DiffKind.same),
        (char: 'e', kind: DiffKind.same),
        (char: 'h', kind: DiffKind.same),
        (char: 'e', kind: DiffKind.missing),
        (char: 'n', kind: DiffKind.same),
      ]);
      expect(characterDiff('Straße', 'Strase').where((p) => p.kind != DiffKind.same).length, 1);
      final long = '${'a' * 140}e${'b' * 140}';
      final changes = characterDiff(long, '${'a' * 140}${'b' * 140}').where((p) => p.kind != DiffKind.same);
      expect(changes.toList(), [(char: 'e', kind: DiffKind.missing)]);
    });
    test('extra and wrong letters', () {
      expect(characterDiff('ab', 'axb').where((p) => p.kind == DiffKind.extra).length, 1);
      expect(characterDiff('ab', 'ax'), [
        (char: 'a', kind: DiffKind.same),
        (char: 'x', kind: DiffKind.wrong),
      ]);
    });
  });
}
