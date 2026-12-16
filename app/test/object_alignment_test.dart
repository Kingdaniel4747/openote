import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  late Repository repo;
  late Directory tmp;
  late AppState app;
  late Block dragged, other;

  setUp(() async {
    if (!haveSqlite) return;
    tmp = Directory.systemTemp.createTempSync('onote_snap_');
    repo = await Repository.openAt(tmp);
    final nb = await repo.createNotebook('Snap');
    app = AppState(repo)
      ..notebookId = nb.id
      ..spellCheckEnabled = false;
    app.reloadNodes();
    final section = app.importNode(
        nb.id, TreeNode(kind: NodeKind.section, title: 'S', position: 'a0'));
    final page = app.importNode(
        nb.id,
        TreeNode(
            kind: NodeKind.page,
            parentId: section.id,
            title: 'P',
            position: 'a1'));
    app.reloadNodes();
    await app.selectPage(page.id);
    dragged = Block(type: BlockType.image, x: 300, y: 300, w: 100, h: 100);
    other = Block(type: BlockType.image, x: 600, y: 600, w: 100, h: 100);
    app.blocks = [dragged, other];
  });

  tearDown(() {
    if (!haveSqlite) return;
    app.dispose();
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a drag far from its neighbours preserves the exact coordinates', () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    app.select(dragged.id);
    app.dragSelectionBy(17, 26, 1);
    expect(app.alignGuides, isEmpty);
    app.settleSelected();
    expect((dragged.x, dragged.y), (317, 326));
    expect((other.x, other.y), (600, 600));
  });

  test('a nearby edge snaps while dragging and lets go outside the tolerance',
      () {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    app.select(dragged.id);
    app.dragSelectionBy(297, 0, 1);
    expect(app.alignGuides, isNotEmpty);
    expect(dragged.x, 600);
    app.dragSelectionBy(-8, 0, 1);
    expect(app.alignGuides, isEmpty);
    expect(dragged.x, 589);
    app.dragSelectionBy(8, 0, 1);
    app.settleSelected();
    expect(dragged.x, 600);
    expect(app.alignGuides, isEmpty);
    expect((other.x, other.y), (600, 600));
  });
}
