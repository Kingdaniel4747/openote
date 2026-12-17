/// Browser half of the SQLite backend: the WebAssembly build of SQLite,
/// reading and writing databases as files in the browser's file store (see
/// core/browser_files_web.dart). `sqlite3.wasm` sits beside index.html.
library;

import 'package:sqlite3/common.dart';
import 'package:sqlite3/wasm.dart';

import '../core/browser_files_web.dart';

WasmSqlite3? _sqlite;

/// Loads SQLite. Must be awaited before anything opens a database; calling it
/// again does nothing.
Future<void> initSqlite() async {
  if (_sqlite != null) return;
  final sqlite = await WasmSqlite3.loadFromUrl(Uri.parse('sqlite3.wasm'));
  sqlite.registerVirtualFileSystem(BrowserFileVfs(), makeDefault: true);
  _sqlite = sqlite;
}

CommonDatabase openSqliteFile(String path, {bool readOnly = false}) {
  final sqlite = _sqlite;
  if (sqlite == null) {
    throw StateError('initSqlite() must be awaited before opening a database.');
  }
  return sqlite.open(path,
      mode: readOnly ? OpenMode.readOnly : OpenMode.readWriteCreate);
}

/// Tests only point the native build at a library; nothing to do here.
void useSqliteLibraryAt(String path) {}
