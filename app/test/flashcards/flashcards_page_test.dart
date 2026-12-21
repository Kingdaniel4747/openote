import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcards_page.dart';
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
    expect(find.text('Back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
