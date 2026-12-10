import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'compose.dart';
import 'imaging.dart';
import 'printer.dart';

void main() => runApp(const OtpApp());

class OtpApp extends StatelessWidget {
  const OtpApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorSchemeSeed: const Color(0xFF0F766E),
          brightness: b,
          useMaterial3: true,
          cardTheme: const CardThemeData(margin: EdgeInsets.symmetric(vertical: 6)),
        );
    return MaterialApp(
      title: 'Thermal Print',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: const HomePage(),
    );
  }
}

enum Source { text, image, qr, checklist, banner, test }

extension on Source {
  String get label => switch (this) {
        Source.text => 'Text',
        Source.image => 'Photo',
        Source.qr => 'QR code',
        Source.checklist => 'List',
        Source.banner => 'Banner',
        Source.test => 'Test',
      };
  IconData get icon => switch (this) {
        Source.text => Icons.notes,
        Source.image => Icons.image_outlined,
        Source.qr => Icons.qr_code_2,
        Source.checklist => Icons.checklist,
        Source.banner => Icons.text_rotate_vertical,
        Source.test => Icons.grid_on,
      };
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
  SharedPreferences? _prefs;
  StreamSubscription<DiscoveredDevice>? _scan;
  PrinterLink? _link;
  bool _scanning = false;
  bool _busy = false;
  int _tab = 0;

  // Content
  Source _source = Source.text;
  final _text = TextEditingController(text: 'Hello from open-thermal-print');
  final _qr = TextEditingController(text: 'https://github.com/RivasMario/open-thermal-print');
  final _qrCaption = TextEditingController();
  final _listTitle = TextEditingController(text: 'To do');
  final _listItems = TextEditingController(text: 'Milk\nEggs\nCoffee');
  img.Image? _photo;
  double _fontSize = 32;
  bool _bold = false;
  TextAlign _align = TextAlign.left;
  FontChoice _font = FontChoice.sans;
  bool _border = false;
  bool _invert = false;
  int _copies = 1;

  // Output
  Uint8List? _previewPng;
  Bitmap? _bitmap;
  Timer? _debounce;

  // Settings (persisted)
  double _density = 60;
  double _gamma = 1.0;
  bool _dither = true;
  bool _lsbFirst = true;
  bool _trim = true;
  int _feedRows = 40;

  double _progress = 0;
  DateTime _lastProgress = DateTime(0);

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _prefs = p;
      _density = p.getDouble('density') ?? _density;
      _gamma = p.getDouble('gamma') ?? _gamma;
      _dither = p.getBool('dither') ?? _dither;
      _lsbFirst = p.getBool('lsbFirst') ?? _lsbFirst;
      _trim = p.getBool('trim') ?? _trim;
      _feedRows = p.getInt('feedRows') ?? _feedRows;
    });
    _rebuild();
    if (p.getString('lastPrinter') != null) _startScan(autoConnect: true);
  }

  void _save() {
    final p = _prefs;
    if (p == null) return;
    p.setDouble('density', _density);
    p.setDouble('gamma', _gamma);
    p.setBool('dither', _dither);
    p.setBool('lsbFirst', _lsbFirst);
    p.setBool('trim', _trim);
    p.setInt('feedRows', _feedRows);
  }

  void log(String s) {
    final line = '${DateTime.now().toIso8601String().substring(11, 23)} $s';
    debugPrint('[otp] $line');
    if (!mounted) return;
    setState(() {
      _log.insert(0, line);
      if (_log.length > 400) _log.removeLast();
    });
  }

  @override
  void dispose() {
    _scan?.cancel();
    _link?.disconnect();
    super.dispose();
  }

  // ---------------- Bluetooth ----------------

  Future<void> _startScan({bool autoConnect = false}) async {
    final perms = await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
    if (perms.values.any((p) => !p.isGranted)) {
      log('Bluetooth permission denied');
      return;
    }
    await _scan?.cancel();
    setState(() {
      _found.clear();
      _scanning = true;
    });
    final want = _prefs?.getString('lastPrinter');
    _scan = _ble.scanForDevices(withServices: const [], scanMode: ScanMode.lowLatency).listen((d) {
      if (!d.serviceUuids.any(knownServices.contains)) return;
      if (!_found.containsKey(d.id)) log('found ${d.name} ${d.id} ${d.rssi} dBm');
      setState(() => _found[d.id] = d);
      if (autoConnect && d.id == want && _link == null && !_busy) _connect(d);
    }, onError: (Object e) => log('scan error: $e'));
    Future.delayed(const Duration(seconds: 12), _stopScan);
  }

  Future<void> _stopScan() async {
    await _scan?.cancel();
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _connect(DiscoveredDevice d) async {
    await _stopScan();
    await _link?.disconnect();
    setState(() {
      _link = null;
      _busy = true;
    });
    final link = PrinterLink(_ble, d, log);
    try {
      await link.connect();
      setState(() => _link = link);
      await _prefs?.setString('lastPrinter', d.id);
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

  // ---------------- Content ----------------

  void _rebuildSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _rebuild);
  }

  Future<void> _rebuild() async {
    final opts = TextStyleOpts(size: _fontSize, bold: _bold, align: _align, font: _font);
    img.Image? src;
    try {
      src = switch (_source) {
        Source.text => _text.text.trim().isEmpty ? null : await renderText(_text.text, opts),
        Source.image => _photo,
        Source.qr => _qr.text.trim().isEmpty ? null : await renderQr(_qr.text.trim(), caption: _qrCaption.text),
        Source.checklist => await renderChecklist(_listTitle.text, _listItems.text, size: _fontSize),
        Source.banner => _text.text.trim().isEmpty ? null : await renderBanner(_text.text, bold: _bold, font: _font),
        Source.test => testPattern(),
      };
    } catch (e) {
      log('render failed: $e');
    }
    if (src == null) {
      if (mounted) {
        setState(() {
          _previewPng = null;
          _bitmap = null;
        });
      }
      return;
    }
    src = decorate(src, border: _border, invert: _invert);
    final (prev, bmp0) = prepare(src, gamma: _gamma, lsbFirst: _lsbFirst, dither: _dither && _source == Source.image);
    var bmp = _trim ? trimBlankRows(bmp0) : bmp0;
    bmp = repeat(bmp, _copies);
    bmp = feed(bmp, _feedRows);
    final png = Uint8List.fromList(img.encodePng(prev));
    if (!mounted) return;
    setState(() {
      _previewPng = png;
      _bitmap = bmp;
    });
  }

  Future<void> _pickPhoto(ImageSource from) async {
    final f = await ImagePicker().pickImage(source: from, maxWidth: 2000);
    if (f == null) return;
    final decoded = img.decodeImage(await f.readAsBytes());
    if (decoded == null) return log('could not decode image');
    _photo = img.bakeOrientation(decoded);
    _rebuild();
  }

  Future<void> _print() async {
    final link = _link, bmp = _bitmap;
    if (link == null || bmp == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    final sw = Stopwatch()..start();
    try {
      await link.printBitmap(bmp, density: _density.round(), onProgress: (p) {
        // Throttle UI updates; per-chunk setState made the screen stutter.
        final now = DateTime.now();
        if (p < 1 && now.difference(_lastProgress).inMilliseconds < 100) return;
        _lastProgress = now;
        if (mounted) setState(() => _progress = p);
      });
      log('printed ${bmp.rows} rows in ${sw.elapsedMilliseconds} ms');
    } catch (e) {
      log('print failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Print failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pages = [_createTab, _printerTab, _logTab];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thermal Print'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ActionChip(
              avatar: Icon(_link == null ? Icons.bluetooth_disabled : Icons.bluetooth_connected,
                  size: 18, color: _link == null ? cs.error : cs.primary),
              label: Text(_link?.name ?? 'No printer'),
              onPressed: () => setState(() => _tab = 1),
            ),
          ),
        ],
      ),
      body: SafeArea(child: pages[_tab]()),
      floatingActionButton: _tab == 0
          ? FloatingActionButton.extended(
              onPressed: (_link != null && _bitmap != null && !_busy)
                  ? _print
                  : (_link == null ? () => setState(() => _tab = 1) : null),
              icon: _busy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 3, value: _progress == 0 ? null : _progress))
                  : const Icon(Icons.print),
              label: Text(_busy ? '${(_progress * 100).round()}%' : (_link == null ? 'Connect' : 'Print')),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.edit_note), label: 'Create'),
          NavigationDestination(icon: Icon(Icons.print_outlined), label: 'Printer'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Log'),
        ],
      ),
    );
  }

  Widget _createTab() {
    final bmp = _bitmap;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final s in Source.values)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  avatar: Icon(s.icon, size: 18),
                  label: Text(s.label),
                  selected: _source == s,
                  onSelected: (_) {
                    setState(() => _source = s);
                    _rebuild();
                  },
                ),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        ..._sourceEditor(),
        const SizedBox(height: 8),
        _section('Style', [
          Wrap(spacing: 6, runSpacing: 6, children: [
            FilterChip(label: const Text('Border'), selected: _border, onSelected: (v) => _set(() => _border = v)),
            FilterChip(label: const Text('Invert'), selected: _invert, onSelected: (v) => _set(() => _invert = v)),
            if (_source == Source.image)
              FilterChip(label: const Text('Dither'), selected: _dither, onSelected: (v) => _set(() => _dither = v)),
          ]),
          if (_source == Source.image) _slider('Brightness', _gamma, 0.4, 2.0, (v) => _set(() => _gamma = v), digits: 2),
          Row(children: [
            const Text('Copies'),
            const Spacer(),
            IconButton(onPressed: _copies > 1 ? () => _set(() => _copies--) : null, icon: const Icon(Icons.remove)),
            Text('$_copies'),
            IconButton(onPressed: _copies < 20 ? () => _set(() => _copies++) : null, icon: const Icon(Icons.add)),
          ]),
        ]),
        const SizedBox(height: 8),
        if (_previewPng != null && bmp != null)
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Container(
                color: Colors.white,
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                child: Image.memory(_previewPng!, gaplessPlayback: true, filterQuality: FilterQuality.none),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text('${(bmp.rows / 8).toStringAsFixed(0)} mm of paper  ·  ${bmp.rows} rows',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            ]),
          ),
      ],
    );
  }

  List<Widget> _sourceEditor() {
    final fontControls = <Widget>[
      _slider('Size', _fontSize, 14, 96, (v) => _set(() => _fontSize = v)),
      Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<FontChoice>(
          segments: const [
            ButtonSegment(value: FontChoice.sans, label: Text('Sans')),
            ButtonSegment(value: FontChoice.serif, label: Text('Serif')),
            ButtonSegment(value: FontChoice.mono, label: Text('Mono')),
          ],
          selected: {_font},
          onSelectionChanged: (s) => _set(() => _font = s.first),
        ),
        FilterChip(label: const Text('Bold'), selected: _bold, onSelected: (v) => _set(() => _bold = v)),
      ]),
    ];
    switch (_source) {
      case Source.text:
        return [
          _field(_text, 'Text', lines: 5),
          ...fontControls,
          const SizedBox(height: 6),
          SegmentedButton<TextAlign>(
            segments: const [
              ButtonSegment(value: TextAlign.left, icon: Icon(Icons.format_align_left)),
              ButtonSegment(value: TextAlign.center, icon: Icon(Icons.format_align_center)),
              ButtonSegment(value: TextAlign.right, icon: Icon(Icons.format_align_right)),
            ],
            selected: {_align},
            onSelectionChanged: (s) => _set(() => _align = s.first),
          ),
        ];
      case Source.banner:
        return [
          _field(_text, 'Banner text', lines: 2),
          const Text('Prints along the paper strip, as tall as the paper is wide.'),
          Wrap(spacing: 6, children: [
            FilterChip(label: const Text('Bold'), selected: _bold, onSelected: (v) => _set(() => _bold = v)),
          ]),
        ];
      case Source.image:
        return [
          Row(children: [
            Expanded(
              child: FilledButton.tonalIcon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Gallery')),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera')),
            ),
          ]),
        ];
      case Source.qr:
        return [_field(_qr, 'Link or text', lines: 2), _field(_qrCaption, 'Caption (optional)')];
      case Source.checklist:
        return [
          _field(_listTitle, 'Title'),
          _field(_listItems, 'Items, one per line', lines: 6),
          _slider('Size', _fontSize, 14, 64, (v) => _set(() => _fontSize = v)),
        ];
      case Source.test:
        return [
          const Text('The solid block should print on the LEFT and the arrow should point LEFT. '
              'If not, flip "Bit order" in the Printer tab.'),
        ];
    }
  }

  Widget _printerTab() {
    final cs = Theme.of(context).colorScheme;
    final link = _link;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (link != null)
          Card(
            color: cs.primaryContainer,
            child: ListTile(
              leading: const Icon(Icons.print),
              title: Text(link.name),
              subtitle: Text('${link.device.id}  ·  ${link.dialect.name}'),
              trailing: Wrap(children: [
                IconButton(tooltip: 'Status', onPressed: link.requestStatus, icon: const Icon(Icons.battery_std)),
                IconButton(tooltip: 'Disconnect', onPressed: _busy ? null : _disconnect, icon: const Icon(Icons.link_off)),
              ]),
            ),
          ),
        Row(children: [
          Text('Nearby printers', style: Theme.of(context).textTheme.titleSmall),
          const Spacer(),
          _scanning
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : TextButton.icon(
                  onPressed: _busy ? null : _startScan, icon: const Icon(Icons.bluetooth_searching), label: const Text('Scan')),
        ]),
        if (_found.isEmpty && !_scanning)
          const Padding(padding: EdgeInsets.all(8), child: Text('Turn the printer on and tap Scan.')),
        for (final d in _found.values)
          if (d.id != link?.device.id)
            Card(
              child: ListTile(
                leading: _SignalIcon(d.rssi),
                title: Text(d.name.isEmpty ? 'Unnamed' : d.name),
                subtitle: Text('${d.id}  ·  ${d.rssi} dBm'),
                trailing: _busy ? null : const Icon(Icons.chevron_right),
                onTap: _busy ? null : () => _connect(d),
              ),
            ),
        const SizedBox(height: 12),
        _section('Print settings', [
          _slider('Density', _density, 0, 100, (v) => _set(() => _density = v, rebuild: false)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Trim blank space'),
            subtitle: const Text('Cut empty rows above and below the content'),
            value: _trim,
            onChanged: (v) => _set(() => _trim = v),
          ),
          _slider('Feed after (mm)', _feedRows / 8, 0, 20, (v) => _set(() => _feedRows = (v * 8).round())),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bit order: LSB first'),
            subtitle: const Text('Flip if the test pattern prints scrambled'),
            value: _lsbFirst,
            onChanged: (v) => _set(() => _lsbFirst = v),
          ),
        ]),
      ],
    );
  }

  Widget _logTab() => Column(children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _log.reversed.join('\n')));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Log copied')));
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy log'),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: _log.length,
            itemBuilder: (_, i) => Text(_log[i], style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
          ),
        ),
      ]);

  // ---------------- helpers ----------------

  void _set(VoidCallback f, {bool rebuild = true}) {
    setState(f);
    _save();
    if (rebuild) _rebuildSoon();
  }

  Widget _field(TextEditingController c, String label, {int lines = 1}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: TextField(
          controller: c,
          minLines: 1,
          maxLines: lines,
          onChanged: (_) => _rebuildSoon(),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            ...children,
          ]),
        ),
      );

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> onChanged, {int digits = 0}) =>
      Row(children: [
        SizedBox(width: 140, child: Text('$label  ${v.toStringAsFixed(digits)}')),
        Expanded(child: Slider(value: v.clamp(min, max), min: min, max: max, onChanged: onChanged)),
      ]);
}

class _SignalIcon extends StatelessWidget {
  const _SignalIcon(this.rssi);
  final int rssi;

  @override
  Widget build(BuildContext context) => Icon(rssi > -60
      ? Icons.signal_cellular_4_bar
      : rssi > -75
          ? Icons.signal_cellular_alt
          : Icons.signal_cellular_alt_1_bar);
}
