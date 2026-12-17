/// Opens SQLite databases on any platform: the bundled native library on the
/// desktop, the WebAssembly build in a browser.
library;

export 'sqlite_backend_native.dart'
    if (dart.library.js_interop) 'sqlite_backend_web.dart';
