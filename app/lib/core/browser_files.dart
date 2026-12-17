/// Storage for the browser build; nothing to do on the desktop.
library;

export 'browser_files_native.dart'
    if (dart.library.js_interop) 'browser_files_web.dart';
