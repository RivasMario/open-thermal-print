import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:open_thermal_print/compose.dart';
import 'package:open_thermal_print/imaging.dart';
import 'package:open_thermal_print/main.dart';
import 'package:open_thermal_print/printer.dart';
import 'package:open_thermal_print/protocol.dart';
import 'package:open_thermal_print/theme.dart';
import 'package:open_thermal_print/widgets/receipt_preview.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    // Density presets: "5178AF000200" + "8214F0" + "FF" etc.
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

  test('Atkinson, Floyd-Steinberg, threshold dithering and contrast', () {
    final gray = img.Image(width: 64, height: 16);
    img.fill(gray, color: img.ColorRgb8(180, 180, 180));

    int countBlack(img.Image im) {
      var n = 0;
      for (var y = 0; y < im.height; y++) {
        for (var x = 0; x < im.width; x++) {
          final r = im.getPixel(x, y).r;
          expect(r == 0 || r == 255, isTrue);
          if (r == 0) n++;
        }
      }
      return n;
    }

    final (atkImg, atkBmp) = prepare(gray, ditherMode: DitherMode.atkinson);
    final (fsImg, fsBmp) = prepare(gray, ditherMode: DitherMode.floydSteinberg);
    final (thImg, thBmp) = prepare(gray, ditherMode: DitherMode.threshold);

    expect(atkBmp.width, headWidth);
    expect(fsBmp.width, headWidth);
    expect(thBmp.width, headWidth);
    expect(atkBmp.bytes.length, atkBmp.rows * 48);

    final atkBlack = countBlack(atkImg);
    final fsBlack = countBlack(fsImg);
    final thBlack = countBlack(thImg);

    // Threshold on uniform 180 (>= 128) yields pure white; both dithers emit dots.
    expect(thBlack, 0);
    expect(atkBlack, greaterThan(0));
    expect(fsBlack, greaterThan(0));
    // Atkinson diffuses 75% of error, keeping light highlights cleaner than Floyd-Steinberg.
    expect(atkBlack, lessThan(fsBlack));

    // Higher contrast pushes dark mid-gray (110) darker than lower contrast.
    final darkMid = img.Image(width: 32, height: 8);
    img.fill(darkMid, color: img.ColorRgb8(110, 110, 110));
    final (hiConImg, _) = prepare(darkMid, contrast: 1.8, ditherMode: DitherMode.atkinson);
    final (loConImg, _) = prepare(darkMid, contrast: 0.6, ditherMode: DitherMode.atkinson);
    expect(countBlack(hiConImg), greaterThan(countBlack(loConImg)));
  });

  test('paper length estimation helpers', () {
    expect(rowsToMm(0), 0.0);
    expect(rowsToMm(-5), 0.0);
    expect(rowsToMm(80), 10.0);
    expect(rowsToMm(384), 48.0);
    expect(formatPaperLength(0), '0 mm');
    expect(formatPaperLength(4), '0.5 mm');
    expect(formatPaperLength(32), '4.0 mm');
    expect(formatPaperLength(80), '10 mm');
    expect(formatPaperLength(384), '48 mm');
  });

  test('parsePrinterStatus decodes MXW01 and classic frames safely', () {
    final mxwOk = Frame(0xA1, 0, Uint8List.fromList([0, 0, 0, 82, 34, 0, 0, 0]));
    final s1 = parsePrinterStatus(Dialect.mxw, mxwOk);
    expect(s1, isNotNull);
    expect(s1!.battery, 82);
    expect(s1.temperature, 34);
    expect(s1.hasWarning, isFalse);

    final mxwNoPaper = Frame(0xA1, 0, Uint8List.fromList([0, 0, 0, 50, 30, 0, 1, 9]));
    final s2 = parsePrinterStatus(Dialect.mxw, mxwNoPaper);
    expect(s2!.outOfPaper, isTrue);
    expect(s2.warning, 'Out of paper');

    final catLowBat = Frame(0xA3, 0, Uint8List.fromList([0x08]));
    final s3 = parsePrinterStatus(Dialect.catPrinter, catLowBat);
    expect(s3!.lowBattery, isTrue);
    expect(s3.warning, 'Low battery');

    expect(parsePrinterStatus(Dialect.mxw, Frame(0xA1, 0, Uint8List(3))), isNull);
    expect(parsePrinterStatus(Dialect.catPrinter, Frame(0xA2, 0, Uint8List(1))), isNull);
  });

  test('theme mode persistence helpers round-trip', () {
    for (final mode in ThemeMode.values) {
      expect(themeModeFromString(themeModeToString(mode)), mode);
    }
    expect(themeModeFromString(null), ThemeMode.system);
    expect(themeModeFromString('unknown'), ThemeMode.system);
  });

  testWidgets('Home UI renders cleanly and opens About & Privacy sheet', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const OtpApp());
    await tester.pumpAndSettle();

    expect(find.text('Thermal Print'), findsOneWidget);
    expect(find.text('No printer connected'), findsOneWidget);
    expect(find.text('Photo'), findsWidgets);
    expect(find.text('Text'), findsOneWidget);
    expect(find.text('QR Code'), findsOneWidget);
    expect(find.text('Banner'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
    expect(find.text('Printer'), findsOneWidget);

    // Open About & Privacy sheet
    await tester.tap(find.byTooltip('About & Privacy'));
    await tester.pumpAndSettle();
    expect(find.text('Open Thermal Print'), findsOneWidget);
    expect(find.text('100% Offline  ·  Bluetooth Only'), findsOneWidget);
  });

  testWidgets('ThermalReceiptPreview displays paper length and saved badge', (tester) async {
    final png = Uint8List.fromList(img.encodePng(testPattern()));
    var queued = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ThermalReceiptPreview(
              previewPng: png,
              totalRows: 160,
              savedRows: 32,
              ditherLabel: 'Atkinson',
              onAddToQueue: () => queued = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Thermal Preview'), findsOneWidget);
    expect(find.text('20 mm  ·  160 lines'), findsOneWidget);
    expect(find.text('Saved 4.0 mm'), findsOneWidget);
    expect(find.text('Atkinson'), findsOneWidget);

    await tester.ensureVisible(find.text('Add to queue'));
    await tester.tap(find.text('Add to queue'));
    expect(queued, isTrue);
  });

  test('decorate rotates landscape image 90 degrees to print lengthways', () {
    final wide = img.Image(width: 400, height: 200);
    final rotated = decorate(wide, rotate: 90);
    expect(rotated.width, headWidth);
    expect(rotated.height, greaterThan(rotated.width));
  });
}
