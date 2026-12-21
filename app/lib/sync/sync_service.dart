import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/common.dart';

import '../store/sqlite_backend.dart';

import '../flashcards/flashcard_store.dart';
import '../ink/ink_storage.dart';
import '../model/models.dart';
import '../store/notebook_writer.dart' show sha256Hex;
import '../store/repository.dart';
import 'file_hash.dart';
import 'sync_api.dart';
import 'sync_merge.dart';

enum SyncStatus { off, idle, syncing, offline, error }

/// What the sync needs from the open editors.
abstract interface class SyncHost {
  /// Writes a synced page, refreshing an editor that shows it. Returns false
  /// when that editor is busy (typing, dragging, unsaved): try again later.
  bool applySyncedPage(String notebookId, String pageId, String json);

  /// The tree (sections, pages) of [notebookId] changed underneath.
  void syncedTreeChanged(String notebookId);
}

const _deleted = 'deleted';

/// What this device last synced for one item: its own hash (`''` = changed
/// here, push it), the server's hash, and the page's `mirror_rev`.
typedef _Known = ({String local, String server, int? mrev});

/// Did this device change the item since it last synced? [now] is the
/// current local data, null when it does not exist here.
bool _changedHere(_Known? known, String? now) => known == null
    ? now != null
    : now == null
        ? known.local != _deleted
        : known.local != SyncService._hash(now);

/// Keeps the workspace in step with a self-hosted Openote server.
///
/// One cycle: pull the server's changes since the last cycle (merging where
/// this device changed the same thing), then push what changed here. Runs
/// after a pause in writing, at start and when closing. Nothing runs while signed out.
class SyncService extends ChangeNotifier {
  SyncService(this.repo, this.host,
      {required this.stateDir,
      this.apiFactory = _defaultApi,
      this.sendChanges = true,
      bool? sendFlashcards})
      : sendFlashcards = sendFlashcards ?? sendChanges;

  /// False in the browser view: it only reads, so it never sends notebooks,
  /// sections or pages. That also means a browser whose stored copy is
  /// incomplete can never tell the server that something was deleted.
  final bool sendChanges;

  /// Whether flashcard rows are sent. The browser view sets this although
  /// [sendChanges] is false: flashcards are small, always complete in the
  /// browser and can be changed there.
  final bool sendFlashcards;

  /// Flashcards of a notebook were changed by a sync (rebuild the open page).
  void Function(String notebookId)? onFlashcardsChanged;

  late final FlashcardStore _cards = FlashcardStore(repo);

  final Repository repo;
  final SyncHost host;
  final Directory stateDir;
  final SyncApi Function(String url, String? token) apiFactory;

  static SyncApi _defaultApi(String url, String? token) => SyncApi(url, token: token);

  static const writePause = Duration(seconds: 30);

  SyncStatus status = SyncStatus.off;
  String? message;

  /// Files sent / to send during an upload, for the progress line.
  ({int done, int total})? uploading;
  DateTime? lastSync;
  String? serverUrl;
  String? user;
  bool admin = false;

  CommonDatabase? _state;
  SyncApi? _api;
  Timer? _debounce;
  Future<void>? _running;
  bool _again = false;
  bool _disposed = false;

  bool get signedIn => _api?.token != null;

  // ── Local state (outside the notes folder, so no file-sync client sees it) ─

  CommonDatabase get _db => _state ??= _openState(stateDir);

  static CommonDatabase _openState(Directory stateDir) {
    stateDir.createSync(recursive: true);
    final db = openSqliteFile(p.join(stateDir.path, 'sync-state.db'));
    db.execute('''
      PRAGMA journal_mode=WAL;
      CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
      CREATE TABLE IF NOT EXISTS items (
        notebook TEXT NOT NULL, kind TEXT NOT NULL, id TEXT NOT NULL,
        local TEXT NOT NULL, server TEXT NOT NULL, mrev INTEGER,
        PRIMARY KEY (notebook, kind, id));''');
    return db;
  }

  /// Stores a sign-in made outside the app (the browser view's sign-in page),
  /// so [start] picks it up. [stateDir] should be fresh: nothing synced yet.
  static void saveSignIn(Directory stateDir,
      {required String server, required String user, required bool admin, required String token}) {
    final db = _openState(stateDir);
    try {
      for (final (key, value) in [
        ('server', server.trim().replaceFirst(RegExp(r'/+$'), '')),
        ('user', user),
        ('admin', '$admin'),
        ('token', token),
      ]) {
        db.execute('INSERT OR REPLACE INTO meta(key,value) VALUES(?,?)', [key, value]);
      }
    } finally {
      db.dispose();
    }
  }

  String? _meta(String key) =>
      _db.select('SELECT value FROM meta WHERE key=?', [key]).firstOrNull?['value'] as String?;

  void _setMeta(String key, String? value) => value == null
      ? _db.execute('DELETE FROM meta WHERE key=?', [key])
      : _db.execute('INSERT OR REPLACE INTO meta(key,value) VALUES(?,?)', [key, value]);

  _Known? _item(String nb, String kind, String id) {
    final r = _db.select('SELECT local,server,mrev FROM items WHERE notebook=? AND kind=? AND id=?',
        [nb, kind, id]).firstOrNull;
    return r == null ? null : (local: r['local'] as String, server: r['server'] as String, mrev: r['mrev'] as int?);
  }

  void _record(String nb, String kind, String id, {required String local, required String server, int? mrev}) =>
      _db.execute('INSERT OR REPLACE INTO items(notebook,kind,id,local,server,mrev) VALUES(?,?,?,?,?,?)',
          [nb, kind, id, local, server, mrev]);

  static String _hash(String data) => sha256Hex(Uint8List.fromList(utf8.encode(data)));

  // ── Lifecycle ─────────────────────────────────────────────────────────

  /// Whether a sign-in is stored in [stateDir], without starting anything.
  static bool hasSavedSignIn(Directory stateDir) {
    final file = File(p.join(stateDir.path, 'sync-state.db'));
    if (!file.existsSync()) return false;
    final db = openSqliteFile(file.path);
    try {
      return db.select("SELECT 1 FROM meta WHERE key='token'").isNotEmpty;
    } catch (_) {
      return false;
    } finally {
      db.dispose();
    }
  }

  /// Restores a saved sign-in and starts syncing.
  void start() {
    serverUrl = _meta('server');
    user = _meta('user');
    admin = _meta('admin') == 'true';
    final token = _meta('token');
    repo.onLocalWrite = _onLocalWrite;
    if (serverUrl == null || token == null) {
      _set(SyncStatus.off);
      return;
    }
    _api = apiFactory(serverUrl!, token);
    _set(SyncStatus.idle);
    unawaited(syncNow());
  }

  void _onLocalWrite() {
    if (!signedIn || _disposed) return;
    _debounce?.cancel();
    _debounce = Timer(writePause, () => unawaited(syncNow()));
  }

  Future<void> signIn(String url, String name, String password, {String? code}) async {
    final address = Uri.tryParse(url.trim());
    final local = const {'localhost', '127.0.0.1', '::1'}.contains(address?.host);
    if (address == null || !(address.scheme == 'https' || (address.scheme == 'http' && local))) {
      throw SyncApiException(0, 'insecure', 'Use an https:// address, so your password is sent encrypted.');
    }
    final api = apiFactory(url, null);
    await api.health();
    final result = await api.login(name, password, code: code);
    // Another server or account: forget what was synced with the old one.
    if (_meta('server') != api.base.toString() || _meta('user')?.toLowerCase() != result.user.toLowerCase()) {
      _db.execute('DELETE FROM items');
      _setMeta('rev', null);
    }
    _api?.close();
    _api = api;
    serverUrl = api.base.toString();
    user = result.user;
    admin = result.admin;
    _setMeta('server', serverUrl);
    _setMeta('user', user);
    _setMeta('admin', '$admin');
    _setMeta('token', result.token);
    _set(SyncStatus.idle);
    unawaited(syncNow());
  }

  /// Signs out on this device. Notes stay as they are.
  Future<void> signOut() async {
    _debounce?.cancel();
    await _running?.catchError((_) {});
    try {
      await _api?.logout().timeout(const Duration(seconds: 5));
    } catch (_) {
      // Signed out locally either way.
    }
    _api?.close();
    _api = null;
    _setMeta('token', null);
    _set(SyncStatus.off);
  }

  SyncApi? get api => _api;

  @visibleForTesting
  void debugSignIn() {
    _api = apiFactory('https://sync.test', 'token');
    status = SyncStatus.idle;
  }

  /// Last chance before the app closes: push what is left, briefly.
  Future<void> flush({Duration limit = const Duration(seconds: 4)}) async {
    if (!signedIn) return;
    _debounce?.cancel();
    try {
      await syncNow().timeout(limit);
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    if (repo.onLocalWrite == _onLocalWrite) repo.onLocalWrite = null;
    _api?.close();
    _state?.dispose();
    super.dispose();
  }

  void _set(SyncStatus s, [String? note]) {
    status = s;
    message = note;
    if (!_disposed) notifyListeners();
  }

  // ── One cycle ─────────────────────────────────────────────────────────

  /// Runs a sync now, or joins the one already running (then runs once more).
  Future<void> syncNow() {
    if (!signedIn || _disposed) return Future.value();
    if (_running != null) {
      _again = true;
      return _running!;
    }
    final run = _cycle().whenComplete(() => _running = null);
    _running = run;
    return run;
  }

  Future<void> _cycle() async {
    _debounce?.cancel();
    _set(SyncStatus.syncing);
    try {
      var rounds = 0;
      do {
        _again = false;
        await _pull();
        if (sendChanges || sendFlashcards) await _push();
      } while (_again && ++rounds < 3);
      lastSync = DateTime.now();
      _set(SyncStatus.idle);
    } on SyncApiException catch (e) {
      if (e.signedOut) {
        _api?.token = null;
        _setMeta('token', null);
            _set(SyncStatus.error, 'Signed out by the server. Please sign in again.');
      } else {
        _set(SyncStatus.error, e.message);
      }
    } on SocketException {
      _set(SyncStatus.offline);
    } on TimeoutException {
      _set(SyncStatus.offline);
    } on HttpException {
      _set(SyncStatus.offline);
    } on HandshakeException {
      _set(SyncStatus.error, 'Secure connection failed. Check the server address (https).');
    } catch (e, st) {
      debugPrint('sync failed: $e\n$st');
      _set(SyncStatus.error, 'Sync failed: $e');
    }
  }

  void _mute(void Function() write) {
    final before = repo.muteLocalWrites;
    repo.muteLocalWrites = true;
    try {
      write();
    } finally {
      repo.muteLocalWrites = before;
    }
  }

  NotebookRef? _notebook(String id) =>
      [...repo.notebooks, ...repo.trashedNotebooks].where((n) => n.id == id).firstOrNull;

  String _notebookData(NotebookRef ref) =>
      jsonEncode({'title': ref.title, 'trashed': ref.deletedAt != null});

  String? _nodeRow(String nb, String id) {
    final row = repo.syncNodeRow(nb, id);
    return row == null ? null : jsonEncode(row);
  }

  // ── Pull ──────────────────────────────────────────────────────────────

  Future<void> _pull() async {
    var since = int.tryParse(_meta('rev') ?? '') ?? 0;
    final touched = <String>{};
    final touchedCards = <String>{};
    // Items that need something arriving later (a page before its section).
    final waiting = <RemoteItem>[];
    try {
      while (true) {
        final batch = await _api!.changes(since);
        for (final item in batch.items) {
          bool applied;
          try {
            applied = await _applyRemote(item, touched, touchedCards);
          } on SqliteException {
            waiting.add(item);
            applied = true;
          }
          if (!applied) {
            // An editor is busy with this page: stop here, resume shortly.
            _again = true;
            return;
          }
          since = item.rev;
          _setMeta('rev', '$since');
        }
        since = batch.rev;
        _setMeta('rev', '$since');
        if (!batch.more) break;
      }
    } finally {
      for (var round = 0; round < 3 && waiting.isNotEmpty; round++) {
        for (final item in waiting.toList()) {
          try {
            await _applyRemote(item, touched, touchedCards);
            waiting.remove(item);
          } on SqliteException {
            // Try again after the others.
          }
        }
      }
      if (waiting.isNotEmpty) {
        // Never skip past what could not be applied: the next run fetches
        // it again (items already applied are recognised and skipped).
        final first = waiting.map((i) => i.rev).reduce((a, b) => a < b ? a : b);
        _setMeta('rev', '${first - 1}');
        for (final item in waiting) {
          debugPrint('sync: could not apply ${item.kind} ${item.id} yet');
        }
      }
      for (final nb in touched) {
        host.syncedTreeChanged(nb);
      }
      for (final nb in touchedCards) {
        onFlashcardsChanged?.call(nb);
      }
    }
  }

  /// Returns false when the item could not be applied yet.
  Future<bool> _applyRemote(RemoteItem item, Set<String> touched, Set<String> touchedCards) async {
    final known = _item(item.notebook, item.kind, item.id);
    if (known != null && known.server == item.hash) return true;
    switch (item.kind) {
      case 'notebook':
        await _applyNotebook(item, known);
        return true;
      case 'node':
        await _ensureNotebook(item.notebook);
        _applyNode(item, known);
        touched.add(item.notebook);
        return true;
      case 'page':
        await _ensureNotebook(item.notebook);
        return _applyPage(item, known);
      case 'flashcard':
        await _ensureNotebook(item.notebook);
        await _applyFlashcard(item, known);
        touchedCards.add(item.notebook);
        return true;
    }
    return true;
  }

  Future<void> _ensureNotebook(String id) async {
    if (_notebook(id) != null) return;
    await repo.createSyncedNotebook(id, 'Synced notebook');
  }

  Future<void> _applyNotebook(RemoteItem item, _Known? known) async {
    var ref = _notebook(item.notebook);
    final remote = item.data == null ? null : jsonDecode(item.data!) as Map<String, dynamic>;
    final localChanged = ref != null && (known == null || _hash(_notebookData(ref)) != known.local);
    if (ref == null && remote != null) {
      ref = await repo.createSyncedNotebook(item.notebook, remote['title'] as String? ?? 'Synced notebook');
      if (remote['trashed'] == true) await repo.trashNotebook(ref.id);
    } else if (ref != null && !localChanged) {
      // Deleted elsewhere: move to the recycle bin here, never erase.
      final trash = remote == null || remote['trashed'] == true;
      final title = remote?['title'] as String?;
      if (title != null && title != ref.title && ref.deletedAt == null) {
        try {
          await repo.renameNotebook(ref.id, title);
        } catch (_) {
          // Name taken here: keep the local name.
        }
      }
      if (trash && ref.deletedAt == null) await repo.trashNotebook(ref.id);
      if (!trash && ref.deletedAt != null) {
        try {
          await repo.restoreNotebook(ref.id);
        } catch (_) {
          // Name taken here: it stays in the recycle bin.
        }
      }
    }
    final now = ref == null ? _deleted : _hash(_notebookData(ref));
    // A local change is kept and pushed on top of the server's version.
    _record(item.notebook, 'notebook', item.notebook,
        local: localChanged ? '' : now, server: item.hash);
  }

  void _applyNode(RemoteItem item, _Known? known) {
    final nb = item.notebook;
    final local = _nodeRow(nb, item.id);
    final localChanged = _changedHere(known, local);
    if (item.data == null) {
      if (local != null && !localChanged) _mute(() => repo.purgeNode(nb, item.id));
      final stillHere = local != null && localChanged;
      _record(nb, 'node', item.id, local: stillHere ? '' : _deleted, server: item.hash);
      return;
    }
    final merged = (local == null || !localChanged) ? item.data! : mergeNodeJson(local, item.data!);
    _mute(() => repo.applySyncedNode(nb, (jsonDecode(merged) as Map).cast<String, dynamic>()));
    final now = _nodeRow(nb, item.id)!;
    _record(nb, 'node', item.id, local: merged == item.data ? _hash(now) : '', server: item.hash);
  }

  String? _cardRow(String nb, String id) {
    final row = _cards.syncRow(nb, id);
    return row == null ? null : canonicalJson(row);
  }

  /// A flashcard row: taken over, or merged when it also changed here. A study
  /// round open in the study view is not touched (the view keeps its own
  /// copy); the next time it is opened it reads the stored, merged state.
  Future<void> _applyFlashcard(RemoteItem item, _Known? known) async {
    final nb = item.notebook;
    final local = _cardRow(nb, item.id);
    final localChanged = _changedHere(known, local);
    if (item.data == null) {
      _record(nb, 'flashcard', item.id,
          local: local == null ? _deleted : (localChanged ? '' : _hash(local)), server: item.hash);
      return;
    }
    var target = item.data!;
    if (local != null && localChanged) {
      final base = (known == null || known.server == _deleted)
          ? null
          : await _api!.version(nb, 'flashcard', item.id, known.server);
      target = mergeFlashcardJson(base, local, item.data!);
    }
    _mute(() => _cards.applySyncedRow(nb, item.id, (jsonDecode(target) as Map).cast<String, dynamic>()));
    _record(nb, 'flashcard', item.id,
        local: target == item.data ? _hash(_cardRow(nb, item.id)!) : '', server: item.hash);
  }

  static final _hashRe = RegExp(r'[0-9a-f]{64}');

  Future<bool> _applyPage(RemoteItem item, _Known? known) async {
    final nb = item.notebook;
    final local = repo.syncPageJson(nb, item.id);
    final localChanged = _changedHere(known, local);
    if (item.data == null) {
      // Pages go away with their node; just remember the server's state.
      _record(nb, 'page', item.id, local: local == null ? _deleted : (localChanged ? '' : _hash(local)), server: item.hash);
      return true;
    }
    if (!repo.hasNode(nb, item.id)) return true; // its node was deleted here
    var target = item.data!;
    if (local != null && localChanged) {
      final base = (known == null || known.server == _deleted)
          ? null
          : await _api!.version(nb, 'page', item.id, known.server);
      target = mergePageJson(base, local, item.data!);
    }
    await _fetchBlobs(nb, target);
    var applied = true;
    _mute(() => applied = host.applySyncedPage(nb, item.id, target));
    if (!applied) return false;
    final stored = repo.syncPageJson(nb, item.id)!;
    _record(nb, 'page', item.id,
        local: target == item.data ? _hash(stored) : '',
        server: item.hash,
        mrev: repo.syncPageRev(nb, item.id));
    return true;
  }

  Future<void> _fetchBlobs(String nb, String pageJson) async {
    final have = repo.syncBlobHashes(nb);
    // The browser view fetches pictures only when a page shows them
    // ([fetchFile]), which spares a phone the whole library. Handwriting is
    // the exception: its strokes live in small files the page cannot be
    // drawn without, so they come along with the page.
    final source = sendChanges ? pageJson : _inkRefs(pageJson).join(' ');
    final want = _hashRe.allMatches(source).map((m) => m.group(0)!).toSet().difference(have);
    for (final hash in want) {
      final bytes = await _api!.getBlob(hash);
      if (bytes != null && await fileHash(bytes) == hash) {
        _mute(() => repo.putSyncedBlob(nb, bytes));
      }
    }
  }

  static List<String> _inkRefs(String pageJson) {
    final blocks = (jsonDecode(pageJson) as Map)['blocks'];
    if (blocks is! List) return const [];
    return [
      for (final b in blocks)
        if (b is Map && b['type'] == 'ink' && b['content'] is Map)
          ...InkStorage.refsOf((b['content'] as Map).cast<String, dynamic>()),
    ];
  }

  final _fetching = <String>{};

  /// Downloads one file in the background and hands it to [done]. It is not
  /// stored: copying every picture into the browser's notebook file made each
  /// save rewrite megabytes, and the browser's own cache keeps the download.
  /// A file is asked for once while its download runs.
  void fetchFile(String hash, void Function(Uint8List bytes) done) {
    final id = _hashRe.firstMatch(hash)?.group(0);
    final api = _api;
    if (id == null || api == null || !_fetching.add(id)) return;
    unawaited(() async {
      try {
        final bytes = await api.getBlob(id);
        // Not on the server: asking again this session will not change that.
        if (bytes == null || await fileHash(bytes) != id) return;
        _fetching.remove(id); // may be evicted from memory and asked again
        done(bytes);
      } catch (e) {
        _fetching.remove(id); // try again next time it is shown
        debugPrint('sync: could not fetch file $id: $e');
      }
    }());
  }

  // ── Push ──────────────────────────────────────────────────────────────

  static const _batchBytes = 8 * 1024 * 1024;

  Future<void> _push() async {
    final local = [...repo.notebooks, ...repo.trashedNotebooks];
    for (final ref in local) {
      await _pushNotebook(ref);
    }
    if (!sendChanges) return;
    // Notebooks erased here entirely.
    final ids = local.map((n) => n.id).toSet();
    final gone = _db.select("SELECT id,server FROM items WHERE kind='notebook' AND local!=?", [_deleted]);
    final deletes = <PushItem>[
      for (final r in gone)
        if (!ids.contains(r['id']))
          (notebook: r['id'] as String, kind: 'notebook', id: r['id'] as String, base: r['server'] as String, data: null)
    ];
    if (deletes.isNotEmpty) await _send(deletes, const {});
  }

  Future<void> _pushNotebook(NotebookRef ref) async {
    final nb = ref.id;
    final items = <PushItem>[];
    final mrevs = <String, int>{};
    String? base(String kind, String id) {
      final s = _item(nb, kind, id)?.server;
      return s == _deleted ? null : s;
    }

    if (sendFlashcards) {
      for (final MapEntry(key: id, value: row) in _cards.syncRows(nb).entries) {
        final data = canonicalJson(row);
        if (_item(nb, 'flashcard', id)?.local != _hash(data)) {
          items.add((notebook: nb, kind: 'flashcard', id: id, base: base('flashcard', id), data: data));
        }
      }
    }
    if (!sendChanges) {
      if (items.isNotEmpty) await _send(items, mrevs);
      return;
    }

    final nbData = _notebookData(ref);
    if (_item(nb, 'notebook', nb)?.local != _hash(nbData)) {
      items.add((notebook: nb, kind: 'notebook', id: nb, base: base('notebook', nb), data: nbData));
    }

    final rows = repo.syncNodeRows(nb);
    final byId = {for (final r in rows) r['id'] as String: r};
    int depth(Map<String, dynamic> r) {
      var d = 0;
      for (var parent = r['parent_id']; parent != null && d < 64; d++) {
        parent = byId[parent]?['parent_id'];
      }
      return d;
    }

    rows.sort((a, b) => depth(a).compareTo(depth(b)));
    for (final row in rows) {
      final id = row['id'] as String;
      final data = jsonEncode(row);
      if (_item(nb, 'node', id)?.local != _hash(data)) {
        items.add((notebook: nb, kind: 'node', id: id, base: base('node', id), data: data));
      }
    }

    final revs = repo.syncPageRevs(nb);
    final pages = <String>[];
    for (final MapEntry(key: id, value: rev) in revs.entries) {
      final known = _item(nb, 'page', id);
      if (known != null && known.mrev == rev && known.local.isNotEmpty) continue;
      final data = repo.syncPageJson(nb, id)!;
      final h = _hash(data);
      if (known?.local == h) {
        _record(nb, 'page', id, local: h, server: known!.server, mrev: rev);
        continue;
      }
      mrevs[id] = rev;
      pages.add(id);
      items.add((notebook: nb, kind: 'page', id: id, base: base('page', id), data: data));
    }

    // Removed here since the last sync.
    for (final r in _db.select("SELECT kind,id,server FROM items WHERE notebook=? AND kind NOT IN ('notebook','flashcard') AND local!=?",
        [nb, _deleted])) {
      final kind = r['kind'] as String, id = r['id'] as String;
      final present = kind == 'node' ? byId.containsKey(id) : revs.containsKey(id);
      if (!present) {
        items.add((notebook: nb, kind: kind, id: id, base: r['server'] as String, data: null));
      }
    }
    if (items.isEmpty) return;

    // Files first, so the server never holds a page whose pictures it lacks.
    await _uploadBlobs(nb, repo.syncBlobRefs(nb, pages));
    await _send(items, mrevs);
  }

  Future<void> _uploadBlobs(String nb, Set<String> hashes) async {
    final list = hashes.toList();
    for (var i = 0; i < list.length; i += 1000) {
      final missing = await _api!.missingBlobs(list.sublist(i, (i + 1000).clamp(0, list.length)));
      for (final (n, hash) in missing.indexed) {
        uploading = (done: n + 1, total: missing.length);
        if (!_disposed) notifyListeners();
        final bytes = repo.getBlob(nb, hash);
        if (bytes != null && sha256Hex(bytes) == hash) await _api!.putBlob(hash, bytes);
      }
    }
    uploading = null;
  }

  Future<void> _send(List<PushItem> items, Map<String, int> mrevs) async {
    var start = 0;
    while (start < items.length) {
      var end = start, size = 0;
      while (end < items.length && (end == start || size + (items[end].data?.length ?? 0) < _batchBytes)) {
        size += items[end].data?.length ?? 0;
        end++;
      }
      final batch = items.sublist(start, end);
      final results = await _api!.push(batch);
      _db.execute('BEGIN');
      try {
        for (final (i, r) in results.indexed) {
          final item = batch[i];
          if (r.hash != null) {
            _record(item.notebook, item.kind, item.id,
                local: item.data == null ? _deleted : _hash(item.data!),
                server: r.hash!,
                mrev: mrevs[item.id]);
          } else if (r.conflict) {
            _again = true; // someone was faster: the next pull merges it
          } else if (r.error != null) {
            debugPrint('sync rejected ${item.kind} ${item.id}: ${r.error}');
          }
        }
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
      start = end;
    }
  }
}
