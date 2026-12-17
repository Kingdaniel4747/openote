/// Browser half of [OnoteCore]: there is no Rust core in a browser, so
/// [OnoteCore.instance] is always null and every caller takes the pure-Dart
/// path it already has for a desktop build without the core.
library;

class OnoteCore {
  OnoteCore._();

  static OnoteCore? get instance => null;
  static bool get available => false;
  static String? loadedFrom;

  String version() => throw _absent;
  String mergeMirrors(String local, String remote) => throw _absent;
  String pageHash(String mirrorJson) => throw _absent;
  String repairFieldCodes(String text) => throw _absent;
  String importOne(List<int> bytes) => throw _absent;
  String importOnepkg(List<int> bytes) => throw _absent;

  static final _absent = UnsupportedError('No Rust core in the browser.');
}

/// Same test as the native build (see onote_ffi_native.dart).
bool textNeedsFieldRepair(String s) =>
    s.contains('﷟') ||
    s.contains('﷞') ||
    s.contains('\u0013') ||
    s.contains('\u0014') ||
    s.contains('\u0015') ||
    s.contains('\$');
