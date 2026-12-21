import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/l10n/app_strings.dart';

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

StudySession startTest(int n) => createSession(
    many(n), StudyMode.test, StudySettings(testCount: n), null, _Fixed(0.5));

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
        throwsA(isA<StudyException>().having((e) => e.toString(), 'text', contains('5 are available'))),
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
          throwsA(isA<StudyException>().having((e) => e.message, 'message', contains('four different'))));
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

  group('settings', () {
    test('overrides keep only what differs from the defaults', () {
      const defaults = StudySettings();
      expect(defaults.overridesTo(defaults), isEmpty);
      const mine = StudySettings(
          direction: StudyDirection.back, caseSensitive: true, testCount: 20);
      expect(mine.overridesTo(defaults),
          {'direction': 'back', 'caseSensitive': true});
    });
    test('fromJson applies overrides on the base and ignores bad values', () {
      const base = StudySettings(testCount: 12);
      expect(StudySettings.fromJson({}, base), base);
      expect(StudySettings.fromJson(null, base), base);
      final s = StudySettings.fromJson(
          {'direction': 'random', 'testCount': 0, 'caseSensitive': 'x'}, base);
      expect(s.direction, StudyDirection.random);
      expect(s.testCount, 12);
      expect(s.caseSensitive, isFalse);
      expect(StudySettings.fromJson(s.toJson()), s);
    });
  });

  group('StudyException', () {
    test('every refusal text used by the app has a German translation', () {
      for (final key in [
        'This deck has no cards yet.',
        'The test is set to {count} cards. {available} are available. Change the number in the settings.',
        'Multiple choice needs at least four different answers.',
        'Please enter a name.',
        'The name may have at most 120 characters.',
        '“{name}” already exists in the target folder.',
        'This item no longer exists.',
        'The target folder no longer exists.',
        'A folder cannot be moved into itself or one of its subfolders.',
        'Only a deck has cards.',
        'A deck may contain at most 5,000 cards.',
        'Card {n}: front and back must both contain text.',
        'Card {n}: a side may contain at most 2,000 characters.',
        'Invalid card ID.',
      ]) {
        expect(german[key], isNotNull, reason: key);
      }
    });

    test('localized translates the key and fills placeholders', () {
      const e = StudyException('{a} of {b}', {'a': 1, 'b': 2});
      expect(e.localized((s) => s), '1 of 2');
      expect(e.localized((s) => s == '{a} of {b}' ? '{a} von {b}' : s), '1 von 2');
      expect(e.toString(), '1 of 2');
    });
  });

  group('session state', () {
    test('a new session starts at the first question, nothing entered', () {
      final s = start(many(3), StudyMode.write);
      expect(s.index, 0);
      expect(s.input, '');
      expect(s.revealed, isFalse);
      expect(s.selected, isNull);
      expect(s.answers, isEmpty);
      expect(s.currentIndex, s.queue.first);
    });

    test('toJson / fromJson round trip, also in the middle of a round', () {
      var s = createSession(
          many(6),
          StudyMode.choice,
          const StudySettings(direction: StudyDirection.random, testCount: 4),
          {'title': 'Lektion', 'items': []},
          _Fixed(0.3));
      s = rateCard(s, false, _Fixed(0.3));
      s = rateCard(s, true, _Fixed(0.3));
      s = s.copyWith(input: 'abc', revealed: true, selected: 'b2');
      final json = jsonDecode(jsonEncode(s.toJson()));
      final back = StudySession.fromJson(json);
      expect(back.toJson(), s.toJson());
      expect(back.queue, s.queue);
      expect(back.done, s.done);
      expect(back.mistakes, s.mistakes);
      expect(back.cards, s.cards);
      expect(back.mode, StudyMode.choice);
      expect(back.settings, s.settings);
      expect(back.source, {'title': 'Lektion', 'items': []});
      expect(back.input, 'abc');
      expect(back.revealed, isTrue);
      expect(back.selected, 'b2');
    });

    test('test answers survive a round trip with their numeric keys', () {
      var s = startTest(5);
      s = s.setAnswer(0, 'x').setAnswer(3, 'y').goTo(3);
      final back =
          StudySession.fromJson(jsonDecode(jsonEncode(s.toJson())));
      expect(back.answers, {0: 'x', 3: 'y'});
      expect(back.index, 3);
    });

    test('fromJson refuses damaged data with null', () {
      expect(StudySession.tryFromJson({'mode': 'nope'}), isNull);
      expect(StudySession.tryFromJson('x'), isNull);
      expect(StudySession.tryFromJson({}), isNull);
    });

    test('rating clears input, reveal and choice but keeps test answers', () {
      var s = start(many(3), StudyMode.write)
          .copyWith(input: 'x', revealed: true, selected: 'y');
      s = rateCard(s, true);
      expect(s.input, '');
      expect(s.revealed, isFalse);
      expect(s.selected, isNull);
    });

    test('progress: finished cards, or answered questions in a test', () {
      var s = start(many(4), StudyMode.cards);
      expect(s.progress, 0);
      s = rateCard(s, true);
      s = rateCard(s, false, _Fixed(0.5));
      expect(s.progress, 1);
      var t = startTest(4)
          .setAnswer(0, 'a')
          .setAnswer(1, '   ')
          .setAnswer(2, 'c');
      expect(t.progress, 2);
    });

    test('a wrong card is asked again until it is right', () {
      var s = start(many(2), StudyMode.cards);
      s = rateCard(s, false, _Fixed(0));
      expect(s.done, isEmpty);
      expect(s.queue.length, 2);
      s = rateCard(s, true);
      s = rateCard(s, true);
      expect(s.queue, isEmpty);
      expect(s.done.length, 2);
      expect(s.progress, 2);
      expect(s.mistakes.length, 1);
    });
  });

  group('vocabulary test', () {
    test('change answers, jump between questions, hand in', () {
      final c = [
        const FlashCard(id: 'a', front: 'la rue', back: 'die Straße'),
        const FlashCard(id: 'b', front: 'aller', back: 'gehen, laufen'),
        const FlashCard(id: 'c', front: 'le soleil', back: 'die Sonne'),
      ];
      var s = createSession(c, StudyMode.test, const StudySettings(testCount: 3),
          null, _Fixed(0));
      expect(s.cards, hasLength(3));
      String answerOf(String question) =>
          s.cards.firstWhere((x) => x.question == question).answer;
      int at(String question) =>
          s.cards.indexWhere((x) => x.question == question);
      s = s.setAnswer(at('la rue'), 'die strasse'); // wrong
      s = s.setAnswer(at('la rue'), 'die straße'); // changed: right (no case)
      s = s.goTo(at('aller')).setAnswer(at('aller'), 'gehen laufen');
      expect(s.index, at('aller'));
      final result = gradeTest(s);
      expect(result.items, hasLength(3));
      expect(result.correct, 2);
      final byQ = {for (final i in result.items) i.question: i};
      expect(byQ['la rue']!.correct, isTrue);
      expect(byQ['la rue']!.given, 'die straße');
      expect(byQ['aller']!.correct, isTrue); // separators do not matter
      expect(byQ['le soleil']!.correct, isFalse); // unanswered = wrong
      expect(byQ['le soleil']!.given, '');
      expect(byQ['le soleil']!.answer, answerOf('le soleil'));
      // results come in test order
      expect([for (final i in result.items) i.question],
          [for (final x in s.cards) x.question]);
    });

    test('case matters when the setting says so', () {
      final s = createSession(
              many(1), StudyMode.test,
              const StudySettings(testCount: 1, caseSensitive: true), null)
          .setAnswer(0, 'B0');
      expect(gradeTest(s).correct, 0);
    });

    test('goTo stays inside the questions', () {
      final s = startTest(3);
      expect(s.goTo(9).index, 2);
      expect(s.goTo(-4).index, 0);
    });

    test('too few cards is refused with the numbers', () {
      expect(
          () => createSession(many(2), StudyMode.test,
              const StudySettings(testCount: 5), null),
          throwsA(isA<StudyException>().having(
              (e) => e.toString(), 'text', allOf(contains('5'), contains('2')))));
    });
  });
}
