/// Native build or browser build, chosen when compiling.
library;

export 'onote_ffi_native.dart' if (dart.library.js_interop) 'onote_ffi_web.dart';
