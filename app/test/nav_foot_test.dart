import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/theme/onote_theme.dart';
import 'package:openote/ui/sidebar.dart';

import 'support/sqlite.dart';

void main() {
  setUpAll(() => expect(initSqliteForTests(), isTrue));

  testWidgets('Recent and the Recycle bin sit at the foot of the navigator',
      (tester) async {
    late Directory directory;
    late AppState app;
    late Repository repo;
    await tester.runAsync(() async {
      directory = Directory.systemTemp.createTempSync('onote_nav_foot_');
      repo = await Repository.openAt(directory);
      final notebook = await repo.createNotebook('Foot book');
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
      } catch (_) {/* best-effort */}
    });
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: onoteTheme(Brightness.light),
        home: Scaffold(
            body: ListenableBuilder(
                listenable: app,
                builder: (context, _) => Row(children: [Sidebar(app: app)])))));
    await tester.pumpAndSettle();

    final recent = find.byTooltip('Recent');
    final bin = find.byTooltip('Recycle bin');
    expect(recent, findsOneWidget);
    expect(bin, findsOneWidget);
    expect(tester.getTopLeft(recent).dy, greaterThan(600),
        reason: 'the places sit at the bottom of the window');

    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(app.navHome, isTrue);
    await tester.tap(recent);
    await tester.pumpAndSettle();
    expect(app.navHome, isFalse, reason: 'a second tap goes back');

    await tester.tap(bin);
    await tester.pumpAndSettle();
    expect(find.text('Nothing deleted.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(990, 10));
    await tester.pumpAndSettle();

    // Right-click on the blank part of a list makes something there.
    Future<void> rightClick(Offset at) async {
      await tester.tapAt(at, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
    }

    final pageRow = find.text('Only page').last;
    final pages = app.pagesOf(app.activeSection!.id).length;
    await rightClick(tester.getBottomLeft(pageRow) + const Offset(4, 120));
    await tester.tap(find.widgetWithText(MenuItemButton, 'New page'));
    await tester.pumpAndSettle();
    expect(app.pagesOf(app.activeSection!.id).length, pages + 1);

    // Dragged into the blank part under a list: it goes to the end.
    Future<void> dragToBlank(Finder row) async {
      final start = tester.getCenter(row);
      final drag = await tester.startGesture(start);
      await drag.moveTo(start + const Offset(0, 20));
      await tester.pump();
      await drag.moveTo(tester.getBottomLeft(row) + const Offset(4, 200));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
    }

    await dragToBlank(find.text('Only page').last);
    expect(app.pagesOf(app.activeSection!.id).last.title, 'Only page');

    final sectionRow = find.text('Only section').last;
    await rightClick(tester.getBottomLeft(sectionRow) + const Offset(4, 120));
    expect(find.text('New section group'), findsWidgets);
    await tester.tap(find.widgetWithText(MenuItemButton, 'New section'));
    await tester.pumpAndSettle();
    expect(app.nodes.where((n) => n.kind == NodeKind.section).length, 2);

    await dragToBlank(find.text('Only section').last);
    expect(
        app.nodes.where((n) => n.kind == NodeKind.section).last.title,
        'Only section');

    // A row keeps its own menu.
    await rightClick(tester.getCenter(find.text('Only section').last));
    expect(find.widgetWithText(MenuItemButton, 'New section group'),
        findsNothing);
    expect(tester.takeException(), isNull);
    await tester.runAsync(app.flushSave);
    app.cancelPendingSave();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
