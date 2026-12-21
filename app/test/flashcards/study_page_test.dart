import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/flashcards_page.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/flashcards/study_source.dart';
import 'package:openote/flashcards/ui/study_view.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/theme/onote_theme.dart';
import 'package:openote/ui/sidebar.dart';

import '../support/sqlite.dart';

void main() {
  setUpAll(() => expect(initSqliteForTests(), isTrue));

  late Directory directory;
  late AppState app;
  late Repository repo;
  late FlashcardStore store;

  Future<void> start(WidgetTester tester, {bool openPage = true}) async {
    await tester.runAsync(() async {
      directory = Directory.systemTemp.createTempSync('onote_fc_study_');
      repo = await Repository.openAt(directory);
      final notebook = await repo.createNotebook('Mein Buch');
      app = AppState(repo)
        ..notebookId = notebook.id
        ..sectionTabsAbovePage = false
        ..spellCheckEnabled = false;
      store = app.flashcards;
      app.reloadNodes();
      final section = app.nodes.firstWhere((n) => n.kind == NodeKind.section);
      await app.activateSection(section.id);
    });
    addTearDown(() {
      app.cancelPendingSave();
      app.dispose();
      repo.dispose();
      try {
        directory.deleteSync(recursive: true);
      } catch (_) {}
    });
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: onoteTheme(Brightness.light),
        home: Scaffold(
            body: ListenableBuilder(
                listenable: app,
                builder: (context, _) => Row(children: [
                      Sidebar(app: app),
                      Expanded(
                          child: app.flashcardsOpen
                              ? FlashcardsPage(app: app)
                              : const SizedBox()),
                    ])))));
    await tester.pumpAndSettle();
  }

  FlashcardItem seedDeck(String name, List<(String, String)> pairs) {
    final deck = store.createDeck(app.notebookId!, null, name);
    return store.saveCards(deck, [
      for (final (i, p) in pairs.indexed)
        FlashCard(id: 'c$i', front: p.$1, back: p.$2)
    ]);
  }

  const pairs4 = [
    ('la rue', 'die Straße'),
    ('aller', 'gehen'),
    ('la maison', 'das Haus'),
    ('le soleil', 'die Sonne'),
  ];

  Future<void> openDeck(WidgetTester tester, String name) async {
    app.openFlashcards();
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  Future<void> startMode(WidgetTester tester, StudyMode mode) async {
    await tester.tap(find.byKey(ValueKey('mode-${mode.name}')));
    await tester.pumpAndSettle();
  }

  SavedSession onlyRound() => store.sessions().single;

  testWidgets('flashcards: wrong comes back, progress counts, round ends',
      (tester) async {
    await start(tester);
    seedDeck('Lektion 1', pairs4.take(3).toList());
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.cards);
    expect(find.text('0 / 3'), findsOneWidget);
    expect(find.text('QUESTION'), findsOneWidget);

    // turn the card over and back
    await tester.tap(find.byKey(const ValueKey('flip-card')));
    await tester.pumpAndSettle();
    expect(find.text('ANSWER'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('flip-card')));
    await tester.pumpAndSettle();
    expect(find.text('QUESTION'), findsOneWidget);

    // wrong: progress stays, nothing is lost, state is saved right away
    await tester.tap(find.byKey(const ValueKey('rate-wrong')));
    await tester.pumpAndSettle();
    expect(find.text('0 / 3'), findsOneWidget);
    expect(onlyRound().session.queue, hasLength(3));
    expect(onlyRound().session.mistakes, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('rate-right')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(onlyRound().session.done, hasLength(1));

    for (var i = 0; i < 6 && find.text('3 cards completed').evaluate().isEmpty; i++) {
      await tester.tap(find.byKey(const ValueKey('rate-right')));
      await tester.pumpAndSettle();
    }
    expect(find.text('3 cards completed'), findsOneWidget);
    expect(store.sessions(), isEmpty); // finished: nothing to continue
    await tester.tap(find.text('To collection'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('deck-title')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('flashcards: keyboard space flips, arrows rate', (tester) async {
    await start(tester);
    seedDeck('Lektion 1', pairs4.take(2).toList());
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.cards);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('ANSWER'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('QUESTION'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(onlyRound().session.mistakes, hasLength(1));
  });

  testWidgets('writing: shows the solution and marks the difference',
      (tester) async {
    await start(tester);
    seedDeck('Lektion 1', [('la rue', 'die Straße')]);
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.write);
    expect(find.text('la rue'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('answer-field')), 'die Strase');
    await tester.pump(const Duration(seconds: 1)); // typing pause: saved
    expect(onlyRound().session.input, 'die Strase');
    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expected-answer')), findsOneWidget);
    expect(find.text('die Straße'), findsOneWidget);
    final diff = tester.widget<Text>(find.byKey(const ValueKey('diff-answer')));
    final spans = (diff.textSpan! as TextSpan).children!.cast<TextSpan>();
    expect(spans.map((s) => s.text).join(), 'die Strase');
    final marked = spans.where((s) => s.style?.backgroundColor != null);
    expect(marked.map((s) => s.text), ['s']); // only the wrong letter
    // the user decides: a wrong rating keeps the card in the round
    await tester.tap(find.byKey(const ValueKey('rate-wrong')));
    await tester.pumpAndSettle();
    expect(find.text('0 / 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('answer-field')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('answer-field')), 'die Straße');
    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rate-right')));
    await tester.pumpAndSettle();
    expect(find.text('1 cards completed'), findsOneWidget);
  });

  testWidgets('writing: Enter shows the answer', (tester) async {
    await start(tester);
    seedDeck('Lektion 1', [('la rue', 'die Straße')]);
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.write);
    await tester.enterText(find.byKey(const ValueKey('answer-field')), 'x');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expected-answer')), findsOneWidget);
  });

  testWidgets('multiple choice with 3 cards is refused with the reason',
      (tester) async {
    await start(tester);
    seedDeck('Lektion 1', pairs4.take(3).toList());
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.choice);
    expect(find.text('Multiple choice needs at least four different answers.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('study-progress')), findsNothing);
    expect(store.sessions(), isEmpty);
  });

  testWidgets('multiple choice: four answers, right one is marked',
      (tester) async {
    await start(tester);
    seedDeck('Lektion 1', pairs4);
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.choice);
    final round = onlyRound().session;
    final card = round.cards[round.currentIndex!];
    for (final c in pairs4) {
      expect(find.text(c.$2), findsOneWidget);
    }
    await tester.tap(find.text(card.answer));
    await tester.pumpAndSettle();
    expect(find.text('Correct!'), findsOneWidget);
    expect(onlyRound().session.selected, card.answer);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
  });

  testWidgets('vocabulary test: answer, jump, hand in, result list',
      (tester) async {
    await start(tester);
    app.setFlashcardDefaults(const StudySettings(testCount: 3));
    seedDeck('Lektion 1', pairs4.take(3).toList());
    await openDeck(tester, 'Lektion 1');
    await startMode(tester, StudyMode.test);
    expect(find.text('Question 1 of 3'), findsOneWidget);
    final cards = onlyRound().session.cards;

    await tester.enterText(
        find.byKey(const ValueKey('answer-field')), cards[0].answer);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1 / 3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('question-2')));
    await tester.pumpAndSettle();
    expect(find.text('Question 3 of 3'), findsOneWidget);
    expect(onlyRound().session.index, 2); // position is kept too
    expect(find.text('Hand in test'), findsOneWidget);
    await tester.tap(find.text('Hand in test'));
    await tester.pumpAndSettle();
    expect(find.text('2 questions are still unanswered and will count as wrong.'),
        findsOneWidget);
    await tester.tap(find.text('Keep working'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hand in test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hand in & score'));
    await tester.pumpAndSettle();

    expect(find.text('1 of 3 correct.'), findsOneWidget);
    expect(find.text('Question 1'), findsOneWidget);
    expect(find.text('Question 3'), findsOneWidget);
    expect(find.text('Correct'), findsOneWidget);
    expect(find.text('Wrong'), findsNWidgets(2));
    expect(store.sessions(), isEmpty);
    await tester.tap(find.text('Start new test'));
    await tester.pumpAndSettle();
    expect(find.text('Question 1 of 3'), findsOneWidget);
    expect(find.text('0 / 3'), findsOneWidget);
  });

  testWidgets('a started round shows on Home, continues, restarts and ends',
      (tester) async {
    await start(tester);
    final d = seedDeck('Lektion 1', pairs4.take(3).toList());
    final src = StudySource([(id: d.id, folder: false)]);
    var s = store.startSession(src, StudyMode.cards, const StudySettings());
    s = rateCard(s, true);
    store.saveSession(s);

    app.openFlashcards();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Continue where you were'), findsOneWidget);
    expect(find.text('Flashcards · 1 of 3'), findsOneWidget);

    // continue: the saved state, not a new round
    await tester.tap(find.text('Lektion 1'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Continue where you were'), findsOneWidget);

    // restart asks first, then replaces only this round
    await tester.tap(find.byTooltip('Restart'));
    await tester.pumpAndSettle();
    expect(find.text('Restart this round?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Restart'));
    await tester.pumpAndSettle();
    expect(find.text('0 / 3'), findsOneWidget);
    expect(store.sessions(), hasLength(1));
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Flashcards · 0 of 3'), findsOneWidget);

    // end: short confirmation, the deck stays
    await tester.tap(find.byTooltip('Lektion 1 – Flashcards: end study round'));
    await tester.pumpAndSettle();
    expect(find.text('End study round?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'End'));
    await tester.pumpAndSettle();
    expect(store.sessions(), isEmpty);
    expect(find.text('Continue where you were'), findsNothing);
    expect(store.get(app.notebookId!, d.id)!.cards, hasLength(3));
  });

  testWidgets('the deck page offers "Continue" on a mode with a round',
      (tester) async {
    await start(tester);
    final d = seedDeck('Lektion 1', pairs4);
    store.saveSession(store.startSession(
        StudySource([(id: d.id, folder: false)]), StudyMode.write,
        const StudySettings()));
    await openDeck(tester, 'Lektion 1');
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('tick several sets and a folder: one round over all of them',
      (tester) async {
    await start(tester);
    final f = store.createFolder(app.notebookId!, null, 'Ordner');
    final inFolder = store.createDeck(app.notebookId!, f.id, 'Im Ordner');
    store.saveCards(inFolder, [
      const FlashCard(id: 'x', front: 'x-f', back: 'x-b'),
      const FlashCard(id: 'y', front: 'y-f', back: 'y-b'),
    ]);
    seedDeck('Zwei', pairs4.take(2).toList());
    seedDeck('Drei', pairs4.take(3).toList());
    app.openFlashcards();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-bar')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('select-Ordner')));
    await tester.tap(find.byKey(const ValueKey('select-Zwei')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    expect(find.text('decks selected'), findsOneWidget);
    expect(find.text('2'), findsOneWidget); // 'Ordner' holds one set, plus 'Zwei'
    await tester.tap(find.byKey(const ValueKey('study-cards')));
    await tester.pumpAndSettle();

    final saved = onlyRound();
    expect(saved.session.cards, hasLength(4)); // 2 in folder + 2
    expect(saved.parentId, isNull);
    expect(saved.source!.items.map((i) => i.id).toSet(), {f.id,
        store.children(app.notebookId!, null).firstWhere((i) => i.name == 'Zwei').id});
    expect(find.text('2 decks'), findsOneWidget);
    expect(find.text('0 / 4'), findsOneWidget);
    // sessions never appear as collection items
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Zwei'), findsOneWidget);
  });

  testWidgets('read-only learning does not save the round', (tester) async {
    await start(tester, openPage: false);
    final d = seedDeck('D', pairs4);
    final session = store.startSession(
        StudySource([(id: d.id, folder: false)]), StudyMode.cards,
        const StudySettings());
    await tester.pumpWidget(MaterialApp(
        theme: onoteTheme(Brightness.light),
        home: Scaffold(
            body: StudyView(
                store: store,
                session: session,
                saved: null,
                persist: false,
                onExit: () {},
                onRestart: () {}))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rate-right')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
    expect(store.sessions(), isEmpty);
  });
}
