/// SHA-256 of a downloaded file without blocking the screen: the browser
/// hashes natively off the Dart code, the apps keep the plain function.
library;

export 'file_hash_native.dart' if (dart.library.js_interop) 'file_hash_web.dart';
