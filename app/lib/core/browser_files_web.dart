/// Files for the browser build.
///
/// Openote's storage code talks to `dart:io` everywhere (about ninety places
/// in the repository alone). A browser has no disk, so instead of rewriting
/// all of them, every `File` and `Directory` is redirected through
/// [IOOverrides] into an in-memory file system. SQLite reads and writes the
/// very same files through a small VFS adapter, so a notebook is one file
/// that both sides see.
///
/// The in-memory files are copied to IndexedDB a few seconds after they
/// change and read back at the next start, so notes stay readable offline.
/// Everything here is a copy of what is on the sync server: losing it costs a
/// download, never a note.
library;

import 'dart:async';
import 'dart:io' as io;
import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:sqlite3/common.dart';
import 'package:web/web.dart' as web;

final MemoryFileSystem browserFs = MemoryFileSystem();

/// Loads the stored files and redirects `dart:io` into [browserFs]. Call once,
/// before anything touches a file.
Future<void> prepareBrowserStorage() async {
  for (final MapEntry(key: path, value: bytes) in (await _Store.loadAll()).entries) {
    final file = browserFs.file(_key(path));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    _persisted[_key(path)] = _fingerprint(file);
  }
  io.IOOverrides.global = _BrowserOverrides();
  Timer.periodic(const Duration(seconds: 3), (_) => unawaited(persistBrowserStorage()));
  web.window.addEventListener(
      'pagehide', ((web.Event _) => unawaited(persistBrowserStorage())).toJS);
}

/// What was last written to IndexedDB, by path: `length:modified`.
final _persisted = <String, String>{};

/// Files SQLite wrote to since the last copy. Writes inside a file do not
/// always change its length or time, so they are tracked here.
final _dirty = <String>{};
bool _persisting = false;

/// One spelling per file: absolute and normalised. The listing and SQLite
/// name the same file differently otherwise.
String _key(String path) => browserFs.path.normalize(browserFs.path.absolute(path));

String _fingerprint(File f) {
  final s = f.statSync();
  return '${s.size}:${s.modified.microsecondsSinceEpoch}';
}

/// The sign-in made on the page before the app started (web/login.js), taken
/// once: the token does not stay in the page.
({String server, String user, bool admin, String token})? takeBrowserSignIn() {
  final handed = _handedSignIn;
  if (handed == null) return null;
  _clearHandedSignIn();
  final server = handed.server?.toDart;
  final user = handed.user?.toDart;
  final token = handed.token?.toDart;
  if (server == null || user == null || token == null) return null;
  return (server: server, user: user, admin: handed.admin?.toDart ?? false, token: token);
}

extension type _HandedSignIn(JSObject _) implements JSObject {
  external JSString? get server;
  external JSString? get user;
  external JSBoolean? get admin;
  external JSString? get token;
}

@JS('openoteSignIn')
external _HandedSignIn? get _handedSignIn;

@JS('openoteClearSignIn')
external void _clearHandedSignIn();

/// Tells the page (web/boot.js) to start the app straight away next time
/// instead of showing the sign-in page.
void markBrowserSignedIn() => web.window.localStorage.setItem(_signedInKey, '1');

const _signedInKey = 'openote.signedIn';

/// Signing out in the browser: the signed-out state is stored, then the page
/// starts again at the sign-in page. The next sign-in drops what is left of
/// this account (main.dart). Nothing is lost; it is a copy of the server.
Future<void> forgetBrowserStorage() async {
  web.window.localStorage.removeItem(_signedInKey);
  while (_persisting) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  await persistBrowserStorage();
  web.window.location.reload();
}

/// Copies every changed file to IndexedDB and forgets deleted ones.
Future<void> persistBrowserStorage() async {
  if (_persisting) return;
  _persisting = true;
  try {
    final seen = <String>{};
    final root = browserFs.directory('/');
    for (final entity in root.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final path = _key(entity.path);
      seen.add(path);
      final print = _fingerprint(entity);
      if (_persisted[path] == print && !_dirty.contains(path)) continue;
      _dirty.remove(path);
      await _Store.put(path, entity.readAsBytesSync());
      _persisted[path] = print;
    }
    for (final gone in _persisted.keys.where((k) => !seen.contains(k)).toList()) {
      await _Store.delete(gone);
      _persisted.remove(gone);
    }
  } catch (e) {
    web.console.warn('openote: could not store files in the browser: $e'.toJS);
  } finally {
    _persisting = false;
  }
}

final class _BrowserOverrides extends io.IOOverrides {
  @override
  io.File createFile(String path) => browserFs.file(path);
  @override
  io.Directory createDirectory(String path) => browserFs.directory(path);
  @override
  io.Link createLink(String path) => browserFs.link(path);
  @override
  io.Directory getCurrentDirectory() => browserFs.currentDirectory;
  @override
  void setCurrentDirectory(String path) => browserFs.currentDirectory = path;
  @override
  io.Directory getSystemTempDirectory() => browserFs.systemTempDirectory;
  @override
  Future<io.FileStat> stat(String path) => browserFs.stat(path);
  @override
  io.FileStat statSync(String path) => browserFs.statSync(path);
  @override
  Future<bool> fseIdentical(String path1, String path2) =>
      browserFs.identical(path1, path2);
  @override
  bool fseIdenticalSync(String path1, String path2) =>
      browserFs.identicalSync(path1, path2);
  @override
  Future<io.FileSystemEntityType> fseGetType(String path, bool followLinks) =>
      browserFs.type(path, followLinks: followLinks);
  @override
  io.FileSystemEntityType fseGetTypeSync(String path, bool followLinks) =>
      browserFs.typeSync(path, followLinks: followLinks);
  @override
  bool fsWatchIsSupported() => false;
}

/// SQLite's view of [browserFs]: each database is an ordinary file there.
final class BrowserFileVfs extends BaseVirtualFileSystem {
  BrowserFileVfs() : super(name: 'openote-browser');

  @override
  int xAccess(String path, int flags) => browserFs.file(path).existsSync() ? 1 : 0;

  @override
  void xDelete(String path, int syncDir) {
    final f = browserFs.file(path);
    if (f.existsSync()) f.deleteSync();
  }

  @override
  String xFullPathName(String path) => browserFs.path.normalize(browserFs.path.absolute(path));

  @override
  XOpenResult xOpen(Sqlite3Filename path, int flags) {
    final name = path.path ?? '/tmp/sqlite-${Random().nextInt(1 << 31)}';
    final file = browserFs.file(name);
    if (!file.existsSync()) {
      if (flags & SqlFlag.SQLITE_OPEN_CREATE == 0) {
        throw const VfsException(SqlError.SQLITE_CANTOPEN);
      }
      file.parent.createSync(recursive: true);
      file.createSync();
    }
    return (
      outFlags: 0,
      file: _BrowserVfsFile(file.openSync(mode: io.FileMode.append), name,
          flags & SqlFlag.SQLITE_OPEN_DELETEONCLOSE != 0),
    );
  }

  @override
  void xSleep(Duration duration) {}
}

final class _BrowserVfsFile extends BaseVfsFile {
  _BrowserVfsFile(this.raf, this.path, this.deleteOnClose);

  final io.RandomAccessFile raf;
  final String path;
  final bool deleteOnClose;
  int _lock = SqlFileLockingLevels.SQLITE_LOCK_NONE;

  @override
  int readInto(Uint8List buffer, int offset) {
    final length = raf.lengthSync();
    if (offset >= length) return 0;
    raf.setPositionSync(offset);
    return raf.readIntoSync(buffer, 0, min(buffer.length, length - offset));
  }

  @override
  void xWrite(Uint8List buffer, int fileOffset) {
    _dirty.add(_key(path));
    final length = raf.lengthSync();
    if (fileOffset > length) {
      raf.setPositionSync(length);
      raf.writeFromSync(Uint8List(fileOffset - length));
    }
    raf.setPositionSync(fileOffset);
    raf.writeFromSync(buffer);
  }

  @override
  int xFileSize() => raf.lengthSync();

  @override
  void xTruncate(int size) {
    _dirty.add(_key(path));
    raf.truncateSync(size);
  }

  @override
  void xSync(int flags) {}

  @override
  void xClose() {
    raf.closeSync();
    if (deleteOnClose) {
      final f = browserFs.file(path);
      if (f.existsSync()) f.deleteSync();
    }
  }

  @override
  int xCheckReservedLock() =>
      _lock >= SqlFileLockingLevels.SQLITE_LOCK_RESERVED ? 1 : 0;

  @override
  void xLock(int mode) => _lock = mode;

  @override
  void xUnlock(int mode) => _lock = mode;
}

/// A plain IndexedDB object store: path → bytes.
abstract final class _Store {
  static const _name = 'openote-files', _table = 'files';
  static web.IDBDatabase? _db;

  static Future<T> _await<T extends JSAny?>(web.IDBRequest request) {
    final done = Completer<T>();
    request.onsuccess = ((web.Event _) => done.complete(request.result as T)).toJS;
    request.onerror = ((web.Event _) =>
        done.completeError(StateError('IndexedDB: ${request.error?.message}'))).toJS;
    return done.future;
  }

  static Future<web.IDBDatabase> _open() async {
    if (_db case final db?) return db;
    final request = web.window.indexedDB.open(_name, 1);
    request.onupgradeneeded = ((web.Event _) {
      (request.result as web.IDBDatabase).createObjectStore(_table);
    }).toJS;
    return _db = await _await<web.IDBDatabase>(request);
  }

  static Future<web.IDBObjectStore> _table_(String mode) async =>
      (await _open()).transaction(_table.toJS, mode).objectStore(_table);

  static Future<Map<String, Uint8List>> loadAll() async {
    try {
      final store = await _table_('readonly');
      final keys = (await _await<JSArray<JSAny?>>(store.getAllKeys())).toDart;
      final values = (await _await<JSArray<JSAny?>>(store.getAll())).toDart;
      return {
        for (var i = 0; i < keys.length; i++)
          (keys[i] as JSString).toDart: (values[i] as JSUint8Array).toDart,
      };
    } catch (e) {
      web.console.warn('openote: stored files unreadable, starting empty: $e'.toJS);
      return {};
    }
  }

  static Future<void> put(String path, Uint8List bytes) async =>
      _await<JSAny?>((await _table_('readwrite')).put(bytes.toJS, path.toJS));

  static Future<void> delete(String path) async =>
      _await<JSAny?>((await _table_('readwrite')).delete(path.toJS));
}
