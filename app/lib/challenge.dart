import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// Answers the printer's `B3` challenge (MXW01 family).
///
/// The device-specific constants are NOT part of this repository. Put them in
/// `assets/local/challenge.json` (git-ignored) to enable this; see
/// docs/BUILDING.md. Without the file, challenges are logged and ignored.
class ChallengeResponder {
  ChallengeResponder._(this._mask, this._keyTemplate);

  /// 10 ints; -1 is replaced with the "a" time byte, -2 with the "i" time byte.
  final List<int> _mask;

  /// Key text with `{i}` and `{a}` placeholders (2 hex chars each).
  final String _keyTemplate;

  static Future<ChallengeResponder?> load() async {
    try {
      final j = jsonDecode(await rootBundle.loadString('assets/local/challenge.json'));
      return ChallengeResponder._(List<int>.from(j['mask']), j['keyTemplate'] as String);
    } catch (_) {
      return null;
    }
  }

  /// [challenge] is the 10-byte payload from the printer.
  Uint8List respond(List<int> challenge, {DateTime? now}) {
    final ms = (now ?? DateTime.now()).millisecondsSinceEpoch.toString();
    final last4 = ms.substring(ms.length - 4);
    final iVal = int.parse(last4.substring(0, 2));
    final aVal = int.parse(last4.substring(2, 4));
    String h2(int v) => v.toRadixString(16).padLeft(2, '0');

    final mask = _mask.map((m) => m == -1 ? aVal : (m == -2 ? iVal : m)).toList();
    final msg = StringBuffer();
    for (var k = 0; k < 10; k++) {
      msg.write(h2(challenge[k] ^ mask[k]));
    }
    final key = _keyTemplate.replaceAll('{i}', h2(iVal)).replaceAll('{a}', h2(aVal));
    final mac = Hmac(sha256, utf8.encode(key))
        .convert(utf8.encode(msg.toString().toUpperCase()))
        .toString()
        .toUpperCase();

    final hexOut = '2221B3002200${mac.substring(0, 2)}${h2(aVal)}'
        '${mac.substring(2, mac.length - 6)}${h2(iVal)}${mac.substring(mac.length - 6)}00FF';
    final out = Uint8List(hexOut.length ~/ 2);
    for (var k = 0; k < out.length; k++) {
      out[k] = int.parse(hexOut.substring(2 * k, 2 * k + 2), radix: 16);
    }
    return out;
  }
}
