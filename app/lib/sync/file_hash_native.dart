import 'dart:typed_data';

import '../store/notebook_writer.dart' show sha256Hex;

Future<String> fileHash(Uint8List bytes) async => sha256Hex(bytes);
