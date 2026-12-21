import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/flashcards_page.dart';
import 'package:openote/flashcards/learning.dart';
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

  Future<void> start(WidgetTester tester) async {
    await tester.runAsync(() async {
      directory = Directory.systemTemp.createTempSync('onote_fc_page_');
      repo = await Repository.openAt(directory);
      final notebook = await repo.createNotebook('Mein Buch');
      app = AppState(repo)
        ..notebookId = notebook.id
        ..sectionTabsAbovePage = false
        ..spellCheckEnabled = false;
      app.reloadNodes();
      final section = app.nodes.firstWhere((n) => n.kind == NodeKind.section);
      app.renameNode(section.id, 'Only section');
      app.renameNode(app.pagesOf(section.id).first.id, 'Only page');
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
    tester.view.physicalSize = const Size(1200, 800);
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

  testWidgets('button opens the page in the current book; folders appear',
      (tester) async {
    await start(tester);
    expect(find.text('No decks yet'), findsNothing);
    await tester.tap(find.text('Flashcards'));
    await tester.pumpAndSettle();
    expect(app.flashcardsOpen, isTrue);
    expect(app.flashcardsNotebookId, app.notebookId);
    expect(find.text('No decks yet'), findsOneWidget);
    expect(find.text('Mein Buch'), findsWidgets);

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Französisch');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.text('Französisch'), findsOneWidget);
    expect(find.text('No decks yet'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('choosing a page closes the flashcards', (tester) async {
    await start(tester);
    await tester.tap(find.text('Flashcards'));
    await tester.pumpAndSettle();
    expect(app.flashcardsOpen, isTrue);
    await tester.tap(find.text('Only page').last);
    await tester.pumpAndSettle();
    expect(app.flashcardsOpen, isFalse);
    expect(find.text('No decks yet'), findsNothing);
  });

  testWidgets('narrow width: no overflow; new deck opens with its count',
      (tester) async {
    await start(tester);
    tester.view.physicalSize = const Size(860, 800);
    app.openFlashcards();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Create'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deck'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Lektion 1');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.text('0 cards'), findsOneWidget);
    expect(find.byKey(const ValueKey('deck-title')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // ── Card set page ───────────────────────────────────────────────────────

  FlashcardItem seedDeck(String name, List<(String, String)> pairs) {
    final deck = app.flashcards.createDeck(app.notebookId!, null, name);
    return app.flashcards.saveCards(deck, [
      for (final (i, p) in pairs.indexed)
        FlashCard(id: 'c$i', front: p.$1, back: p.$2)
    ]);
  }

  Future<void> openDeck(WidgetTester tester, String name) async {
    app.closeFlashcards();
    await tester.pumpAndSettle();
    app.openFlashcards();
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  FlashcardItem stored(String id) => app.flashcards.get(app.notebookId!, id)!;

  testWidgets('a new card appears in the list and stays after reopening',
      (tester) async {
    await start(tester);
    final deck = app.flashcards.createDeck(app.notebookId!, null, 'Lektion 1');
    await openDeck(tester, 'Lektion 1');
    expect(find.text('No cards yet'), findsOneWidget);
    expect(find.text('Save'), findsNothing);

    await tester.tap(find.byTooltip('Add card'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('card-front-0')), 'la rue');
    await tester.enterText(
        find.byKey(const ValueKey('card-back-0')), 'die Straße');
    await tester.pump();
    expect(find.text('Save'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);
    expect(stored(deck.id).cards.single.front, 'la rue');

    await openDeck(tester, 'Lektion 1');
    expect(find.text('la rue'), findsOneWidget);
    expect(find.text('die Straße'), findsOneWidget);
    expect(find.text('1 cards'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('edit, reorder and remove cards', (tester) async {
    await start(tester);
    final deck = seedDeck('Lektion 1', [('a', '1'), ('b', '2'), ('c', '3')]);
    await openDeck(tester, 'Lektion 1');

    await tester.enterText(find.byKey(const ValueKey('card-front-0')), 'A!');
    await tester.tap(find.byTooltip('Move card 3 up'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove card 1'));
    await tester.pumpAndSettle();
    // nothing stored before "Save"
    expect(stored(deck.id).cards.map((c) => c.front), ['a', 'b', 'c']);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(stored(deck.id).cards.map((c) => c.front), ['c', 'b']);
    expect(stored(deck.id).cards.map((c) => c.id), ['c2', 'c1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty side is refused with a reason and nothing is saved',
      (tester) async {
    await start(tester);
    final deck = seedDeck('Lektion 1', [('a', '1')]);
    await openDeck(tester, 'Lektion 1');
    await tester.tap(find.byTooltip('Add card'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('card-front-1')), 'x');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Card 2: front and back must both contain text.'),
        findsOneWidget);
    expect(stored(deck.id).cards, hasLength(1));
  });

  testWidgets('deck settings are saved as differences only', (tester) async {
    await start(tester);
    final deck = seedDeck('Lektion 1', [('a', '1')]);
    await openDeck(tester, 'Lektion 1');
    await tester.tap(find.byTooltip('Deck settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Front → back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back → front').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Match upper and lower case'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(stored(deck.id).settings, {'direction': 'back', 'caseSensitive': true});
    expect(stored(deck.id).cards, hasLength(1));
  });

  testWidgets('personal defaults from the gear are stored in the app settings',
      (tester) async {
    await start(tester);
    await tester.tap(find.text('Flashcards'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Your study defaults'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '7');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save defaults'));
    await tester.pumpAndSettle();
    expect(app.flashcardDefaults.testCount, 7);
    expect(repo.getSetting('flashcardDefaults')['testCount'], 7);
    // a deck follows the new default while it has no own value
    final deck = seedDeck('D', [('a', '1')]);
    expect(deck.effectiveSettings(app.flashcardDefaults).testCount, 7);
  });

  testWidgets('cards written from outside (MCP) show up in the open deck',
      (tester) async {
    await start(tester);
    final deck = app.flashcards.createDeck(app.notebookId!, null, 'Lektion 8');
    await openDeck(tester, 'Lektion 8');
    expect(find.text('No cards yet'), findsOneWidget);
    app.flashcards.saveCards(deck,
        [const FlashCard(id: 'c1', front: 'la mesa', back: 'der Tisch')]);
    app.flashcardsChanged();
    await tester.pumpAndSettle();
    expect(find.text('la mesa'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });
}
