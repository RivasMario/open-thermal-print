import 'dart:typed_data';

/// Frame dialects. See docs/PROTOCOL.md.
enum Dialect {
  /// `51 78` frames (most "cat printer" models).
  catPrinter(0x51, 0x78),

  /// `22 21` frames (MXW01, V5X family).
  mxw(0x22, 0x21);

  const Dialect(this.m0, this.m1);
  final int m0;
  final int m1;
}

/// CRC-8, polynomial 0x07, init 0x00, no reflection.
int crc8(List<int> data) {
  var crc = 0;
  for (final b in data) {
    crc ^= b & 0xFF;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x07) & 0xFF : (crc << 1) & 0xFF;
    }
  }
  return crc;
}

/// Build one frame: magic cmd type len_lo len_hi data crc8 FF.
Uint8List buildFrame(Dialect d, int cmd, [List<int> data = const [], int type = 0]) {
  final n = data.length;
  return Uint8List.fromList([
    d.m0, d.m1, cmd, type, n & 0xFF, n >> 8,
    ...data,
    crc8(data),
    0xFF,
  ]);
}

class Frame {
  Frame(this.cmd, this.type, this.data);
  final int cmd;
  final int type;
  final Uint8List data;

  @override
  String toString() => 'cmd=${cmd.toRadixString(16)} type=$type data=${hex(data)}';
}

/// Parse a notification. Returns null if it is not a well-formed frame.
/// Some vendor firmware sends frames whose checksum is not valid, so the
/// checksum is not enforced here.
Frame? parseFrame(Dialect d, List<int> raw) {
  if (raw.length < 7 || raw[0] != d.m0 || raw[1] != d.m1) return null;
  final n = raw[4] | (raw[5] << 8);
  if (raw.length < 6 + n) return null;
  return Frame(raw[2], raw[3], Uint8List.fromList(raw.sublist(6, 6 + n)));
}

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');

/// Commands for the `22 21` dialect.
class Mxw {
  static const d = Dialect.mxw;
  static Uint8List status() => buildFrame(d, 0xA1, [0x00]);
  static Uint8List density(int level) => buildFrame(d, 0xA2, [level.clamp(0, 255)]);
  static Uint8List startPrint(int lines, {bool gray = false}) =>
      buildFrame(d, 0xA9, [lines & 0xFF, lines >> 8, 0x30, gray ? 0x02 : 0x00]);
  static Uint8List finishPrint() => buildFrame(d, 0xAD, [0x00]);
}
