import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../store/notebook_writer.dart' show sha256Hex;

/// `crypto.subtle` exists only on https and localhost; a plain-http address
/// falls back to the Dart version.
Future<String> fileHash(Uint8List bytes) async {
  if (!web.window.isSecureContext) return sha256Hex(bytes);
  final digest =
      await web.window.crypto.subtle.digest('SHA-256'.toJS, bytes.toJS).toDart;
  final out = (digest as JSArrayBuffer).toDart.asUint8List();
  return [for (final b in out) b.toRadixString(16).padLeft(2, '0')].join();
}
