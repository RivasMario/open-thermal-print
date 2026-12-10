import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'compose.dart';
import 'doodle.dart';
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

enum Source { image, text, label, checklist, note, sticker, doodle, collage, qr, banner, test }

extension on Source {
  String get label => switch (this) {
        Source.text => 'Text',
        Source.label => 'Label',
        Source.note => 'Note',
        Source.sticker => 'Sticker',
        Source.doodle => 'Doodle',
        Source.collage => 'Collage',
        Source.image => 'Photo',
        Source.qr => 'QR code',
        Source.checklist => 'List',
        Source.banner => 'Banner',
        Source.test => 'Test',
      };
  IconData get icon => switch (this) {
        Source.text => Icons.notes,
        Source.label => Icons.label_outline,
        Source.note => Icons.sticky_note_2_outlined,
        Source.sticker => Icons.emoji_emotions_outlined,
        Source.doodle => Icons.gesture,
        Source.collage => Icons.dashboard_outlined,
        Source.image => Icons.image_outlined,
        Source.qr => Icons.qr_code_2,
        Source.checklist => Icons.checklist,
        Source.banner => Icons.text_rotate_vertical,
        Source.test => Icons.grid_on,
      };
  Color get color => switch (this) {
        Source.image => const Color(0xFFFFB4A2),
        Source.text => const Color(0xFFA2D2FF),
        Source.label => const Color(0xFFFFD166),
        Source.checklist => const Color(0xFFB9E4C9),
        Source.qr => const Color(0xFFCDB4DB),
        Source.banner => const Color(0xFFFFC8DD),
        Source.note => const Color(0xFFFFE5A0),
        Source.sticker => const Color(0xFFFFB3C6),
        Source.doodle => const Color(0xFFBDE0FE),
        Source.collage => const Color(0xFFD8F3DC),
        Source.test => const Color(0xFFD9D9D9),
      };
}

/// Common label stock sizes in mm (width x height). Width is capped by the 48 mm print head.
const stickerIcons = <IconData>[
  Icons.favorite, Icons.star, Icons.pets, Icons.cake, Icons.celebration, Icons.local_florist,
  Icons.sentiment_very_satisfied, Icons.check_circle, Icons.warning_amber, Icons.home, Icons.coffee,
  Icons.music_note, Icons.wb_sunny, Icons.nightlight_round, Icons.rocket_launch, Icons.eco,
  Icons.lightbulb, Icons.bolt, Icons.local_pizza, Icons.sports_esports,
];

const labelSizes = <(int, int)>[(40, 30), (50, 30), (40, 20), (30, 20), (48, 48), (50, 80)];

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
  Source _source = Source.image;
  static const _share = MethodChannel('otp/share');
  (int, int) _labelSize = labelSizes.first;
  final _labelText = TextEditingController(text: 'Coffee beans\nRoasted 12/10');
  bool _labelQr = false;
  bool _labelUsePhoto = false;
  NoteTemplate _note = NoteTemplate.sticky;
  final _noteTitle = TextEditingController(text: 'Remember');
  final _noteBody = TextEditingController(text: 'Water the plants\nCall mom');
  IconData _sticker = Icons.favorite;
  final _stickerCaption = TextEditingController();
  bool _stickerOutline = true;
  final _strokes = <Stroke>[];
  final _collage = <img.Image>[];
  int _collageCols = 2;
  List<Map<String, dynamic>> _history = [];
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
  Bitmap? _content;
  final _queue = <Bitmap>[];
  bool _squeeze = true;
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
      _squeeze = p.getBool('squeeze') ?? _squeeze;
      _feedRows = p.getInt('feedRows') ?? _feedRows;
    });
    try {
      _history = (jsonDecode(p.getString('history') ?? '[]') as List).cast<Map<String, dynamic>>();
    } catch (_) {}
    final gap = p.getInt('gapThreshold');
    _gapThreshold = gap;
    _share.setMethodCallHandler((call) async {
      if (call.method == 'shared') await _takeShared();
    });
    await _takeShared();
    _rebuild();
    if (p.getString('lastPrinter') != null) _startScan(autoConnect: true);
  }

  int? _gapThreshold;

  Future<void> _takeShared() async {
    try {
      final bytes = await _share.invokeMethod<Uint8List>('takeShared');
      if (bytes == null) return;
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return log('shared file is not an image');
      _photo = img.bakeOrientation(decoded);
      log('received shared image ${decoded.width}x${decoded.height}');
      setState(() {
        if (_source != Source.label) _source = Source.image;
        if (_source == Source.label) _labelUsePhoto = true;
        _tab = 0;
      });
      _rebuild();
    } catch (e) {
      log('share failed: $e');
    }
  }

  Future<void> _learnGap() async {
    final link = _link;
    if (link == null) return;
    setState(() => _busy = true);
    try {
      final t = await link.learnGap();
      if (t != null) {
        _gapThreshold = t;
        await _prefs?.setInt('gapThreshold', t);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(t == null ? 'No gap found. Is label paper loaded?' : 'Label gap learned')));
      }
    } catch (e) {
      log('learn failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final p = _prefs;
    if (p == null) return;
    p.setDouble('density', _density);
    p.setDouble('gamma', _gamma);
    p.setBool('dither', _dither);
    p.setBool('lsbFirst', _lsbFirst);
    p.setBool('trim', _trim);
    p.setBool('squeeze', _squeeze);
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
      link.gapThreshold = _gapThreshold;
      setState(() {
        _link = link;
        _tab = 0;
      });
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
        Source.label => await renderLabel(
            widthMm: _labelSize.$1,
            heightMm: _labelSize.$2,
            text: _labelText.text,
            qr: _labelQr ? _qr.text.trim() : null,
            photo: _labelUsePhoto ? _photo : null,
            opts: opts,
          ),
        Source.note => await renderNote(_note, _noteTitle.text, _noteBody.text),
        Source.sticker => await renderSticker(_sticker, _stickerCaption.text, outline: _stickerOutline),
        Source.doodle => _strokes.isEmpty ? null : await renderDoodle(_strokes),
        Source.collage => _collage.isEmpty ? null : renderCollage(_collage, columns: _collageCols),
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
    final (prev, bmp0) = prepare(src, gamma: _gamma, lsbFirst: _lsbFirst, dither: _dither && (_source == Source.image || _source == Source.collage || (_source == Source.label && _labelUsePhoto)));
    final isLabel = _source == Source.label;
    var bmp = (_trim && !isLabel) ? trimBlankRows(bmp0) : bmp0;
    if (_squeeze && !isLabel) bmp = collapseBlankRuns(bmp);
    bmp = isLabel ? bmp : repeat(bmp, _copies);
    final content = bmp;
    if (!isLabel) bmp = feed(bmp, _feedRows);
    final png = Uint8List.fromList(img.encodePng(prev));
    if (!mounted) return;
    setState(() {
      _previewPng = png;
      _bitmap = bmp;
      _content = content;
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
    final b = _bitmap;
    if (b != null) await _printJob(b, label: _source == Source.label, copies: _source == Source.label ? _copies : 1);
  }

  void _remember(Bitmap bmp) {
    try {
      final png = img.encodePng(bitmapToImage(bmp, lsbFirst: _lsbFirst));
      _history.insert(0, {'t': DateTime.now().millisecondsSinceEpoch, 'png': base64Encode(png)});
      if (_history.length > 30) _history.removeRange(30, _history.length);
      _prefs?.setString('history', jsonEncode(_history));
    } catch (e) {
      log('history save failed: $e');
    }
  }

  Future<void> _reprint(Map<String, dynamic> h) async {
    final decoded = img.decodePng(base64Decode(h['png'] as String));
    if (decoded == null) return;
    final (_, bmp) = prepare(decoded, lsbFirst: _lsbFirst, dither: false);
    await _printJob(bmp);
  }

  Future<void> _openDoodle() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DoodlePage(strokes: _strokes)));
    _rebuild();
  }

  Future<void> _pickCollage() async {
    final files = await ImagePicker().pickMultiImage(maxWidth: 1600);
    for (final f in files) {
      final d = img.decodeImage(await f.readAsBytes());
      if (d != null) _collage.add(img.bakeOrientation(d));
    }
    _rebuild();
  }

  void _addToQueue() {
    final c = _content;
    if (c == null || _source == Source.label) return;
    setState(() => _queue.add(c));
  }

  Future<void> _printQueue() async {
    if (_queue.isEmpty) return;
    await _printJob(feed(concat(_queue), _feedRows));
    if (mounted) setState(_queue.clear);
  }

  Future<void> _printRuler() async {
    final (_, bmp) = prepare(await renderTearRuler(), lsbFirst: _lsbFirst, dither: false);
    await _printJob(bmp);
  }

  Future<void> _printJob(Bitmap bmp, {bool label = false, int copies = 1}) async {
    final link = _link;
    if (link == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    final sw = Stopwatch()..start();
    try {
      for (var i = 0; i < copies; i++) {
      await link.printBitmap(bmp, density: _density.round(), label: label && _gapThreshold != null, onProgress: (p) {
        // Throttle UI updates; per-chunk setState made the screen stutter.
        final now = DateTime.now();
        if (p < 1 && now.difference(_lastProgress).inMilliseconds < 100) return;
        _lastProgress = now;
        if (mounted) setState(() => _progress = (i + p) / copies);
      });
      }
      log('printed ${bmp.rows} rows in ${sw.elapsedMilliseconds} ms');
      _remember(bmp);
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
    final pages = [_createTab, _historyTab, _printerTab, _logTab];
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
              onPressed: () => setState(() => _tab = 2),
            ),
          ),
        ],
      ),
      body: SafeArea(child: pages[_tab]()),
      floatingActionButton: _tab == 0
          ? FloatingActionButton.extended(
              onPressed: (_link != null && _bitmap != null && !_busy)
                  ? _print
                  : (_link == null ? () => setState(() => _tab = 2) : null),
              icon: _busy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 3, value: _progress == 0 ? null : _progress))
                  : const Icon(Icons.print),
              label: Text(_busy ? (_link == null ? 'Connecting…' : '${(_progress * 100).round()}%') : (_link == null ? 'Connect' : 'Print')),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.edit_note), label: 'Create'),
          NavigationDestination(icon: Icon(Icons.history), label: 'History'),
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
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 0.9,
          children: [for (final src in Source.values) _tile(src)],
        ),
        const SizedBox(height: 8),
        ..._sourceEditor(),
        const SizedBox(height: 8),
        _section('Style', [
          Wrap(spacing: 6, runSpacing: 6, children: [
            FilterChip(label: const Text('Border'), selected: _border, onSelected: (v) => _set(() => _border = v)),
            FilterChip(label: const Text('Invert'), selected: _invert, onSelected: (v) => _set(() => _invert = v)),
            if (_source == Source.image || _source == Source.collage)
              FilterChip(label: const Text('Dither'), selected: _dither, onSelected: (v) => _set(() => _dither = v)),
          ]),
          if (_source == Source.image || _source == Source.collage) _slider('Brightness', _gamma, 0.4, 2.0, (v) => _set(() => _gamma = v), digits: 2),
          Row(children: [
            const Text('Copies'),
            const Spacer(),
            IconButton(onPressed: _copies > 1 ? () => _set(() => _copies--) : null, icon: const Icon(Icons.remove)),
            Text('$_copies'),
            IconButton(onPressed: _copies < 20 ? () => _set(() => _copies++) : null, icon: const Icon(Icons.add)),
          ]),
        ]),
        const SizedBox(height: 8),
        if (_queue.isNotEmpty)
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: ListTile(
              leading: const Icon(Icons.receipt_long),
              title: Text('Queue: ${_queue.length} item${_queue.length == 1 ? '' : 's'}'),
              subtitle: Text('${(_queue.fold<int>(0, (a, b) => a + b.rows + 16) / 8 + _feedRows / 8).toStringAsFixed(0)} mm on one strip, one tear-off'),
              trailing: Wrap(children: [
                IconButton(tooltip: 'Clear', onPressed: () => setState(_queue.clear), icon: const Icon(Icons.delete_outline)),
                FilledButton(onPressed: (_link != null && !_busy) ? _printQueue : null, child: const Text('Print all')),
              ]),
            ),
          ),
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
                child: Row(children: [
                  Expanded(
                    child: Text('${(bmp.rows / 8).toStringAsFixed(0)} mm of paper  ·  ${bmp.rows} rows',
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                  if (_source != Source.label)
                    TextButton.icon(onPressed: _addToQueue, icon: const Icon(Icons.playlist_add), label: const Text('Add to queue')),
                ]),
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
      case Source.note:
        return [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in NoteTemplate.values)
              ChoiceChip(label: Text(t.label), selected: _note == t, onSelected: (_) => _set(() => _note = t)),
          ]),
          _field(_noteTitle, switch (_note) {
            NoteTemplate.giftTag => 'To',
            NoteTemplate.nameBadge => 'Name',
            NoteTemplate.receipt => 'Shop name',
            _ => 'Title',
          }),
          _field(_noteBody, switch (_note) {
            NoteTemplate.giftTag => 'From',
            NoteTemplate.nameBadge => 'Subtitle',
            NoteTemplate.receipt => 'Lines, e.g. "Coffee 3.50"',
            _ => 'Note',
          }, lines: 6),
        ];
      case Source.sticker:
        return [
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final ic in stickerIcons)
              IconButton.filledTonal(
                isSelected: _sticker == ic,
                onPressed: () => _set(() => _sticker = ic),
                icon: Icon(ic),
              ),
          ]),
          _field(_stickerCaption, 'Caption (optional)'),
          FilterChip(label: const Text('Rounded outline'), selected: _stickerOutline, onSelected: (v) => _set(() => _stickerOutline = v)),
        ];
      case Source.doodle:
        return [
          FilledButton.tonalIcon(
              onPressed: _openDoodle, icon: const Icon(Icons.brush), label: Text(_strokes.isEmpty ? 'Open drawing pad' : 'Keep drawing')),
          if (_strokes.isNotEmpty)
            TextButton.icon(
                onPressed: () {
                  _strokes.clear();
                  _rebuild();
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Clear drawing')),
        ];
      case Source.collage:
        return [
          Row(children: [
            Expanded(
              child: FilledButton.tonalIcon(
                  onPressed: _pickCollage, icon: const Icon(Icons.add_photo_alternate_outlined), label: Text('Add photos (${_collage.length})')),
            ),
            const SizedBox(width: 8),
            IconButton(
                tooltip: 'Clear',
                onPressed: _collage.isEmpty
                    ? null
                    : () {
                        _collage.clear();
                        _rebuild();
                      },
                icon: const Icon(Icons.delete_outline)),
          ]),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1 column')),
              ButtonSegment(value: 2, label: Text('2 columns')),
              ButtonSegment(value: 3, label: Text('3 columns')),
            ],
            selected: {_collageCols},
            onSelectionChanged: (v) => _set(() => _collageCols = v.first),
          ),
        ];
      case Source.label:
        return [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final sz in labelSizes)
              ChoiceChip(
                label: Text('${sz.$1}×${sz.$2} mm'),
                selected: _labelSize == sz,
                onSelected: (_) => _set(() => _labelSize = sz),
              ),
          ]),
          const SizedBox(height: 6),
          _field(_labelText, 'Label text', lines: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            FilterChip(label: const Text('Use photo'), selected: _labelUsePhoto, onSelected: (v) => _set(() => _labelUsePhoto = v)),
            FilterChip(label: const Text('Add QR'), selected: _labelQr, onSelected: (v) => _set(() => _labelQr = v)),
            FilterChip(label: const Text('Bold'), selected: _bold, onSelected: (v) => _set(() => _bold = v)),
          ]),
          if (_labelUsePhoto)
            TextButton.icon(
                onPressed: () => _pickPhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(_photo == null ? 'Pick image (or share one from another app)' : 'Change image')),
          if (_labelQr) _field(_qr, 'QR link or text'),
          _slider('Text size', _fontSize, 14, 72, (v) => _set(() => _fontSize = v)),
          Text(
            _gapThreshold == null
                ? 'Gap paper: tap "Learn label gap" in the Printer tab first. Until then labels print as continuous.'
                : 'Gap paper ready: each label stops at the gap.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ];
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
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Squeeze gaps'),
            subtitle: const Text('Shorten long blank stretches inside the content'),
            value: _squeeze,
            onChanged: (v) => _set(() => _squeeze = v),
          ),
          _slider('Tear-off feed (mm)', _feedRows / 8, 0, 25, (v) => _set(() => _feedRows = (v * 8).round())),
          Row(children: [
            const Expanded(
              child: Text('Print the ruler, tear it off, and set the feed to the number at the torn edge. '
                  'That is the exact gap between the print head and the tear bar.'),
            ),
            TextButton(onPressed: (link != null && !_busy) ? _printRuler : null, child: const Text('Print ruler')),
          ]),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Label gap paper'),
            subtitle: Text(_gapThreshold == null ? 'Not learned' : 'Learned (sensor level $_gapThreshold)'),
            trailing: FilledButton.tonal(
              onPressed: (link != null && link.dialect.name == 'mxw' && !_busy) ? _learnGap : null,
              child: const Text('Learn label gap'),
            ),
          ),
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

  Widget _historyTab() {
    if (_history.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Prints you make show up here, ready to print again.')));
    }
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 0.7),
      itemCount: _history.length,
      itemBuilder: (_, i) {
        final h = _history[i];
        final when = DateTime.fromMillisecondsSinceEpoch(h['t'] as int);
        return Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: InkWell(
            onTap: () => showModalBottomSheet<void>(
              context: context,
              builder: (ctx) => SafeArea(
                child: Wrap(children: [
                  ListTile(
                    leading: const Icon(Icons.print),
                    title: const Text('Print again'),
                    enabled: _link != null && !_busy,
                    onTap: () {
                      Navigator.pop(ctx);
                      _reprint(h);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.delete_outline),
                    title: const Text('Delete'),
                    onTap: () {
                      Navigator.pop(ctx);
                      setState(() => _history.removeAt(i));
                      _prefs?.setString('history', jsonEncode(_history));
                    },
                  ),
                ]),
              ),
            ),
            child: Column(children: [
              Expanded(
                child: Container(
                  color: Colors.white,
                  width: double.infinity,
                  padding: const EdgeInsets.all(4),
                  child: Image.memory(base64Decode(h['png'] as String), fit: BoxFit.contain, gaplessPlayback: true),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(4),
                child: Text('${when.month}/${when.day} ${when.hour}:${when.minute.toString().padLeft(2, '0')}',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            ]),
          ),
        );
      },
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

  Widget _tile(Source src) {
    final selected = _source == src;
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? src.color : src.color.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          setState(() => _source = src);
          _rebuild();
        },
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: Colors.white.withValues(alpha: selected ? 0.9 : 0.6),
            child: Icon(src.icon, color: Colors.black87),
          ),
          const SizedBox(height: 6),
          Text(src.label,
              style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? Colors.black : cs.onSurface)),
        ]),
      ),
    );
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

class DoodlePage extends StatefulWidget {
  const DoodlePage({super.key, required this.strokes});
  final List<Stroke> strokes;

  @override
  State<DoodlePage> createState() => _DoodlePageState();
}

class _DoodlePageState extends State<DoodlePage> {
  double _pen = 6;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Draw'), actions: [
          IconButton(
            tooltip: 'Undo',
            onPressed: widget.strokes.isEmpty ? null : () => setState(widget.strokes.removeLast),
            icon: const Icon(Icons.undo),
          ),
          IconButton(tooltip: 'Clear', onPressed: () => setState(widget.strokes.clear), icon: const Icon(Icons.delete_outline)),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
        ]),
        body: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            DoodlePad(strokes: widget.strokes, penWidth: _pen, onChanged: () => setState(() {})),
            const SizedBox(height: 12),
            Row(children: [
              const Text('Pen'),
              Expanded(child: Slider(value: _pen, min: 2, max: 30, onChanged: (v) => setState(() => _pen = v))),
            ]),
          ]),
        ),
      );
}
