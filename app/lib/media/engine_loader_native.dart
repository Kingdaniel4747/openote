/// Loads the downloaded video engine's libraries (Windows DLLs).
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Loads each library by absolute path after adding [dir] to the DLL search
/// path, so a library that loads a sibling we have not named (ANGLE picks its
/// backend at run time) finds it too. False on any failure.
bool loadEngineLibraries(String dir, List<String> names) {
  try {
    _addToDllSearchPath(dir);
    for (final name in names) {
      DynamicLibrary.open('$dir/$name');
    }
    return true;
  } catch (_) {
    return false;
  }
}

void _addToDllSearchPath(String dir) {
  if (!Platform.isWindows) return;
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final setDllDirectory = kernel32.lookupFunction<
      Int32 Function(Pointer<Utf16>),
      int Function(Pointer<Utf16>)>('SetDllDirectoryW');
  final p = dir.toNativeUtf16();
  try {
    setDllDirectory(p);
  } finally {
    calloc.free(p);
  }
}
