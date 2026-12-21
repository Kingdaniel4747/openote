import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flashcard_store.dart';
import 'package:openote/flashcards/learning.dart';
import 'package:openote/ink/ink_storage.dart';
import 'package:openote/model/models.dart';
import 'package:openote/store/notebook_writer.dart' show sha256Hex;
import 'package:openote/store/repository.dart';
import 'package:openote/sync/sync_api.dart';
import 'package:openote/sync/sync_service.dart';

import 'support/sqlite.dart';

/// The server's compare-and-swap rules (rust/onote_server/src/sync.rs), in memory.
class FakeServer {
  int rev = 0;
  final items = <String, ({int rev, String notebook, String kind, String id, String hash, String? data})>{};
  final versions = <String, String>{};
  final blobs = <String, Uint8List>{};

  static String hashOf(String? data) =>
      data == null ? 'deleted' : sha256Hex(Uint8List.fromList(utf8.encode(data)));
}

class FakeApi implements SyncApi {
  FakeApi(this.server);
  final FakeServer server;
  @override
  String? token = 'token';
  @override
  Uri get base => Uri.parse('https://sync.test');

  @override
  Future<({List<RemoteItem> items, int rev, bool more})> changes(int since) async {
    final list = server.items.values.where((i) => i.rev > since).toList()..sort((a, b) => a.rev.compareTo(b.rev));
    return (
      items: [for (final i in list) (rev: i.rev, notebook: i.notebook, kind: i.kind, id: i.id, hash: i.hash, data: i.data)],
      rev: server.rev,
      more: false,
    );
  }

  @override
  Future<List<PushResult>> push(List<PushItem> items) async => [
        for (final i in items)
          () {
            final key = '${i.notebook}/${i.kind}/${i.id}';
            final cur = server.items[key];
            final ok = cur == null || (cur.hash == 'deleted' && i.base == null) || cur.hash == i.base;
            if (!ok) {
              return (
                hash: null,
                conflict: true,
                current: (rev: cur.rev, notebook: cur.notebook, kind: cur.kind, id: cur.id, hash: cur.hash, data: cur.data),
                error: null
              );
            }
            final h = FakeServer.hashOf(i.data);
            if (cur?.data != null) server.versions['$key/${cur!.hash}'] = cur.data!;
            if (cur?.hash != h) {
              server.items[key] = (rev: ++server.rev, notebook: i.notebook, kind: i.kind, id: i.id, hash: h, data: i.data);
            }
            return (hash: h, conflict: false, current: null, error: null);
          }()
      ];

  @override
  Future<String?> version(String notebook, String kind, String id, String hash) async {
    final cur = server.items['$notebook/$kind/$id'];
    if (cur?.hash == hash) return cur!.data;
    return server.versions['$notebook/$kind/$id/$hash'];
  }

  @override
  Future<List<String>> missingBlobs(List<String> hashes) async =>
      hashes.where((h) => !server.blobs.containsKey(h)).toList();

  @override
  Future<void> putBlob(String hash, Uint8List bytes) async => server.blobs[hash] = bytes;

  @override
  Future<Uint8List?> getBlob(String hash) async => server.blobs[hash];

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Device implements SyncHost {
  Device(this.dir, this.repo, FakeServer server, {bool sendChanges = true, bool? sendFlashcards}) {
    sync = SyncService(repo, this,
        stateDir: Directory('${dir.path}/state'),
        apiFactory: (_, __) => FakeApi(server),
        sendChanges: sendChanges,
        sendFlashcards: sendFlashcards);
    sync.onFlashcardsChanged = flashcardsChanged.add;
    cards = FlashcardStore(repo);
  }
  late final FlashcardStore cards;
  final flashcardsChanged = <String>[];
  final Directory dir;
  final Repository repo;
  late final SyncService sync;
  bool busy = false;

  /// [sendChanges] false is the browser view: it only reads.
  static Future<Device> open(FakeServer server, {bool sendChanges = true, bool? sendFlashcards}) async {
    final dir = Directory.systemTemp.createTempSync('onote_sync_');
    final repo = await Repository.openAt(Directory('${dir.path}/notes'));
    final device = Device(dir, repo, server, sendChanges: sendChanges, sendFlashcards: sendFlashcards);
    // Pretend we are signed in.
    device.sync.debugSignIn();
    return device;
  }

  @override
  bool applySyncedPage(String notebookId, String pageId, String json) {
    if (busy) return false;
    repo.applySyncedPage(notebookId, pageId, json);
    return true;
  }

  @override
  void syncedTreeChanged(String notebookId) {}

  NotebookRef notebook(String title) => repo.notebooks.firstWhere((n) => n.title == title);

  void close() {
    sync.dispose();
    repo.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

Block text(String id, String value, int at) =>
    Block(id: id, type: BlockType.text, x: 40, y: 120, w: 200, h: 40, content: {'text': value})..updatedAt = at;

List<String> textsOf(Repository repo, String nb, String page) => [
      for (final b in repo.readPage(nb, page).blocks) b.content['text'] as String,
    ];

void main() {
  late bool haveSqlite;
  setUpAll(() => haveSqlite = initSqliteForTests());

  late FakeServer server;
  late Device laptop;
  late Device desktop;

  setUp(() async {
    if (!haveSqlite) return;
    server = FakeServer();
    laptop = await Device.open(server);
    desktop = await Device.open(server);
  });

  tearDown(() {
    if (!haveSqlite) return;
    laptop.close();
    desktop.close();
  });

  Future<({String nb, String page})> seed() async {
    final s = await laptop.repo.createSeededNotebook('Mathe', sectionTitle: 'Analysis', pageTitle: 'Ableitungen');
    laptop.repo.writePage(s.notebook.id, s.page.id, [text('a', 'f(x)=x²', 1)], PageProps());
    return (nb: s.notebook.id, page: s.page.id);
  }

  test('a notebook written on one device appears on the other', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    expect(desktop.notebook('Mathe').id, s.nb);
    final titles = desktop.repo.loadNodes(s.nb).map((n) => n.title).toSet();
    expect(titles, containsAll(['Analysis', 'Ableitungen']));
    expect(textsOf(desktop.repo, s.nb, s.page), ['f(x)=x²']);
  });

  test('edits on both devices to different blocks are merged', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();

    laptop.repo.writePage(s.nb, s.page, [text('a', 'f(x)=x²', 1), text('b', 'laptop', 5)], PageProps());
    desktop.repo.writePage(s.nb, s.page, [text('a', "f'(x)=2x", 6)], PageProps());
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    await laptop.sync.syncNow();

    expect(textsOf(desktop.repo, s.nb, s.page), unorderedEquals(["f'(x)=2x", 'laptop']));
    expect(textsOf(laptop.repo, s.nb, s.page), unorderedEquals(["f'(x)=2x", 'laptop']));
  });

  test('a deleted block stays deleted on the other device', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    laptop.repo.writePage(s.nb, s.page, [text('a', 'keep', 1), text('b', 'remove me', 1)], PageProps());
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    desktop.repo.writePage(s.nb, s.page, [text('a', 'keep', 1)], PageProps());
    await desktop.sync.syncNow();
    await laptop.sync.syncNow();
    expect(textsOf(laptop.repo, s.nb, s.page), ['keep']);
  });

  test('pictures travel with their page', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4]);
    final hash = laptop.repo.putBlob(s.nb, png, 'image/png');
    laptop.repo.writePage(
        s.nb,
        s.page,
        [Block(id: 'img', type: BlockType.image, x: 40, y: 120, w: 100, h: 100, content: {'blob': hash})..updatedAt = 2],
        PageProps());
    await laptop.sync.syncNow();
    expect(server.blobs[hash], png);
    await desktop.sync.syncNow();
    expect(desktop.repo.getBlob(s.nb, hash), png);
  });

  test('the browser view reads but never sends, and fetches pictures on demand', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 5, 6, 7, 8]);
    final hash = laptop.repo.putBlob(s.nb, png, 'image/png');
    laptop.repo.writePage(
        s.nb,
        s.page,
        [
          text('a', 'f(x)=x²', 1),
          Block(id: 'img', type: BlockType.image, x: 40, y: 200, w: 100, h: 100, content: {'blob': 'sha256:$hash'})
            ..updatedAt = 2,
        ],
        PageProps());
    await laptop.sync.syncNow();

    final browser = await Device.open(server, sendChanges: false);
    addTearDown(browser.close);
    await browser.sync.syncNow();
    expect(browser.repo.readPage(s.nb, s.page).blocks.map((b) => b.id), ['a', 'img']);
    // Only the page text came down; the picture waits until it is shown.
    expect(browser.repo.getBlob(s.nb, hash), isNull);

    // Whatever changes in the browser's store never reaches the server.
    final before = server.rev;
    browser.repo.writePage(s.nb, s.page, [text('a', 'browser', 9)], PageProps());
    await browser.repo.trashNotebook(s.nb);
    await browser.sync.syncNow();
    expect(server.rev, before);

    final browser2 = await Device.open(server, sendChanges: false);
    addTearDown(browser2.close);
    await browser2.sync.syncNow();
    final arrived = <Uint8List>[];
    browser2.sync.fetchFile('sha256:$hash', arrived.add);
    browser2.sync.fetchFile('sha256:$hash', arrived.add); // asked once
    await pumpEventQueue();
    expect(arrived, [png]);
    // Handed over, not copied into the browser's notebook file.
    expect(browser2.repo.getBlob(s.nb, hash), isNull);
    // A file the server does not have is not asked for again and again.
    var missing = 0;
    browser2.sync.fetchFile('sha256:${'0' * 64}', (_) => missing++);
    await pumpEventQueue();
    browser2.sync.fetchFile('sha256:${'0' * 64}', (_) => missing++);
    await pumpEventQueue();
    expect(missing, 0);
  });

  test('the browser view brings handwriting along with its page, but not pictures', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 9, 9, 9, 9]);
    final pic = laptop.repo.putBlob(s.nb, png, 'image/png');
    final ink = InkStorage.persistAll([
      Block(id: 'ink', type: BlockType.ink, x: 0, y: 0, w: 50, h: 50, content: {
        'strokes': [
          Stroke(tool: 'pen', colorHex: '#000000', size: 2, x: [0, 10], y: [0, 10], p: [.5, .5], t: [0, 8]).toJson()
        ]
      })
        ..updatedAt = 1,
    ], (bytes) => laptop.repo.putBlob(s.nb, bytes, 'application/octet-stream'));
    laptop.repo.writePage(
        s.nb,
        s.page,
        [
          ...ink,
          Block(id: 'img', type: BlockType.image, x: 0, y: 99, w: 9, h: 9, content: {'blob': 'sha256:$pic'})
            ..updatedAt = 2,
        ],
        PageProps());
    await laptop.sync.syncNow();

    final browser = await Device.open(server, sendChanges: false);
    addTearDown(browser.close);
    await browser.sync.syncNow();
    final strokes = browser.repo.readPage(s.nb, s.page).blocks.firstWhere((b) => b.id == 'ink').content['strokes'];
    expect(strokes, hasLength(1));
    expect(browser.repo.getBlob(s.nb, pic), isNull);
  });

  test('a busy editor delays the change instead of losing it', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    laptop.repo.writePage(s.nb, s.page, [text('a', 'new', 9)], PageProps());
    await laptop.sync.syncNow();
    desktop.busy = true;
    await desktop.sync.syncNow();
    expect(textsOf(desktop.repo, s.nb, s.page), ['f(x)=x²']);
    desktop.busy = false;
    await desktop.sync.syncNow();
    expect(textsOf(desktop.repo, s.nb, s.page), ['new']);
  });

  test('a notebook deleted on one device goes to the recycle bin on the other', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    await laptop.repo.trashNotebook(s.nb);
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    expect(desktop.repo.notebooks.where((n) => n.id == s.nb), isEmpty);
    expect(desktop.repo.trashedNotebooks.single.id, s.nb);
  });

  test('a second sync with no changes sends nothing', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await seed();
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    final before = server.rev;
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    expect(server.rev, before);
    expect([laptop.sync.status, desktop.sync.status], [SyncStatus.idle, SyncStatus.idle]);
  });

  test('first sync of a notebook both devices already have keeps both sides', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    // Same notebook id and page on both, as after copying the folder with Nextcloud.
    final s = await seed();
    final nodes = laptop.repo.syncNodeRows(s.nb);
    await desktop.repo.createSyncedNotebook(s.nb, 'Mathe');
    for (final row in nodes) {
      desktop.repo.applySyncedNode(s.nb, row);
    }
    desktop.repo.writePage(s.nb, s.page, [text('a', 'f(x)=x²', 1), text('d', 'desktop only', 3)], PageProps());
    laptop.repo.writePage(s.nb, s.page, [text('a', 'f(x)=x²', 1), text('l', 'laptop only', 4)], PageProps());

    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    await laptop.sync.syncNow();
    expect(textsOf(laptop.repo, s.nb, s.page), unorderedEquals(['f(x)=x²', 'desktop only', 'laptop only']));
    expect(textsOf(desktop.repo, s.nb, s.page), unorderedEquals(['f(x)=x²', 'desktop only', 'laptop only']));
    expect(desktop.repo.notebooks.where((n) => n.id == s.nb), hasLength(1));
  });

  test('a page arriving before its section is applied once the section is there', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final s = await seed();
    final rows = {for (final r in laptop.repo.syncNodeRows(s.nb)) r['id'] as String: r};
    final page = rows[s.page]!;
    final section = rows[page['parent_id']]!;
    final api = FakeApi(server);
    // Out of order: page node first, its section afterwards.
    await api.push([(notebook: s.nb, kind: 'notebook', id: s.nb, base: null, data: '{"title":"Mathe","trashed":false}')]);
    await api.push([(notebook: s.nb, kind: 'node', id: s.page, base: null, data: jsonEncode(page))]);
    await api.push([(notebook: s.nb, kind: 'node', id: section['id'] as String, base: null, data: jsonEncode(section))]);
    await desktop.sync.syncNow();
    expect(desktop.sync.status, SyncStatus.idle);
    expect(desktop.repo.loadNodes(s.nb).map((n) => n.title), containsAll(['Analysis', 'Ableitungen']));
  });

  // ── Flashcards ──────────────────────────────────────────────────────

  List<String> fronts(Device d, String nb, String id) => [for (final c in d.cards.get(nb, id)!.cards) c.front];

  Future<String> seedDeck(String name) async {
    final s = await seed();
    final deck = laptop.cards.createDeck(s.nb, null, name);
    laptop.cards.saveCards(deck, [const FlashCard(id: 'c1', front: 'Haus', back: 'house')]);
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    return '${s.nb}/${deck.id}';
  }

  test('a card set written on one device arrives on the other, and a delete follows', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final key = (await seedDeck('Lektion 8')).split('/');
    expect(desktop.cards.get(key[0], key[1])!.name, 'Lektion 8');
    expect(fronts(desktop, key[0], key[1]), ['Haus']);
    expect(desktop.flashcardsChanged, contains(key[0]));

    laptop.cards.delete(laptop.cards.get(key[0], key[1])!);
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    expect(desktop.cards.get(key[0], key[1]), isNull);
    expect(desktop.cards.syncRows(key[0])[key[1]]!['deletedAt'], isNotNull);
  });

  test('cards added on both devices are merged', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final key = (await seedDeck('L')).split('/');
    final ld = laptop.cards.get(key[0], key[1])!, dd = desktop.cards.get(key[0], key[1])!;
    laptop.cards.saveCards(ld, [...ld.cards, const FlashCard(id: 'l', front: 'Laptop', back: 'l')]);
    desktop.cards.saveCards(dd, [...dd.cards, const FlashCard(id: 'd', front: 'Desktop', back: 'd')]);
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    await laptop.sync.syncNow();
    expect(fronts(desktop, key[0], key[1]), unorderedEquals(['Haus', 'Laptop', 'Desktop']));
    expect(fronts(laptop, key[0], key[1]), fronts(desktop, key[0], key[1]));
  });

  test('the same card changed on both devices: newer stays, the other is a copy', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final key = (await seedDeck('L')).split('/');
    final ld = laptop.cards.get(key[0], key[1])!, dd = desktop.cards.get(key[0], key[1])!;
    laptop.cards.saveCards(ld, [const FlashCard(id: 'c1', front: 'Laptop', back: 'x')]);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    desktop.cards.saveCards(dd, [const FlashCard(id: 'c1', front: 'Desktop', back: 'y')]);
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    await laptop.sync.syncNow();
    expect(fronts(desktop, key[0], key[1]), ['Desktop', 'Laptop']);
    expect(fronts(laptop, key[0], key[1]), ['Desktop', 'Laptop']);
  });

  test('a second sync with nothing changed sends no flashcards', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    await seedDeck('L');
    final before = server.rev;
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    expect(server.rev, before);
  });

  test('the browser sends flashcards only, never notebooks, nodes or pages', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final key = (await seedDeck('L')).split('/');
    final browser = await Device.open(server, sendChanges: false, sendFlashcards: true);
    addTearDown(browser.close);
    await browser.sync.syncNow();
    final deck = browser.cards.get(key[0], key[1])!;
    browser.cards.saveCards(deck, [...deck.cards, const FlashCard(id: 'b', front: 'Browser', back: 'b')]);
    browser.repo.writePage(key[0], browser.repo.loadNodes(key[0]).firstWhere((n) => n.title == 'Ableitungen').id,
        [text('z', 'must not travel', 9)], PageProps());
    final revBefore = server.rev;
    await browser.sync.syncNow();
    final sent = server.items.values.where((i) => i.rev > revBefore).map((i) => i.kind).toSet();
    expect(sent, {'flashcard'});
    await laptop.sync.syncNow();
    expect(fronts(laptop, key[0], key[1]), ['Haus', 'Browser']);
  });

  test('a browser without flashcard sending sends nothing', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final key = (await seedDeck('L')).split('/');
    final browser = await Device.open(server, sendChanges: false);
    addTearDown(browser.close);
    await browser.sync.syncNow();
    final deck = browser.cards.get(key[0], key[1])!;
    browser.cards.saveCards(deck, [const FlashCard(id: 'c1', front: 'Haus!', back: 'house')]);
    final revBefore = server.rev;
    await browser.sync.syncNow();
    expect(server.rev, revBefore);
  });

  test('flows renewed on two devices: the newer one wins', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final key = (await seedDeck('L')).split('/');
    final row = Map<String, dynamic>.of(laptop.cards.syncRows(key[0])[key[1]]!);
    Map<String, dynamic> flow(String mark, int at) =>
        {...row, 'kind': 'flow', 'name': 'F', 'json': {'mark': mark}, 'updatedAt': at, 'deletedAt': null};
    laptop.cards.applySyncedRow(key[0], 'flow1', flow('laptop', 100));
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    laptop.cards.applySyncedRow(key[0], 'flow1', flow('laptop-new', 200));
    desktop.cards.applySyncedRow(key[0], 'flow1', flow('desktop-new', 300));
    await laptop.sync.syncNow();
    await desktop.sync.syncNow();
    await laptop.sync.syncNow();
    for (final d in [laptop, desktop]) {
      expect(d.cards.syncRows(key[0])['flow1']!['json'], {'mark': 'desktop-new'});
    }
  });
}
