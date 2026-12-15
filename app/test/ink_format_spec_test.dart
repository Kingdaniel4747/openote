// Guards the worked example in docs/handschrift-format.md (D16): if the
// encoder's bytes change, the published format description is wrong.
import 'package:flutter_test/flutter_test.dart';

import 'package:openote/ink/ink_codec.dart';
import 'package:openote/model/models.dart';

void main() {
  test('the documented example encodes to exactly the documented bytes', () {
    final stroke = Stroke(
      id: 's1',
      tool: 'pen',
      colorHex: '#211F1B',
      size: 2,
      x: [10, 12, 15],
      y: [20, 21, 23],
      p: [.2, .4, 1],
      strokeStart: 0,
    );
    final bytes = InkCodec.encode([stroke], originX: 10, originY: 20);
    String hex(List<int> b) => b
        .map((v) => v.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
    expect(
        hex(bytes),
        '4F 49 53 31 01 00 '
        '01 10 01 00 00 A0 01 60 '
        '01 00 01 21 1F 1B 80 01 FF '
        '00 '
        '01 00 00 03 '
        '00 40 60 '
        '00 20 40 '
        '66 66 B2 02');
    final back = InkCodec.decode(bytes, originX: 10, originY: 20).single;
    expect(back.x, [10, 12, 15]);
    expect(back.y, [20, 21, 23]);
    expect(back.colorHex, '#211F1B');
  });
}
