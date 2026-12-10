import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'challenge.dart';
import 'imaging.dart';
import 'protocol.dart';

Uuid _u16(String s) => Uuid.parse('0000$s-0000-1000-8000-00805f9b34fb');

/// Services that carry the protocol (see docs/PROTOCOL.md).
final knownServices = <Uuid>[
  _u16('af30'), _u16('ae30'), _u16('ff00'), _u16('200a'), _u16('ae00'), _u16('ab00'), _u16('ae80'),
  Uuid.parse('49535343-fe7d-4ae5-8fa9-9fafd205e455'),
];

/// Advertised name prefixes that use the `22 21` dialect.
const _mxwNames = ['MXW01', 'MXW009', 'MXW010', 'V5X'];

class PrinterLink {
  PrinterLink(this.ble, this.device, this.log);

  final FlutterReactiveBle ble;
  final DiscoveredDevice device;
  final void Function(String) log;

  late Dialect dialect;
  QualifiedCharacteristic? _cmd;
  QualifiedCharacteristic? _data;
  QualifiedCharacteristic? _notify;
  StreamSubscription<ConnectionStateUpdate>? _conn;
  StreamSubscription<List<int>>? _notifySub;
  ChallengeResponder? _challenge;
  int _mtu = 23;

  final _frames = StreamController<Frame>.broadcast();
  bool _paused = false;

  String get name => device.name.isEmpty ? device.id : device.name;

  Future<void> connect() async {
    final advertisesAf30 = device.serviceUuids.contains(_u16('af30'));
    dialect = (advertisesAf30 || _mxwNames.any((p) => device.name.toUpperCase().startsWith(p)))
        ? Dialect.mxw
        : Dialect.catPrinter;
    _challenge = await ChallengeResponder.load();
    final ready = Completer<void>();
    _conn = ble
        .connectToDevice(id: device.id, connectionTimeout: const Duration(seconds: 15))
        .listen((u) {
      log('link: ${u.connectionState.name}');
      if (u.connectionState == DeviceConnectionState.connected && !ready.isCompleted) ready.complete();
      if (u.failure != null && !ready.isCompleted) ready.completeError(u.failure!.message);
    }, onError: (Object e) {
      if (!ready.isCompleted) ready.completeError(e);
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
    }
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

      final c1 = find('01'), c2 = find('02'), c3 = find('03');
      if (c1 != null && (c1.isWritableWithoutResponse || c1.isWritableWithResponse)) {
        _cmd = q(s, c1);
        if (c2 != null && c2.isNotifiable) _notify = q(s, c2);
        if (c3 != null && (c3.isWritableWithoutResponse || c3.isWritableWithResponse)) _data = q(s, c3);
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

  void _onNotify(List<int> raw) {
    log('<- ${hex(raw)}');
    final f = parseFrame(dialect, raw);
    if (f == null) return;
    if (dialect == Dialect.mxw && f.cmd == 0xAE) {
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
    _frames.add(f);
  }

  Future<void> _write(QualifiedCharacteristic c, Uint8List bytes, {bool quiet = false}) async {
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
    if (dialect == Dialect.mxw) await _write(_cmd!, Mxw.status());
  }

  Future<void> setDensity(int level) async {
    if (dialect == Dialect.mxw) await _write(_cmd!, Mxw.density(level));
  }

  /// Print a packed bitmap. [onProgress] gets 0..1.
  Future<void> printBitmap(Bitmap bmp, {required int density, void Function(double)? onProgress}) async {
    if (dialect != Dialect.mxw) {
      throw UnsupportedError('Printing for the 51 78 dialect is not implemented yet');
    }
    await setDensity(density);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final ack = _await(0xA9, const Duration(seconds: 5));
    await _write(_cmd!, Mxw.startPrint(bmp.rows));
    final f = await ack;
    if (f == null) {
      log('no A9 reply; sending anyway');
    } else if (f.data.isNotEmpty && f.data[0] != 0) {
      throw StateError('Printer refused job, status ${f.data[0].toRadixString(16)}');
    }

    final chunk = (_mtu - 3).clamp(20, 240);
    final total = bmp.bytes.length;
    for (var off = 0; off < total; off += chunk) {
      while (_paused) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final end = (off + chunk).clamp(0, total);
      await _write(_data!, Uint8List.sublistView(bmp.bytes, off, end), quiet: true);
      onProgress?.call(end / total);
      // Small gap so cheap firmware keeps up.
      await Future<void>.delayed(const Duration(milliseconds: 8));
    }
    log('sent $total bytes (${bmp.rows} rows)');
    await _write(_cmd!, Mxw.finishPrint());
  }

  Future<void> disconnect() async {
    await _notifySub?.cancel();
    await _conn?.cancel();
    await _frames.close();
  }
}
