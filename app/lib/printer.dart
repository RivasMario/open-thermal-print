import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'challenge.dart';
import 'imaging.dart';
import 'protocol.dart';

/// Parsed live status reported by a connected printer.
class PrinterStatus {
  const PrinterStatus({
    this.battery,
    this.temperature,
    this.outOfPaper = false,
    this.overheated = false,
    this.lowBattery = false,
    this.coverOpen = false,
  });

  /// Battery percentage (0..100) when reported by the printer.
  final int? battery;

  /// Print-head temperature in °C when reported by the printer.
  final int? temperature;
  final bool outOfPaper;
  final bool overheated;
  final bool lowBattery;
  final bool coverOpen;

  /// Human-readable alert when an error condition is active, or null if healthy.
  String? get warning {
    if (outOfPaper) return 'Out of paper';
    if (coverOpen) return 'Cover open';
    if (overheated) return 'Overheated';
    if (lowBattery) return 'Low battery';
    return null;
  }

  bool get hasWarning => warning != null;
}

/// Decode a status reply frame for either supported dialect.
PrinterStatus? parsePrinterStatus(Dialect dialect, Frame frame) {
  if (dialect == Dialect.mxw && frame.cmd == 0xA1 && frame.data.length >= 8) {
    final bat = frame.data[3];
    final temp = frame.data[4];
    final errFlag = frame.data[6];
    final errCode = frame.data[7];
    return PrinterStatus(
      battery: (bat >= 0 && bat <= 100) ? bat : null,
      temperature: (temp > 0 && temp < 120) ? temp : null,
      outOfPaper: errFlag != 0 && (errCode == 1 || errCode == 9),
      overheated: errFlag != 0 && errCode == 4,
      lowBattery: errFlag != 0 && errCode == 8,
    );
  }
  if (dialect == Dialect.catPrinter && frame.cmd == 0xA3 && frame.data.isNotEmpty) {
    final flags = frame.data[0];
    return PrinterStatus(
      outOfPaper: (flags & 0x01) != 0,
      coverOpen: (flags & 0x02) != 0,
      overheated: (flags & 0x04) != 0,
      lowBattery: (flags & 0x08) != 0,
    );
  }
  return null;
}

Uuid _u16(String s) => Uuid.parse('0000$s-0000-1000-8000-00805f9b34fb');

/// Services that carry the protocol (see docs/PROTOCOL.md).
final knownServices = <Uuid>[
  _u16('af30'), _u16('ae30'), _u16('ff00'), _u16('200a'), _u16('ae00'), _u16('ab00'), _u16('ae80'),
  Uuid.parse('49535343-fe7d-4ae5-8fa9-9fafd205e455'),
];

/// Advertised name prefixes that use the `22 21` dialect.
const _mxwNames = ['MXW01', 'MXW009', 'MXW010', 'V5X'];

/// Advertised name prefixes known to use classic `51 78` even when advertising `AF30`.
const _classicNames = ['SC03', 'X6', 'X5', 'GB0', 'GT0', 'MX0', 'V5G'];

class PrinterLink {
  PrinterLink(this.ble, this.device, this.log, {this.onDisconnected});

  final FlutterReactiveBle ble;
  final DiscoveredDevice device;
  final void Function(String) log;
  final VoidCallback? onDisconnected;

  late Dialect dialect;
  QualifiedCharacteristic? _cmd;
  QualifiedCharacteristic? _data;
  QualifiedCharacteristic? _notify;
  QualifiedCharacteristic? _auxNotify;
  StreamSubscription<ConnectionStateUpdate>? _conn;
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<List<int>>? _auxNotifySub;
  ChallengeResponder? _challenge;
  int _mtu = 23;

  final _frames = StreamController<Frame>.broadcast();
  final ValueNotifier<PrinterStatus?> status = ValueNotifier<PrinterStatus?>(null);
  bool _connected = false;
  bool _paused = false;
  bool _disposed = false;

  bool get isConnected => _connected && !_disposed;
  String get name => device.name.isEmpty ? device.id : device.name;

  void _handleRemoteDisconnect() {
    if (_disposed) return;
    _connected = false;
    unawaited(_auxNotifySub?.cancel());
    _auxNotifySub = null;
    unawaited(_notifySub?.cancel());
    _notifySub = null;
    onDisconnected?.call();
  }

  Future<void> connect() async {
    final upper = device.name.trim().toUpperCase();
    final isKnownMxw = _mxwNames.any(upper.startsWith);
    final isKnownClassic = _classicNames.any(upper.startsWith);
    final advertisesAf30 = device.serviceUuids.contains(_u16('af30'));
    dialect = isKnownMxw
        ? Dialect.mxw
        : (isKnownClassic ? Dialect.catPrinter : (advertisesAf30 ? Dialect.mxw : Dialect.catPrinter));
    _challenge = await ChallengeResponder.load();
    final ready = Completer<void>();
    _conn = ble
        .connectToDevice(id: device.id, connectionTimeout: const Duration(seconds: 15))
        .listen((u) {
      log('link: ${u.connectionState.name}');
      if (u.connectionState == DeviceConnectionState.connected) {
        _connected = true;
        if (!ready.isCompleted) ready.complete();
      } else if (u.connectionState == DeviceConnectionState.disconnected) {
        final wasConnected = _connected;
        _connected = false;
        if (!ready.isCompleted) {
          ready.completeError(u.failure?.message ?? 'Disconnected before ready');
        } else if (wasConnected) {
          _handleRemoteDisconnect();
        }
      }
      if (u.failure != null && !ready.isCompleted) ready.completeError(u.failure!.message);
    }, onError: (Object e) {
      if (!ready.isCompleted) {
        ready.completeError(e);
      } else if (_connected) {
        _handleRemoteDisconnect();
      }
    }, onDone: () {
      if (_connected) _handleRemoteDisconnect();
    });
    await ready.future;

    try {
      _mtu = await ble.requestMtu(deviceId: device.id, mtu: 247);
    } catch (_) {}
    log('mtu $_mtu');

    await ble.discoverAllServices(device.id);
    final services = await ble.getDiscoveredServices(device.id);
    for (final s in services) {
      log('service ${s.id}');
      for (final c in s.characteristics) {
        final p = [
          if (c.isWritableWithoutResponse) 'wnr',
          if (c.isWritableWithResponse) 'w',
          if (c.isNotifiable) 'n',
          if (c.isIndicatable) 'i',
          if (c.isReadable) 'r',
        ].join(',');
        log('  ${c.id} $p');
      }
    }
    _pickCharacteristics(services);
    log('cmd=${_cmd?.characteristicId} data=${_data?.characteristicId} notify=${_notify?.characteristicId} dialect=${dialect.name}');
    if (_cmd == null) throw StateError('No writable characteristic found');

    if (_notify != null) {
      _notifySub = ble.subscribeToCharacteristic(_notify!).listen(_onNotify, onError: (Object e) => log('notify error $e'));
      // Let Android finish writing the CCCD descriptor before the first command.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await _probeDialect();
    }
  }

  /// Probe the connected printer with status requests so we lock onto whichever dialect
  /// (`22 21` or `51 78`) actually responds, even if the advertised service UUID is ambiguous.
  Future<void> _probeDialect() async {
    final order = dialect == Dialect.mxw
        ? [Dialect.mxw, Dialect.catPrinter]
        : [Dialect.catPrinter, Dialect.mxw];
    for (final candidate in order) {
      if (!isConnected) return;
      final expectedCmd = candidate == Dialect.mxw ? 0xA1 : 0xA3;
      final waiter = _frames.stream
          .firstWhere((f) => f.cmd == expectedCmd)
          .timeout(const Duration(milliseconds: 1000))
          .then<Frame?>((f) => f)
          .catchError((_) => null);
      await _write(_cmd!, candidate == Dialect.mxw ? Mxw.status() : Cat.status());
      final reply = await waiter;
      if (reply != null) {
        dialect = candidate;
        log('dialect confirmed: ${dialect.name}');
        return;
      }
    }
    log('no status reply; keeping dialect=${dialect.name}');
  }

  void _pickCharacteristics(List<Service> services) {
    QualifiedCharacteristic q(Service s, Characteristic c) =>
        QualifiedCharacteristic(serviceId: s.id, characteristicId: c.id, deviceId: device.id);

    // Preferred, well-known layout: xx01 command, xx02 notify, xx03 data.
    for (final s in services) {
      if (!knownServices.contains(s.id)) continue;
      Characteristic? find(String suffix) {
        for (final c in s.characteristics) {
          if (c.id.toString().toLowerCase().substring(4, 8).endsWith(suffix)) return c;
        }
        return null;
      }

      final c1 = find('01'), c2 = find('02'), c3 = find('03'), c4 = find('04');
      if (c1 != null && (c1.isWritableWithoutResponse || c1.isWritableWithResponse)) {
        _cmd = q(s, c1);
        if (c2 != null && c2.isNotifiable) _notify = q(s, c2);
        if (c3 != null && (c3.isWritableWithoutResponse || c3.isWritableWithResponse)) _data = q(s, c3);
        if (c4 != null && c4.isNotifiable && c4.id != c2?.id) _auxNotify = q(s, c4);
      }
      if (_cmd != null) break;
    }
    // Fallback: first writable and first notifiable characteristic in a known service, then anywhere.
    for (final pass in [true, false]) {
      for (final s in services) {
        if (pass && !knownServices.contains(s.id)) continue;
        for (final c in s.characteristics) {
          if (_cmd == null && (c.isWritableWithoutResponse || c.isWritableWithResponse)) _cmd = q(s, c);
          if (_notify == null && c.isNotifiable) _notify = q(s, c);
        }
      }
    }
    _data ??= _cmd;
  }

  void _onAuxNotify(List<int> raw) {
    log('<- [aux] ${hex(raw)}');
    if (_gapReadings != null && raw.length == 11) _onGapReading((raw[7] << 8) | raw[8]);
  }

  void _onNotify(List<int> raw) {
    log('<- ${hex(raw)}');
    // During gap learning the printer streams 11-byte sensor frames; the reading is bytes 7..8.
    if (_gapReadings != null && raw.length == 11) _onGapReading((raw[7] << 8) | raw[8]);
    Frame? f = parseFrame(dialect, raw);
    if (f == null) {
      final alt = dialect == Dialect.mxw ? Dialect.catPrinter : Dialect.mxw;
      final altFrame = parseFrame(alt, raw);
      if (altFrame != null) {
        dialect = alt;
        f = altFrame;
        log('auto-switched dialect to ${dialect.name} from reply');
      }
    }
    if (f == null) return;
    if (dialect == Dialect.mxw && f.cmd == 0xB2) _gapAcked = true;
    if (f.cmd == 0xAE) {
      _paused = f.data.isNotEmpty && f.data[0] != 0;
      log(_paused ? 'printer busy, pausing' : 'printer ready, resuming');
    }
    if (dialect == Dialect.mxw && f.cmd == 0xB3 && f.data.length >= 10) {
      if (_challenge == null) {
        log('printer sent a challenge, but assets/local/challenge.json is missing');
      } else {
        unawaited(_write(_cmd!, _challenge!.respond(f.data)));
      }
    }
    final parsedStatus = parsePrinterStatus(dialect, f);
    if (parsedStatus != null && !_disposed) {
      status.value = parsedStatus;
    }
    _frames.add(f);
  }

  Future<void> _write(QualifiedCharacteristic c, Uint8List bytes, {bool quiet = false}) async {
    if (!isConnected) throw StateError('Printer disconnected');
    if (!quiet) log('-> ${hex(bytes)}');
    await ble.writeCharacteristicWithoutResponse(c, value: bytes);
  }

  Future<Frame?> _await(int cmd, Duration timeout) async {
    try {
      return await _frames.stream.firstWhere((f) => f.cmd == cmd).timeout(timeout);
    } on TimeoutException {
      return null;
    }
  }

  Future<void> requestStatus() async {
    await _write(_cmd!, dialect == Dialect.mxw ? Mxw.status() : Cat.status());
  }

  Future<void> setDensity(int level) async {
    if (dialect == Dialect.mxw) await _write(_cmd!, Mxw.density(level));
  }

  // ---------------- Label (gap) paper, 22 21 printers ----------------

  /// Saved gap-sensor threshold from [learnGap]; null until learned.
  int? gapThreshold;
  /// Number of 11-byte sensor readings observed during the last [learnGap] call.
  int lastGapReadingsCount = 0;
  bool _gapAcked = false;
  List<int>? _gapReadings;

  /// Feed label paper and learn the gap sensor level. Returns the threshold, or null.
  Future<int?> learnGap({Duration timeout = const Duration(seconds: 12)}) async {
    if (dialect != Dialect.mxw) throw UnsupportedError('Gap learning is only known for 22 21 printers');
    if (!isConnected) throw StateError('Printer disconnected');
    _gapReadings = [];
    lastGapReadingsCount = 0;
    _gapAcked = false;
    gapThreshold = null;
    if (_auxNotify != null) {
      _auxNotifySub = ble
          .subscribeToCharacteristic(_auxNotify!)
          .listen(_onAuxNotify, onError: (Object e) => log('aux notify error $e'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    try {
      await _write(_cmd!, Mxw.learnGap());
      final start = DateTime.now();
      final deadline = start.add(timeout);
      while (isConnected && DateTime.now().isBefore(deadline) && gapThreshold == null) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (_gapAcked && lastGapReadingsCount == 0 && DateTime.now().difference(start) >= const Duration(seconds: 4)) {
          break;
        }
      }
    } finally {
      await _auxNotifySub?.cancel();
      _auxNotifySub = null;
      _gapReadings = null;
    }
    log(gapThreshold == null
        ? (lastGapReadingsCount == 0 ? 'gap sensor not reported (0 readings)' : 'gap not found ($lastGapReadingsCount readings)')
        : 'gap threshold $gapThreshold');
    return gapThreshold;
  }

  void _onGapReading(int v) {
    final r = _gapReadings!..add(v);
    lastGapReadingsCount = r.length;
    if (r.length < 4) return;
    final last = r.sublist(r.length - 4);
    final avg = last.reduce((a, b) => a + b) ~/ 4;
    var varSum = 0.0;
    for (final x in last) {
      varSum += (avg - x) * (avg - x).toDouble();
    }
    // Same rule the vendor app uses: a jump of this size means the sensor crossed a gap.
    if (varSum / 4 >= 40 * 40) gapThreshold = avg;
  }

  Future<void> feedToGap() async {
    final t = gapThreshold;
    if (dialect != Dialect.mxw || t == null) return;
    await _write(_cmd!, Mxw.feedToGap(t));
  }

  // ---------------- Printing ----------------

  /// Print a packed bitmap. [onProgress] gets 0..1. [label] stops at the next gap afterwards.
  Future<void> printBitmap(Bitmap bmp,
      {required int density, bool label = false, void Function(double)? onProgress}) async {
    if (dialect == Dialect.mxw) {
      await _printMxw(bmp, density: density, label: label, onProgress: onProgress);
    } else {
      await _printCat(bmp, density: density, onProgress: onProgress);
    }
  }

  Future<void> _stream(QualifiedCharacteristic c, List<Uint8List> pieces, void Function(double)? onProgress) async {
    final total = pieces.fold<int>(0, (a, b) => a + b.length);
    var sent = 0;
    for (final piece in pieces) {
      while (_paused && isConnected) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (!isConnected) throw StateError('Printer disconnected during print');
      await _write(c, piece, quiet: true);
      sent += piece.length;
      onProgress?.call(sent / total);
      // Small gap so cheap firmware keeps up.
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  List<Uint8List> _chunks(Uint8List bytes) {
    final size = (_mtu - 3).clamp(20, 240);
    return [for (var o = 0; o < bytes.length; o += size) Uint8List.sublistView(bytes, o, (o + size).clamp(0, bytes.length))];
  }

  Future<void> _printMxw(Bitmap bmp, {required int density, required bool label, void Function(double)? onProgress}) async {
    if (!isConnected) throw StateError('Printer disconnected — reconnect and try again.');
    await setDensity(density);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final ack = _await(0xA9, const Duration(seconds: 5));
    await _write(_cmd!, Mxw.startPrint(bmp.rows, mode: label ? MxwMode.label : MxwMode.mono));
    final f = await ack;
    if (f == null) {
      throw StateError('Printer did not acknowledge print job — reconnect and try again.');
    } else if (f.data.isNotEmpty && f.data[0] != 0) {
      throw StateError('Printer refused job, status ${f.data[0].toRadixString(16)}');
    }
    await _stream(_data!, _chunks(bmp.bytes), onProgress);
    log('sent ${bmp.bytes.length} bytes (${bmp.rows} rows)');
    final done = _await(0xAA, Duration(seconds: 15 + bmp.rows ~/ 15));
    await _write(_cmd!, Mxw.finishPrint());
    final doneFrame = await done;
    if (doneFrame == null) {
      log('no print-complete signal');
      if (!isConnected) throw StateError('Printer disconnected before finishing.');
    } else {
      log('printer reports done');
    }
    if (label) await feedToGap();
  }

  Future<void> _printCat(Bitmap bmp, {required int density, void Function(double)? onProgress}) async {
    // Sequence follows the vendor app and two open implementations (docs/PROTOCOL.md).
    final energy = Cat.energyForDensity(density);
    final pre = <Uint8List>[
      Cat.status(),
      Cat.quality200dpi(),
      Cat.energy(energy),
      Cat.imageMode(),
      Cat.speed(10),
      Cat.latticeStart(),
    ];
    for (final p in pre) {
      await _write(_cmd!, p);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    final rb = bmp.width ~/ 8;
    final rows = <Uint8List>[for (var r = 0; r < bmp.rows; r++) Cat.row(Uint8List.sublistView(bmp.bytes, r * rb, (r + 1) * rb))];
    // Pack several row frames per write.
    final packed = <Uint8List>[];
    final size = (_mtu - 3).clamp(20, 240);
    var buf = BytesBuilder();
    for (final r in rows) {
      if (buf.length + r.length > size) {
        packed.add(buf.takeBytes());
      }
      buf.add(r);
    }
    if (buf.length > 0) packed.add(buf.takeBytes());
    await _stream(_cmd!, packed, onProgress);
    for (final p in [Cat.speed(25), Cat.latticeEnd(), Cat.status()]) {
      await _write(_cmd!, p);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    log('sent ${bmp.rows} rows');
  }

  Future<void> disconnect() async {
    if (_disposed) return;
    _connected = false;
    _disposed = true;
    await _auxNotifySub?.cancel();
    await _notifySub?.cancel();
    await _conn?.cancel();
    await _frames.close();
    status.dispose();
  }
}
