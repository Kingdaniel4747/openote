import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/store/notebook_writer.dart' show sha256Hex;

void main() {
  // The length is written as two 32-bit words so the same code runs in the
  // browser (dart2js has no 64-bit setter). Standard test vectors.
  test('sha256 matches the standard vectors', () {
    String of(String s) => sha256Hex(Uint8List.fromList(utf8.encode(s)));
    expect(of(''), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    expect(of('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    expect(sha256Hex(Uint8List(1000000)..fillRange(0, 1000000, 0x61)),
        'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');
  });
}
