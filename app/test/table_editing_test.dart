import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/editor/table_block_view.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

class _NoopRepo implements Repository {
  @override
  Uint8List? getBlob(String notebookId, String hash) => null;

  @override
  final notebooksChanged = ChangeNotifier();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late AppState app;
  late Block table;

  setUp(() {
    final repo = _NoopRepo();
    app = AppState(repo)
      ..notebookId = 'nb'
      ..pageId = 'pg';
    addTearDown(() {
      app.dispose();
      repo.notebooksChanged.dispose();
    });
    table = Block(type: BlockType.table, x: 0, y: 0, content: {
      'cells': [
        ['a', 'b'],
        ['c', 'd'],
      ],
    });
    app.blocks.add(table);
  });

  List<List<String>> cells() => [
        for (final r in table.content['cells'] as List)
          [for (final c in r as List) '$c']
      ];

  Future<void> pump(WidgetTester t) async {
    // The debounced save must not outlive the test.
    addTearDown(app.cancelPendingSave);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            child: ListenableBuilder(
              listenable: app,
              builder: (_, __) => TableBlockView(block: table, app: app),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  Finder field(String text) => find.byWidgetPredicate(
      (w) => w is TextField && w.controller?.text == text);

  testWidgets('a click into a cell puts the caret in THAT cell', (t) async {
    await pump(t);
    app.pendingCaretGlobal = t.getCenter(find.text('d'));
    app.editingBlockId = table.id;
    await pump(t);
    final d = t.widget<TextField>(field('d'));
    expect(d.focusNode!.hasFocus, isTrue);
    expect(app.pendingCaretGlobal, isNull, reason: 'the click is used up');
  });

  testWidgets('Tab in the last cell adds a row and moves into it', (t) async {
    app.editingBlockId = table.id;
    await pump(t);
    await t.tap(field('d'));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(cells(), [
      ['a', 'b'],
      ['c', 'd'],
      ['', ''],
    ]);
    final fields = t.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields[4].focusNode!.hasFocus, isTrue,
        reason: 'the new row\'s first cell');
  });

  testWidgets('right-click in a cell offers rows and columns', (t) async {
    // The desktop menu: a phone's toolbar folds extra items behind "…".
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    app.editingBlockId = table.id;
    await pump(t);
    await t.tapAt(t.getCenter(field('a')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Insert row below'));
    await t.pumpAndSettle();
    expect(cells(), [
      ['a', 'b'],
      ['', ''],
      ['c', 'd'],
    ]);
    await t.tapAt(t.getCenter(field('d')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Delete column'));
    await t.pumpAndSettle();
    expect(cells(), [
      ['a'],
      [''],
      ['c'],
    ]);
  });

  testWidgets('a column border drags without opening the table', (t) async {
    await pump(t);
    expect(app.editingBlockId, isNull);
    final border = find.byKey(const ValueKey('colBorder0'));
    await t.drag(border, const Offset(80, 0));
    await t.pumpAndSettle();
    final w = (table.content['colWidths'] as List).cast<double>();
    expect(w[0], greaterThan(w[1]));
    expect(t.getSize(find.text('a')).width, greaterThan(0));
  });

  testWidgets('Ctrl+Z in a cell undoes the typing, not the table', (t) async {
    app.editingBlockId = table.id;
    await pump(t);
    await t.enterText(field('a'), 'changed');
    await t.pump();
    app.undo();
    await t.pumpAndSettle();
    final tables = app.blocks.where((b) => b.type == BlockType.table);
    expect(tables, hasLength(1));
    expect((tables.single.content['cells'] as List)[0][0], 'a');
  });
}
