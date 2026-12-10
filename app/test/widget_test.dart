import 'package:flutter_test/flutter_test.dart';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:open_thermal_print/compose.dart';
import 'package:open_thermal_print/imaging.dart';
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

  test('51 78 frames match vendor and open-source bytes', () {
    // Fun Print's density presets: "5178AF000200" + "8214F0" + "FF" etc.
    expect(hex(Cat.energy(0x1482)), '51 78 af 00 02 00 82 14 f0 ff');
    expect(hex(Cat.energy(0x1D4C)), '51 78 af 00 02 00 4c 1d f4 ff');
    expect(hex(Cat.energy(0x2616)), '51 78 af 00 02 00 16 26 db ff');
    expect(Cat.energyForDensity(25), 0x1482);
    expect(Cat.energyForDensity(50), 0x1D4C);
    expect(Cat.energyForDensity(75), 0x2616);
    // Lattice frames as published by rbaron/catprinter.
    expect(hex(Cat.latticeStart()), '51 78 a6 00 0b 00 aa 55 17 38 44 5f 5f 5f 44 38 2c a1 ff');
    expect(hex(Cat.latticeEnd()), '51 78 a6 00 0b 00 aa 55 17 00 00 00 00 00 00 00 17 11 ff');
  });

  test('22 21 label commands', () {
    expect(hex(Mxw.learnGap()), '22 21 b2 00 01 00 00 00 ff');
    expect(hex(Mxw.startPrint(240, mode: MxwMode.label)), startsWith('22 21 a9 00 04 00 f0 00 30 01'));
  });

  test('paper savers', () {
    Bitmap make(List<bool> rows) {
      final b = Uint8List(rows.length * 48);
      for (var r = 0; r < rows.length; r++) {
        if (rows[r]) b[r * 48] = 1;
      }
      return Bitmap(384, rows.length, b);
    }

    final b = make([false, false, true, ...List.filled(40, false), true, false]);
    expect(trimBlankRows(b, keep: 0).rows, 42);
    expect(collapseBlankRuns(trimBlankRows(b, keep: 0), maxRun: 10).rows, 12);
    expect(concat([make([true]), make([true, true])], gap: 5).rows, 8);
  });

  test('collage and bitmap round trip', () {
    final a = img.Image(width: 100, height: 50);
    final c = renderCollage([a, a, a], columns: 2, gap: 6);
    expect(c.width, 384);
    final b = Bitmap(384, 1, Uint8List(48)..[0] = 1);
    final back = bitmapToImage(b);
    expect(back.getPixel(0, 0).r, 0);
    expect(back.getPixel(1, 0).r, 255);
  });
}
