import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/theme/onote_theme.dart';
import 'package:openote/ui/app_shell.dart';
import 'package:openote/ui/command_bar.dart';
import 'package:openote/ui/inline_section_strip.dart';
import 'package:openote/ui/object_row.dart';
import 'package:openote/ui/sidebar.dart';

import '../support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  testWidgets('open flashcards hide the page tools, closing brings them back',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    late Directory dir;
    late Repository repo;
    late AppState app;
    await t.runAsync(() async {
      dir = Directory.systemTemp.createTempSync('onote_fc_shell_');
      repo = await Repository.openAt(dir);
      final nb = await repo.createNotebook('T');
      app = AppState(repo)
        ..notebookId = nb.id
        ..sectionTabsAbovePage = true
        ..spellCheckEnabled = false;
      app.reloadNodes();
      await app.selectPage(
          app.nodes.firstWhere((n) => n.kind == NodeKind.page).id);
    });
    addTearDown(() {
      app.cancelPendingSave();
      repo.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    t.view.physicalSize = const Size(1500, 950);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: onoteTheme(Brightness.light), home: AppShell(app: app)));
    await t.pump(const Duration(milliseconds: 900));
    await t.pumpAndSettle();

    bool full(CommandBar b) => !b.titlebarOnly && !b.drawOnly;
    expect(find.byWidgetPredicate((w) => w is CommandBar && full(w)),
        findsOneWidget);
    expect(find.byType(ObjectRow), findsOneWidget);
    final strips = find.byType(InlineSectionStrip).evaluate().length;
    expect(strips, greaterThan(0));

    app.openFlashcards();
    await t.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is CommandBar && full(w)),
        findsNothing);
    expect(find.byType(ObjectRow), findsNothing);
    expect(find.byType(Sidebar), findsOneWidget);
    expect(find.byType(InlineSectionStrip).evaluate().length, lessThan(strips));
    expect(find.byKey(const ValueKey('handwriting-beta')), findsNothing);

    app.closeFlashcards();
    await t.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is CommandBar && full(w)),
        findsOneWidget);
    expect(find.byType(ObjectRow), findsOneWidget);
    expect(find.byKey(const ValueKey('handwriting-beta')), findsWidgets);
    app.cancelPendingSave();
  });
}
