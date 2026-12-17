import 'dart:ffi';

import 'package:sqlite3/common.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

/// Nothing to load on the desktop: the library is bundled with the app.
Future<void> initSqlite() async {}

CommonDatabase openSqliteFile(String path, {bool readOnly = false}) =>
    sqlite3.open(path, mode: readOnly ? OpenMode.readOnly : OpenMode.readWriteCreate);

/// Points this isolate at a specific SQLite library (tests run the import in
/// an isolate, where the harness override does not reach).
void useSqliteLibraryAt(String path) =>
    open.overrideForAll(() => DynamicLibrary.open(path));
