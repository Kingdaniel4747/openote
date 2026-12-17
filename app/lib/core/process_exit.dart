/// Native build or browser build, chosen when compiling.
library;

export 'process_exit_native.dart' if (dart.library.js_interop) 'process_exit_web.dart';
