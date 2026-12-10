import 'package:flutter_test/flutter_test.dart';
import 'package:open_thermal_print/protocol.dart';

void main() {
  test('crc8 and frames match known-good bytes', () {
    expect(hex(Mxw.status()), '22 21 a1 00 01 00 00 00 ff');
    expect(hex(buildFrame(Dialect.catPrinter, 0xA1, [0x30, 0x00])), '51 78 a1 00 02 00 30 00 f9 ff');
    expect(hex(buildFrame(Dialect.catPrinter, 0xA6, [0x05])), '51 78 a6 00 01 00 05 1b ff');
  });

  test('start print encodes row count little-endian', () {
    final f = Mxw.startPrint(0x0123);
    expect(f.sublist(6, 10), [0x23, 0x01, 0x30, 0x00]);
  });
}
