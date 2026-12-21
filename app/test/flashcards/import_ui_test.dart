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
      directory = Directory.systemTemp.createTempSync('onote_fc_import_');
      repo = await Repository.openAt(directory);
      final notebook = await repo.createNotebook('Mein Buch');
      app = AppState(repo)
        ..notebookId = notebook.id
        ..sectionTabsAbovePage = false
        ..spellCheckEnabled = false;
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
    app.openFlashcards();
    await tester.pumpAndSettle();
  }

  Future<void> paste(WidgetTester t, String text) async {
    await t.enterText(find.byKey(const ValueKey('import-text')), text);
    await t.pump();
  }

  testWidgets('Create → Import makes a deck with name, destination and cards',
      (t) async {
    await start(t);
    await t.tap(find.byTooltip('Create'));
    await t.pumpAndSettle();
    await t.tap(find.text('Import'));
    await t.pumpAndSettle();
    expect(find.text('Import vocabulary'), findsOneWidget);
    await paste(t, '{"cards":[{"front":"la rue","back":"die Straße"},'
        '{"front":"le chat","back":"die Katze, der Kater"}]}');
    await t.tap(find.widgetWithText(FilledButton, 'Show preview'));
    await t.pumpAndSettle();
    expect(find.textContaining('2 cards found.', findRichText: true), findsOneWidget);
    // Edit a side in the preview.
    await t.enterText(find.widgetWithText(TextFormField, 'la rue'), 'la rue!');
    await t.enterText(find.byKey(const ValueKey('import-name')), 'Lektion 8');
    await t.tap(find.widgetWithText(FilledButton, 'Add cards'));
    await t.pumpAndSettle();
    final deck = app.flashcards
        .children(app.notebookId!, null)
        .firstWhere((i) => i.name == 'Lektion 8');
    expect([for (final c in deck.cards) (c.front, c.back)],
        [('la rue!', 'die Straße'), ('le chat', 'die Katze, der Kater')]);
    expect(find.byKey(const ValueKey('deck-title')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a refused input stays in the field; the empty name is refused',
      (t) async {
    await start(t);
    await t.tap(find.byTooltip('Create'));
    await t.pumpAndSettle();
    await t.tap(find.text('Import'));
    await t.pumpAndSettle();
    await paste(t, 'just one word');
    await t.tap(find.widgetWithText(FilledButton, 'Show preview'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-error')), findsOneWidget);
    expect(find.text('just one word'), findsOneWidget);
    // Valid text, but no name: stays in the preview with an error.
    await paste(t, '{"cards":[{"front":"a","back":"b"}]}');
    await t.tap(find.widgetWithText(FilledButton, 'Show preview'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Add cards'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-error')), findsOneWidget);
    expect(app.flashcards.children(app.notebookId!, null), isEmpty);
  });

  testWidgets('in a deck the import appends and skips exact duplicates',
      (t) async {
    await start(t);
    final d = app.flashcards.createDeck(app.notebookId!, null, 'Lektion 1');
    app.flashcards.saveCards(d, [
      const FlashCard(id: 'c0', front: 'a', back: 'b'),
    ]);
    app.closeFlashcards();
    await t.pumpAndSettle();
    app.openFlashcards();
    await t.pumpAndSettle();
    await t.tap(find.text('Lektion 1'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Import'));
    await t.pumpAndSettle();
    await paste(t, '{"cards":[{"front":"a","back":"b"},{"front":"c","back":"d"},'
        '{"front":"c","back":"d"}]}');
    await t.tap(find.widgetWithText(FilledButton, 'Show preview'));
    await t.pumpAndSettle();
    expect(find.textContaining('Skip exact duplicate cards (2)'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Add cards'));
    await t.pumpAndSettle();
    final saved = app.flashcards.get(app.notebookId!, d.id)!;
    expect([for (final c in saved.cards) (c.front, c.back)],
        [('a', 'b'), ('c', 'd')]);
    expect(t.takeException(), isNull);
  });

  testWidgets('deck settings offer an export; the collection gear offers ZIP',
      (t) async {
    await start(t);
    await t.tap(find.byTooltip('Your study defaults'));
    await t.pumpAndSettle();
    expect(find.text('Export collection'), findsOneWidget);
    expect(find.text('Import ZIP'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    final d = app.flashcards.createDeck(app.notebookId!, null, 'X');
    app.closeFlashcards();
    await t.pumpAndSettle();
    app.openFlashcards();
    await t.pumpAndSettle();
    await t.tap(find.text(d.name));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Deck settings'));
    await t.pumpAndSettle();
    expect(find.text('Export'), findsOneWidget);
  });
}
