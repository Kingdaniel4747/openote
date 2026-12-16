import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/model/models.dart';
import 'package:openote/canvas/page_canvas.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/theme/onote_theme.dart';
import 'package:openote/ui/app_shell.dart';
import 'package:openote/ui/math_bar.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  late Directory tmp;
  late Repository repo;
  late AppState app;

  setUp(() async {
    if (!haveSqlite) return;
    tmp = Directory.systemTemp.createTempSync('onote_mathrow_');
    repo = await Repository.openAt(tmp);
    final nb = await repo.createNotebook('T');
    app = AppState(repo)
      ..notebookId = nb.id
      ..spellCheckEnabled = false;
    app.reloadNodes();
  });

  tearDown(() {
    if (!haveSqlite) return;
    app.cancelPendingSave();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpShell(WidgetTester tester,
      {List<Block> preseeded = const []}) async {
    final page = app.nodes.firstWhere((n) => n.kind == NodeKind.page);
    if (preseeded.isNotEmpty) {
      app.importPage(app.notebookId!, page.id, preseeded, PageProps());
      app.reloadNodes();
    }
    await app.selectPage(page.id);
    tester.view.physicalSize = const Size(1500, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: onoteTheme(Brightness.light),
      home: AppShell(app: app),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
  }

  testWidgets('a new equation brings up the formula row', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await pumpShell(t);
    app.insertEquation(at: const Offset(200, 200));
    await t.pump();
    await t.pump();
    await t.pumpAndSettle();
    expect(find.byType(MathBar), findsOneWidget);
    app.cancelPendingSave();
  });

  testWidgets('clicking an equation brings up the formula row', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await pumpShell(t, preseeded: [
      Block(type: BlockType.math, x: 200, y: 200, w: 120,
          content: {'latex': 'x^2'}),
    ]);
    expect(find.byType(MathBar), findsNothing);
    final eq = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'MathBlockView');
    await t.tap(eq.first);
    await t.pump();
    await t.pump();
    expect(find.byType(MathBar), findsOneWidget);
    app.cancelPendingSave();
  });

  testWidgets('writing mode shows the formula row too', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await pumpShell(t);
    app.setWritingMode(true);
    await t.pumpAndSettle();
    app.insertEquation(at: const Offset(200, 200));
    await t.pump();
    await t.pump();
    expect(find.byType(MathBar), findsOneWidget);
    app.cancelPendingSave();
  });

  testWidgets('split view: clicking the other half keeps the navigator look',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await pumpShell(t);
    app.setSectionTabsAbovePage(true);
    app.toggleSplitView!();
    final right = find.textContaining('Right ·');
    for (var i = 0; i < 40 && right.evaluate().isEmpty; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(right, findsOneWidget, reason: 'split is open');
    final before = t.getRect(find.byType(PageCanvas).first).top;
    await t.tap(right);
    await t.pumpAndSettle();
    expect(t.getRect(find.byType(PageCanvas).first).top, before,
        reason: 'the section tabs stay, so the pages do not jump');
    app.cancelPendingSave();
  });
}
