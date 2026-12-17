/// Native build or browser build, chosen when compiling.
library;

export 'window_focus_native.dart' if (dart.library.js_interop) 'window_focus_web.dart';
