// The two-column navigator's state layer: remembered per-section pages, Home,
// and the layout state the shell memoises on.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/state/page_protection.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  /// Two sections, three pages each.
  Future<(Repository, Directory, AppState)> fixture(String name) async {
    final tmp = Directory.systemTemp.createTempSync(name);
    final repo = await Repository.openAt(tmp);
    final nb = await repo.createNotebook('Nav');
    final app = AppState(repo)..notebookId = nb.id;
    app.reloadNodes();
    final secA = app.nodes.firstWhere((n) => n.kind == NodeKind.section).id;
    final secB = app.importNode(
        nb.id, TreeNode(kind: NodeKind.section, title: 'B', position: 'a2'));
    for (final (sec, label) in [(secA, 'A'), (secB.id, 'B')]) {
      for (var i = 0; i < 3; i++) {
        final node = app.importNode(
            nb.id,
            TreeNode(
                kind: NodeKind.page,
                parentId: sec,
                title: '$label$i',
                position: 'a${(100 + i).toString().padLeft(10, '0')}'));
        app.importPage(nb.id, node.id, [], PageProps());
      }
    }
    app.reloadNodes();
    return (repo, tmp, app);
  }

  void cleanup(Repository repo, Directory tmp) {
    repo.dispose();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  }

  TreeNode byTitle(AppState app, String t) =>
      app.nodes.firstWhere((n) => n.title == t);

  test('deleting pages stays in the section and prefers the next neighbour',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_delete_');
    addTearDown(() => cleanup(repo, tmp));
    final b0 = byTitle(app, 'B0');
    final b1 = byTitle(app, 'B1');
    final b2 = byTitle(app, 'B2');
    await app.selectPage(b1.id);
    await app.deleteNode(b1.id);
    expect(app.pageId, b2.id);
    expect(app.activeSectionId, b0.parentId);
    await app.deleteNode(b2.id);
    expect(app.pageId, b0.id);
    await app.deleteNode(b0.id);
    expect(app.pageId, isNull);
    expect(app.activeSectionId, b0.parentId);
    expect(app.blocks, isEmpty);
  });

  test('Ctrl+Z brings back a deleted page, and a deleted section with its pages',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_undo_delete_');
    addTearDown(() => cleanup(repo, tmp));
    final b1 = byTitle(app, 'B1');
    await app.selectPage(b1.id);
    await app.deleteNode(b1.id);
    expect(app.node(b1.id), isNull);
    expect(app.canUndo, isTrue);
    app.undo();
    await pumpEventQueue();
    expect(app.node(b1.id), isNotNull);
    expect(app.pageId, b1.id, reason: 'the restored page is opened');

    final sectionB = b1.parentId!;
    await app.deleteNode(sectionB);
    expect(app.node(sectionB), isNull);
    app.undo();
    await pumpEventQueue();
    expect(app.node(sectionB), isNotNull);
    expect(app.pagesOf(sectionB).map((n) => n.title), ['B0', 'B1', 'B2']);
  });

  test('Ctrl+Z takes back a new page, section or group; Ctrl+Y brings it again',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_undo_create_');
    addTearDown(() => cleanup(repo, tmp));
    final b1 = byTitle(app, 'B1').id;
    await app.selectPage(b1);

    Future<void> step(void Function() f) async {
      f();
      await pumpEventQueue();
    }

    final before = app.nodes.map((n) => n.id).toSet();
    await app.addPage();
    final page = app.pageId!;
    expect(before.contains(page), isFalse);
    await step(app.undo);
    expect(app.node(page), isNull);
    expect(app.pageId, isNot(page));
    expect(app.canRedo, isTrue);
    await step(app.redo);
    expect(app.node(page), isNotNull);
    expect(app.pageId, page, reason: 'the page brought back is opened');
    await step(app.undo);
    expect(app.node(page), isNull);

    await app.addSection();
    final section = app.sectionOf(app.pageId)!;
    await step(app.undo);
    expect(app.node(section), isNull, reason: 'the section, with its page');

    app.addSectionGroup();
    final group = app.nodes
        .firstWhere((n) => n.kind == NodeKind.sectionGroup)
        .id;
    await step(app.undo);
    expect(app.node(group), isNull);
    await step(app.redo);
    expect(app.node(group), isNotNull);
  });

  test('Duplicate copies a page or a section, and Ctrl+Z takes it back',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_duplicate_');
    addTearDown(() => cleanup(repo, tmp));
    final a1 = byTitle(app, 'A1');
    app.importPage(app.notebookId!, a1.id, [
      Block(type: BlockType.text, x: 1, y: 2, content: {'text': 'hello'})
    ], PageProps(background: 'ruled'));

    await app.duplicateNode(a1.id);
    final copy = byTitle(app, 'A1 (2)');
    expect(app.pagesOf(a1.parentId!).map((p) => p.title),
        ['Untitled page', 'A0', 'A1', 'A1 (2)', 'A2']);
    expect(app.pageId, copy.id);
    expect(app.blocks.single.content['text'], 'hello');
    expect(app.pageProps.background, 'ruled');
    app.undo();
    await pumpEventQueue();
    expect(app.node(copy.id), isNull, reason: 'Ctrl+Z bins the copy');

    final sectionB = byTitle(app, 'B0').parentId!;
    await app.duplicateNode(sectionB);
    final sectionCopy = app.nodes
        .firstWhere((n) => n.kind == NodeKind.section && n.title == 'B (2)');
    expect(app.pagesOf(sectionCopy.id).map((p) => p.title), ['B0', 'B1', 'B2']);
    expect(app.pagesOf(sectionB).length, 3, reason: 'the original stays');
  });

  test('a page with its own passcode is not offered for duplication',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_duplicate_lock_');
    addTearDown(() => cleanup(repo, tmp));
    final a1 = byTitle(app, 'A1');
    expect(app.canDuplicate(a1.id), isTrue);
    app.protectNode(a1.id, '1234', UnlockPolicy.values.first);
    expect(app.canDuplicate(a1.id), isFalse);
    expect(app.canDuplicate(a1.parentId!), isFalse,
        reason: 'its section would copy it out unlocked');
  });

  test('a new page keeps the lines and width of the page it follows',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_paper_');
    addTearDown(() => cleanup(repo, tmp));
    await app.selectPage(byTitle(app, 'A0').id);
    app.setBackground('grid');
    app.pageProps
      ..gridSize = 30
      ..pageWidth = 900;
    await app.addPage();
    expect(app.pageProps.background, 'grid');
    expect(app.pageProps.gridSize, 30);
    expect(app.pageProps.pageWidth, 900);
    await app.flushSave();
  });

  test('Move to group ▸ New group puts a group where the section stood',
      () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_new_group_');
    addTearDown(() => cleanup(repo, tmp));
    final sectionB = byTitle(app, 'B0').parentId!;
    final position = app.node(sectionB)!.position;
    app.addSectionGroup(); // leaves a Ctrl+Z behind for "made a group"
    app.moveSectionToNewGroup(sectionB);
    final group = app.node(app.node(sectionB)!.parentId)!;
    expect(group.kind, NodeKind.sectionGroup);
    expect(group.position, position);
    expect(app.pagesOf(sectionB).length, 3);
    app.undo();
    await pumpEventQueue();
    expect(app.node(sectionB), isNotNull,
        reason: 'Ctrl+Z must not bin the new group with the section in it');
  });

  test('an edit after a delete is what Ctrl+Z takes back', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_undo_order_');
    addTearDown(() => cleanup(repo, tmp));
    final a1 = byTitle(app, 'A1');
    await app.selectPage(byTitle(app, 'B1').id);
    await app.deleteNode(a1.id);
    app.pushUndo(); // any page edit records this first
    app.undo();
    await pumpEventQueue();
    expect(app.node(a1.id), isNull,
        reason: 'the edit is undone, the deletion stays in the bin');
  });

  test('deleting another page preserves the current page', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_delete_other_');
    addTearDown(() => cleanup(repo, tmp));
    final page = byTitle(app, 'B1');
    await app.selectPage(page.id);
    await app.deleteNode(byTitle(app, 'A1').id);
    expect(app.pageId, page.id);
    expect(app.activeSectionId, page.parentId);
  });

  test('browsing sections never loses your place', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    // The old activateSection jumped to the FIRST page every time, so merely
    // looking at another section threw away where you were in it.
    final (repo, tmp, app) = await fixture('onote_nav_place_');
    addTearDown(() => cleanup(repo, tmp));

    final a2 = byTitle(app, 'A2');
    final secA = a2.parentId!;
    final secB = byTitle(app, 'B0').parentId!;

    await app.selectPage(a2.id); // deep in section A
    await app.activateSection(secB); // look at B…
    expect(app.node(app.pageId)?.parentId, secB);
    await app.activateSection(secA); // …and come back
    expect(app.pageId, a2.id,
        reason: 'must return to the page you were on, not the first page');
  });

  test('a never-visited section still opens its first page', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_first_');
    addTearDown(() => cleanup(repo, tmp));
    final secB = byTitle(app, 'B0').parentId!;
    await app.activateSection(secB);
    expect(app.node(app.pageId)?.parentId, secB);
    expect(app.node(app.pageId)?.title, 'B0');
  });

  test('a remembered page that was deleted falls back safely', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_gone_');
    addTearDown(() => cleanup(repo, tmp));

    final b1 = byTitle(app, 'B1');
    final secB = b1.parentId!;
    final secA = byTitle(app, 'A0').parentId!;
    await app.selectPage(b1.id); // remember B1 for section B
    await app.activateSection(secA);
    await app.deleteNode(b1.id); // the remembered page is now gone
    await app.activateSection(secB);
    expect(app.node(app.pageId)?.parentId, secB,
        reason: 'a dangling memory must fall back, not crash or no-op');
  });

  test('Home is a springboard: selecting any page leaves it', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_home_');
    addTearDown(() => cleanup(repo, tmp));

    await app.selectPage(byTitle(app, 'A0').id);
    app.openHome();
    expect(app.navHome, isTrue);
    // activeSectionId stays a REAL section while Home is up — Home is a
    // boolean beside it, so study scoping and exam plans never see a
    // sentinel id.
    expect(app.node(app.activeSectionId!)?.kind, NodeKind.section);

    await app.selectPage(byTitle(app, 'B2').id);
    expect(app.navHome, isFalse,
        reason: 'going somewhere returns the pane to that somewhere');
  });

  test('layout state persists and clamps', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_layout_');
    addTearDown(() => cleanup(repo, tmp));

    app.setNavSectionsW(500); // beyond the clamp
    app.setNavPagesW(10);
    app.toggleNavCollapsed();
    expect(app.navSectionsW, 220);
    expect(app.navPagesW, 80);
    expect(repo.getSetting('navSectionsW'), 220);
    expect(repo.getSetting('navPagesW'), 80);
    expect(repo.getSetting('navCollapsed'), true);
  });

  test('folded pages and groups stay folded after a restart', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final (repo, tmp, app) = await fixture('onote_nav_fold_');
    addTearDown(() => cleanup(repo, tmp));

    final a0 = byTitle(app, 'A0').id;
    final a1 = byTitle(app, 'A1').id;
    app.togglePageCollapsed(a0);
    app.togglePageCollapsed(a1);
    app.togglePageCollapsed(a1); // unfolded again: must not come back folded
    app.toggleGroupCollapsed('group-1');

    final reopened = AppState(repo);
    await reopened.init();
    expect(reopened.collapsedPages, {a0});
    expect(reopened.collapsedGroups, {'group-1'});
  });

  test('collapse and expand both bump navRevision', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    // The navigator memo keys on this counter; lengths can alias (one
    // collapse + one expand between frames looks unchanged), a counter can't.
    final (repo, tmp, app) = await fixture('onote_nav_rev_');
    addTearDown(() => cleanup(repo, tmp));

    final before = app.navRevision;
    app.togglePageCollapsed(byTitle(app, 'A0').id);
    app.togglePageCollapsed(byTitle(app, 'A0').id);
    expect(app.navRevision, greaterThan(before + 1));
  });
}
