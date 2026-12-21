import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/flashcards_page.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/flashcards/study_source.dart';
import 'package:openote/flashcards/ui/flow_editor.dart';
import 'package:openote/flashcards/ui/study_view.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/theme/onote_theme.dart';

import '../support/sqlite.dart';

void main() {
  setUpAll(() => expect(initSqliteForTests(), isTrue));

  late Directory directory;
  late AppState app;
  late Repository repo;
  late String nb;
  late FlashcardItem deck;

  Future<void> start(WidgetTester tester) async {
    await tester.runAsync(() async {
      directory = Directory.systemTemp.createTempSync('onote_flow_page_');
      repo = await Repository.openAt(directory);
      nb = (await repo.createNotebook('Mein Buch')).id;
      app = AppState(repo)..notebookId = nb;
      deck = app.flashcards.createDeck(nb, null, 'Lektion 8');
      app.flashcards.saveCards(deck, [
        for (var i = 0; i < 6; i++)
          FlashCard(id: 'c$i', front: 'vorn$i', back: 'hinten$i')
      ]);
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
    app.openFlashcards();
    await tester.pumpWidget(MaterialApp(
        theme: onoteTheme(Brightness.light),
        home: Scaffold(body: FlashcardsPage(app: app))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
  }

  Future<void> createFlow(WidgetTester tester, {String name = 'Mix'}) async {
    await tester.tap(find.byKey(const ValueKey('create-flow')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('flow-name')), name);
    await tester.enterText(find.byKey(const ValueKey('flow-count')), '4');
    final editor = find.byType(FlowEditor);
    await tester.tap(find.descendant(of: editor, matching: find.text('Mein Buch')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: editor, matching: find.textContaining('Lektion 8')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Whole deck'));
    await tester.pumpAndSettle();
    expect(find.text('Sources · 6 cards'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('flow-save')));
    await tester.pumpAndSettle();
  }

  testWidgets('Start shows "Your flows"; a flow is created from a deck',
      (tester) async {
    await start(tester);
    expect(find.text('Your flows'), findsOneWidget);
    await createFlow(tester);
    final flow = app.flows.list().single;
    expect(flow.name, 'Mix');
    expect(flow.cards.length, 4);
    expect(find.text('Mix'), findsOneWidget);
    expect(find.text('4 cards'), findsOneWidget);
    expect(find.byKey(ValueKey('flow-${flow.id}-cards')), findsOneWidget);
    expect(find.byKey(ValueKey('flow-${flow.id}-write')), findsOneWidget);
    expect(find.byKey(ValueKey('flow-${flow.id}-choice')), findsOneWidget);
    // not a tile of the collection
    await tester.tap(find.text('Collection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mein Buch').last);
    await tester.pumpAndSettle();
    expect(find.text('Mix'), findsNothing);
    expect(find.text('Lektion 8'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('too few cards: the dialog stays open with the reason',
      (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const ValueKey('create-flow')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('flow-name')), 'Groß');
    await tester.enterText(find.byKey(const ValueKey('flow-count')), '50');
    final editor = find.byType(FlowEditor);
    await tester.tap(find.descendant(of: editor, matching: find.text('Mein Buch')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: editor, matching: find.textContaining('Lektion 8')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Whole deck'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('flow-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('flow-error')), findsOneWidget);
    expect(find.text('Not enough cards in the sources.'), findsOneWidget);
    expect(app.flows.list(), isEmpty);
  });

  testWidgets('a round starts from the tile and is saved below the flow',
      (tester) async {
    await start(tester);
    await createFlow(tester);
    final flow = app.flows.list().single;
    await tester.tap(find.byKey(ValueKey('flow-${flow.id}-cards')));
    await tester.pumpAndSettle();
    expect(find.byType(StudyView), findsOneWidget);
    final rounds = app.flashcards.sessions();
    expect(rounds.single.parentId, flow.id);
    expect(rounds.single.session.cards.length, 4);
    expect(rounds.single.source!.flowId, flow.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reshuffle warns when a round has progress, then replaces',
      (tester) async {
    await start(tester);
    await createFlow(tester);
    final flow = app.flows.list().single;
    final before = {for (final c in flow.cards) c.id};
    var s = app.flows.startSession(flow, StudyMode.cards, const StudySettings());
    s = rateCard(s, true);
    app.flashcards.saveSession(s);
    await tester.pumpAndSettle();
    app.openFlashcards();
    await tester.tap(find.text('Collection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('flow-reshuffle-${flow.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Replace selection?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect({for (final c in app.flows.get(flow.id)!.cards) c.id}, before);
    expect(app.flashcards.sessions(), hasLength(1));

    await tester.tap(find.byKey(ValueKey('flow-reshuffle-${flow.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    final after = app.flows.get(flow.id)!.cards;
    expect(after.length, 4);
    expect(after.where((c) => before.contains(c.id)).length, 2,
        reason: '6 cards, 4 chosen: only 2 were not in the old selection');
    expect(app.flashcards.sessions(), isEmpty);
  });

  testWidgets('reshuffle without progress needs no question', (tester) async {
    await start(tester);
    await createFlow(tester);
    final flow = app.flows.list().single;
    await tester.tap(find.byKey(ValueKey('flow-reshuffle-${flow.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Replace selection?'), findsNothing);
    expect(app.flows.get(flow.id)!.lastRun, isNotNull);
  });

  testWidgets('a flow can be deleted after a question', (tester) async {
    await start(tester);
    await createFlow(tester);
    final flow = app.flows.list().single;
    await tester.tap(find.byKey(ValueKey('flow-delete-${flow.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Delete flow?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(app.flows.list(), isEmpty);
    expect(app.flashcards.get(nb, deck.id), isNotNull);
  });

  testWidgets('a flow round in "Continue" restarts on the flow copy',
      (tester) async {
    await start(tester);
    await createFlow(tester);
    final flow = app.flows.list().single;
    var s = app.flows.startSession(flow, StudyMode.write, const StudySettings());
    s = rateCard(s, true);
    app.flashcards.saveSession(s);
    app.openFlashcards();
    await tester.tap(find.text('Collection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Continue where you were'), findsOneWidget);
    expect(find.textContaining('1 of 4'), findsOneWidget);
    await tester.tap(find.byTooltip('Restart'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restart'));
    await tester.pumpAndSettle();
    expect(find.byType(StudyView), findsOneWidget);
    final rounds = app.flashcards.sessions();
    expect(rounds, hasLength(1));
    expect(rounds.single.session.progress, 0);
    expect(rounds.single.parentId, flow.id);
    expect(StudySource.tryFromJson(rounds.single.session.source)!.key,
        'w:${flow.id}');
  });
}
