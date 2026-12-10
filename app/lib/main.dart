import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat, PictureRecorder;

import 'package:flutter/material.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import 'imaging.dart';
import 'printer.dart';

void main() => runApp(const OtpApp());

class OtpApp extends StatelessWidget {
  const OtpApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Open Thermal Print',
        theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
        darkTheme: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark, useMaterial3: true),
        home: const HomePage(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _ble = FlutterReactiveBle();
  final _found = <String, DiscoveredDevice>{};
  final _log = <String>[];
  StreamSubscription<DiscoveredDevice>? _scan;
  PrinterLink? _link;
  bool _busy = false;

  img.Image? _source;
  img.Image? _preview;
  Bitmap? _bitmap;
  double _density = 60;
  double _gamma = 1.0;
  bool _lsbFirst = true;
  bool _dither = true;
  double _progress = 0;
  final _text = TextEditingController();

  void log(String s) {
    debugPrint('[otp] $s');
    if (!mounted) return;
    setState(() {
      _log.insert(0, s);
      if (_log.length > 300) _log.removeLast();
    });
  }

  @override
  void dispose() {
    _scan?.cancel();
    _link?.disconnect();
    super.dispose();
  }

  // ---------- Bluetooth ----------

  Future<void> _startScan() async {
    final perms = await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
    if (perms.values.any((p) => !p.isGranted)) {
      log('Bluetooth permission denied');
      return;
    }
    await _scan?.cancel();
    setState(_found.clear);
    log('scanning');
    _scan = _ble.scanForDevices(withServices: const [], scanMode: ScanMode.lowLatency).listen((d) {
      final known = d.serviceUuids.any(knownServices.contains);
      if (!known) return;
      if (!_found.containsKey(d.id)) log('found ${d.name} ${d.id} rssi ${d.rssi}');
      setState(() => _found[d.id] = d);
    }, onError: (Object e) => log('scan error: $e'));
    Future.delayed(const Duration(seconds: 12), () => _scan?.cancel());
  }

  Future<void> _connect(DiscoveredDevice d) async {
    await _scan?.cancel();
    await _link?.disconnect();
    setState(() => _link = null);
    final link = PrinterLink(_ble, d, log);
    setState(() => _busy = true);
    try {
      await link.connect();
      setState(() => _link = link);
      await link.requestStatus();
    } catch (e) {
      log('connect failed: $e');
      await link.disconnect();
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    await _link?.disconnect();
    setState(() => _link = null);
    log('disconnected');
  }

  // ---------- Content ----------

  Future<void> _pickImage() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (f == null) return;
    final decoded = img.decodeImage(await f.readAsBytes());
    if (decoded == null) return log('could not decode image');
    _source = img.bakeOrientation(decoded);
    _render();
  }

  Future<void> _textToImage() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    // Render with Flutter's text engine for full Unicode support.
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final tp = TextPainter(
      text: TextSpan(text: t, style: const TextStyle(color: Colors.black, fontSize: 36, height: 1.2)),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: headWidth.toDouble() - 8);
    final h = tp.height.ceil() + 16;
    canvas.drawRect(Rect.fromLTWH(0, 0, headWidth.toDouble(), h.toDouble()), Paint()..color = Colors.white);
    tp.paint(canvas, const Offset(4, 8));
    final pic = await recorder.endRecording().toImage(headWidth, h);
    final data = await pic.toByteData(format: ImageByteFormat.rawRgba);
    _source = img.Image.fromBytes(width: headWidth, height: h, bytes: data!.buffer, numChannels: 4);
    _render();
  }

  void _testPattern() {
    _source = testPattern();
    _render();
  }

  void _render() {
    final s = _source;
    if (s == null) return;
    final (prev, bmp) = prepare(s, gamma: _gamma, lsbFirst: _lsbFirst, dither: _dither);
    setState(() {
      _preview = prev;
      _bitmap = bmp;
    });
  }

  Future<void> _print() async {
    final link = _link, bmp = _bitmap;
    if (link == null || bmp == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      await link.printBitmap(bmp, density: _density.round(), onProgress: (p) => setState(() => _progress = p));
      log('done');
    } catch (e) {
      log('print failed: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Scaffold(
      appBar: AppBar(
        title: Text(_link == null ? 'Open Thermal Print' : _link!.name),
        actions: [
          if (_link != null)
            IconButton(
              tooltip: 'Status',
              icon: const Icon(Icons.battery_std),
              onPressed: () => _link!.requestStatus(),
            ),
          IconButton(tooltip: 'Scan', icon: const Icon(Icons.bluetooth_searching), onPressed: _busy ? null : _startScan),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_link != null)
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: ListTile(
                leading: const Icon(Icons.bluetooth_connected),
                title: Text('Connected: ${_link!.name}'),
                subtitle: Text(_link!.device.id),
                trailing: TextButton(onPressed: _busy ? null : _disconnect, child: const Text('Disconnect')),
              ),
            ),
          if (_found.isEmpty && _link == null) const Text('Tap the Bluetooth button to find printers.'),
          for (final d in _found.values)
            if (d.id != _link?.device.id)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.print),
                  title: Text(d.name.isEmpty ? 'Unnamed' : d.name),
                  subtitle: Text('${d.id}  ${d.rssi} dBm'),
                  trailing: const Text('Connect'),
                  onTap: _busy ? null : () => _connect(d),
                ),
              ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonalIcon(onPressed: _pickImage, icon: const Icon(Icons.image), label: const Text('Image')),
            FilledButton.tonalIcon(onPressed: _testPattern, icon: const Icon(Icons.grid_on), label: const Text('Test pattern')),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _text,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Text', border: OutlineInputBorder()),
              ),
            ),
            IconButton(onPressed: _textToImage, icon: const Icon(Icons.text_fields)),
          ]),
          if (preview != null) ...[
            const SizedBox(height: 12),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(4),
              child: Image.memory(Uint8List.fromList(img.encodePng(preview)), filterQuality: FilterQuality.none),
            ),
          ],
          const SizedBox(height: 8),
          _slider('Density', _density, 0, 100, (v) => setState(() => _density = v)),
          _slider('Brightness (gamma)', _gamma, 0.4, 2.0, (v) {
            _gamma = v;
            _render();
          }),
          SwitchListTile(
            title: const Text('Dither'),
            value: _dither,
            onChanged: (v) {
              _dither = v;
              _render();
            },
          ),
          SwitchListTile(
            title: const Text('Bit order: LSB first'),
            subtitle: const Text('Flip this if the test pattern prints scrambled'),
            value: _lsbFirst,
            onChanged: (v) {
              _lsbFirst = v;
              _render();
            },
          ),
          if (_busy) LinearProgressIndicator(value: _progress == 0 ? null : _progress),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: (_link != null && _bitmap != null && !_busy) ? _print : null,
            icon: const Icon(Icons.print),
            label: const Text('Print'),
          ),
          const Divider(height: 32),
          Text('Log', style: Theme.of(context).textTheme.titleSmall),
          for (final l in _log.take(80)) Text(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
        ],
      ),
    );
  }

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> onChanged) => Row(children: [
        SizedBox(width: 140, child: Text('$label ${v.toStringAsFixed(max > 10 ? 0 : 2)}')),
        Expanded(child: Slider(value: v, min: min, max: max, onChanged: onChanged)),
      ]);
}
