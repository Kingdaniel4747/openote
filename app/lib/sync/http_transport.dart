/// One HTTP request, on the desktop (dart:io) or in a browser (fetch).
library;

export 'http_transport_native.dart'
    if (dart.library.js_interop) 'http_transport_web.dart';
