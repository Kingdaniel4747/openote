import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_math_fork/flutter_math.dart';
import 'package:openote/canvas/canvas_controller.dart';
import 'package:openote/canvas/media_drop.dart';
import 'package:openote/math/math_view.dart';
import 'package:openote/editor/live_markdown_controller.dart';
import 'package:openote/export/md_common.dart' show markdownInline;
import 'package:openote/markdown/md_render.dart' show inlineHighlightColour;
import 'package:openote/markdown/md_syntax.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/app_shell.dart' show redoInFocusedField;

class _NoopRepo implements Repository {
  @override
  final notebooksChanged = ChangeNotifier();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  mathCacheTests();
  revealTests();
  colourFlickTests();
  highlightColourTests();
  group('a picture in the text (C11)', () {
    const ref = '![](sha256:abc)';
    TextEditingValue at(String text, int caret) => TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: caret));

    test('Backspace just after a picture takes all of it', () {
      final c = LiveMarkdownController(text: '', dark: false);
      final out = c.imageAwareDelete(at('a\n$ref\nb', 2 + ref.length + 1),
          forward: false)!;
      expect(out.text, 'a\nb');
      expect(out.selection.baseOffset, 2);
    });

    test('Delete just before a picture takes all of it', () {
      final c = LiveMarkdownController(text: '', dark: false);
      expect(c.imageAwareDelete(at('a\n$ref', 1), forward: true)!.text, 'a');
    });

    test('ordinary text is left to the usual delete', () {
      final c = LiveMarkdownController(text: '', dark: false);
      expect(c.imageAwareDelete(at('ab\ncd', 4), forward: false), isNull);
    });
  });

  group('grouping (C13)', () {
    late AppState app;
    late Block ink, box, other;
    setUp(() {
      final repo = _NoopRepo();
      app = AppState(repo)
        ..notebookId = 'nb'
        ..pageId = 'pg';
      addTearDown(() {
        app.cancelPendingSave();
        app.dispose();
        repo.notebooksChanged.dispose();
      });
      ink = Block(type: BlockType.ink, x: 0, y: 0, content: {'strokes': []});
      box = Block(type: BlockType.text, x: 50, y: 0, content: {'text': 'x'});
      other = Block(type: BlockType.text, x: 90, y: 0, content: {'text': 'y'});
      app.blocks.addAll([ink, box, other]);
    });

    test('a click on one grouped thing selects the whole group', () {
      app.selectMany([ink.id, box.id]);
      expect(app.canGroupSelection, isTrue);
      app.groupSelected();
      app.select(null);
      app.select(box.id);
      expect(app.selectedIds, {ink.id, box.id});
      app.select(other.id);
      expect(app.selectedIds, {other.id});
    });

    test('ungroup, and undo brings the group back', () {
      app.selectMany([ink.id, box.id]);
      app.groupSelected();
      app.ungroupSelected();
      app.select(box.id);
      expect(app.selectedIds, {box.id});
      app.undo();
      final b = app.blocks.firstWhere((b) => b.id == box.id);
      expect(b.content['group'], isNotNull);
    });
  });

  testWidgets('Ctrl+Y redoes in a name field (C15)', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final c = TextEditingController();
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: TextField(controller: c, autofocus: true))));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'New');
    await t.pump(const Duration(seconds: 1));
    await t.enterText(find.byType(TextField), 'New name');
    await t.pump(const Duration(seconds: 1));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
    expect(c.text, 'New');
    redoInFocusedField();
    await t.pump();
    expect(c.text, 'New name');
  });

  testWidgets('an SVG drawing becomes a picture (C12)', (t) async {
    final svg = utf8.encode('<svg xmlns="http://www.w3.org/2000/svg" '
        'width="20" height="10"><rect width="20" height="10" fill="red"/></svg>');
    final png = await t.runAsync(() => svgToPng(Uint8List.fromList(svg)));
    expect(png, isNotNull);
    expect(png!.sublist(1, 4), utf8.encode('PNG'));
    expect(await t.runAsync(() => svgToPng(Uint8List.fromList([1, 2]))),
        isNull);
  });
}

void mathCacheTests() {
  testWidgets('an unchanged equation is not parsed again (C16)', (t) async {
    late StateSetter rebuild;
    var tex = r'\frac{1}{2}';
    await t.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (_, set) {
        rebuild = set;
        return OnoteMath(tex, textStyle: const TextStyle(fontSize: 14));
      }),
    ));
    final first = t.widget(find.byType(Math));
    rebuild(() {});
    await t.pump();
    expect(identical(t.widget(find.byType(Math)), first), isTrue);
    rebuild(() => tex = r'\frac{1}{3}');
    await t.pump();
    expect(identical(t.widget(find.byType(Math)), first), isFalse);
  });
}

void revealTests() {
  test('the page scrolls just enough to show a caret below the window (C7)',
      () {
    final c = CanvasController()
      ..viewport = const Size(800, 600)
      ..globalToViewport = (g) => g;
    addTearDown(c.dispose);
    c.reveal(const Offset(100, 300));
    expect(c.offset, Offset.zero, reason: 'already visible: no movement');
    c.reveal(const Offset(100, 590), height: 20);
    expect(c.offset.dy, closeTo(-(590 + 20 + 48 - 600), 0.01));
  });
}

void colourFlickTests() {
  test('Ctrl+Shift+C flicks between the last two colours (D7)', () {
    final repo = _NoopRepo();
    final app = AppState(repo)
      ..notebookId = 'nb'
      ..pageId = 'pg';
    addTearDown(() {
      app.cancelPendingSave();
      app.dispose();
      repo.notebooksChanged.dispose();
    });
    final box = Block(type: BlockType.text, x: 0, y: 0, content: {'text': 'w'});
    app.blocks.add(box);
    final c = TextEditingController(text: 'w');
    addTearDown(c.dispose);
    app.setActiveEditor(c, box, 'text');
    void selectWord() {
      final i = c.text.indexOf('w');
      c.selection = TextSelection(baseOffset: i, extentOffset: i + 1);
    }

    selectWord();
    app.applyTextColor('2255AA'); // blue, after the default red
    expect(c.text, '{{#2255AA w}}');
    selectWord();
    app.toggleTextColor();
    expect(c.text, '{{#C63838 w}}', reason: 'the colour before');
    selectWord();
    app.toggleTextColor();
    expect(c.text, '{{#2255AA w}}', reason: 'and back');
    expect(app.lastColor, '2255AA');
  });
}

void highlightColourTests() {
  group('highlight in any colour (D8)', () {
    late AppState app;
    late TextEditingController c;
    setUp(() {
      final repo = _NoopRepo();
      app = AppState(repo)
        ..notebookId = 'nb'
        ..pageId = 'pg';
      addTearDown(() {
        app.cancelPendingSave();
        app.dispose();
        repo.notebooksChanged.dispose();
      });
      final box =
          Block(type: BlockType.text, x: 0, y: 0, content: {'text': 'w'});
      app.blocks.add(box);
      c = TextEditingController(text: 'w');
      addTearDown(c.dispose);
      app.setActiveEditor(c, box, 'text');
    });
    void selectWord() {
      final i = c.text.indexOf('w');
      c.selection = TextSelection(baseOffset: i, extentOffset: i + 1);
    }

    test('the picker highlights and re-highlights without nesting', () {
      selectWord();
      app.applyHighlightColor('A0E0FF');
      expect(c.text, '{{=A0E0FF w}}');
      selectWord();
      app.applyHighlightColor('FFC0C0');
      expect(c.text, '{{=FFC0C0 w}}');
      expect(app.lastHighlight, 'FFC0C0');
    });

    test('the button toggles in the last colour, text colour untouched', () {
      app.lastHighlight = 'A0E0FF';
      selectWord();
      app.applyTextColor('2255AA');
      selectWord();
      app.toggleHighlight();
      expect(c.text, '{{#2255AA {{=A0E0FF w}}}}',
          reason: 'a word can carry both');
      selectWord();
      app.toggleHighlight();
      expect(c.text, '{{#2255AA w}}', reason: 'second press takes it off');
      expect(app.lastColor, '2255AA');
    });

    test('a plain ==yellow== highlight still toggles off as before', () {
      c.text = '==w==';
      selectWord();
      app.toggleHighlight();
      expect(c.text, 'w');
    });

    test('the grammar reads it, and dark mode softens it', () {
      final m = classifyInline(mdInlineRe.firstMatch('a {{=A0E0FF b}} c')!);
      expect(m.kind, MdInline.highlightColour);
      expect(m.inner, 'b');
      expect(m.target, 'A0E0FF');
      expect(inlineHighlightColour('A0E0FF', false).a, 1.0);
      expect(inlineHighlightColour('A0E0FF', true).a, lessThan(1.0));
    });

    test('Markdown export keeps it as a plain highlight', () {
      expect(markdownInline('a {{=A0E0FF b}} c'), 'a ==b== c');
    });
  });
}
