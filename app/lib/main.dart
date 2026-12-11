import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'compose.dart';
import 'doodle.dart';
import 'imaging.dart';
import 'printer.dart';
import 'protocol.dart';
import 'theme.dart';
import 'widgets/about_sheet.dart';
import 'widgets/printer_header.dart';
import 'widgets/receipt_preview.dart';

void _saveCrashLocally(Object error, StackTrace? stack) {
  final report = StringBuffer()
    ..writeln('Open Thermal Print crash report (${DateTime.now().toIso8601String()})')
    ..writeln(error.toString());
  if (stack != null) report.writeln(stack.toString());
  final text = report.toString();
  final clipped = text.length > 8000 ? text.substring(0, 8000) : text;
  unawaited(SharedPreferences.getInstance().then((p) => p.setString('lastCrash', clipped)));
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final prevFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    _saveCrashLocally(details.exception, details.stack);
    prevFlutterError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _saveCrashLocally(error, stack);
    return false;
  };
  runApp(const OtpApp());
}

class OtpApp extends StatefulWidget {
  const OtpApp({super.key});

  @override
  State<OtpApp> createState() => _OtpAppState();
}

class _OtpAppState extends State<OtpApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _loadThemeMode();
  }

  Future<void> _loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final mode = themeModeFromString(prefs.getString('themeMode'));
    if (mounted && mode != _themeMode) {
      setState(() => _themeMode = mode);
    }
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('themeMode', themeModeToString(mode));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Thermal Print',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: _themeMode,
        home: HomePage(
          themeMode: _themeMode,
          onThemeModeChanged: _setThemeMode,
        ),
      );
}

enum Source { image, text, note, label, sticker, doodle, collage, qr, checklist, banner, test }

extension SourceMeta on Source {
  String get label => switch (this) {
        Source.image => 'Photo',
        Source.text => 'Text',
        Source.note => 'Notes & Tags',
        Source.label => 'Labels',
        Source.sticker => 'Stickers',
        Source.doodle => 'Doodle',
        Source.collage => 'Collage',
        Source.qr => 'QR Code',
        Source.checklist => 'Checklist',
        Source.banner => 'Banner',
        Source.test => 'Test',
      };

  IconData get icon => switch (this) {
        Source.image => Icons.photo_outlined,
        Source.text => Icons.notes_rounded,
        Source.note => Icons.sticky_note_2_outlined,
        Source.label => Icons.label_outline_rounded,
        Source.sticker => Icons.auto_awesome_outlined,
        Source.doodle => Icons.gesture_rounded,
        Source.collage => Icons.dashboard_outlined,
        Source.qr => Icons.qr_code_2_rounded,
        Source.checklist => Icons.checklist_rounded,
        Source.banner => Icons.text_rotate_vertical_rounded,
        Source.test => Icons.grid_on_rounded,
      };

  Color get accent => switch (this) {
        Source.image => const Color(0xFFD96B43),
        Source.text => const Color(0xFF2D6A8E),
        Source.note => const Color(0xFFC58B2A),
        Source.label => const Color(0xFFB5693B),
        Source.sticker => const Color(0xFFC45B7A),
        Source.doodle => const Color(0xFF457B9D),
        Source.collage => const Color(0xFF3A7D66),
        Source.qr => const Color(0xFF6B5B95),
        Source.checklist => const Color(0xFF2E7D6B),
        Source.banner => const Color(0xFFAF5D63),
        Source.test => const Color(0xFF60707A),
      };
}

const stickerIcons = <IconData>[
  Icons.favorite, Icons.star, Icons.pets, Icons.cake, Icons.celebration, Icons.local_florist,
  Icons.sentiment_very_satisfied, Icons.check_circle, Icons.warning_amber, Icons.home, Icons.coffee,
  Icons.music_note, Icons.wb_sunny, Icons.nightlight_round, Icons.rocket_launch, Icons.eco,
  Icons.lightbulb, Icons.bolt, Icons.local_pizza, Icons.sports_esports,
];

/// Common label stock sizes in mm (width x height). Width is capped by the 48 mm print head.
const labelSizes = <(int, int)>[(40, 30), (50, 30), (40, 20), (30, 20), (48, 48), (50, 80)];

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  FlutterReactiveBle? _bleInstance;
  FlutterReactiveBle get _ble => _bleInstance ??= FlutterReactiveBle();

  final _found = <String, DiscoveredDevice>{};
  final _log = <String>[];
  SharedPreferences? _prefs;
  StreamSubscription<DiscoveredDevice>? _scan;
  PrinterLink? _link;
  DiscoveredDevice? _lastDevice;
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
  int _savedRows = 0;
  final _queue = <Bitmap>[];
  bool _squeeze = true;
  Timer? _debounce;

  // Settings (persisted)
  double _density = 60;
  double _gamma = 1.0;
  double _contrast = 1.0;
  DitherMode _ditherMode = DitherMode.atkinson;
  bool _lsbFirst = true;
  bool _trim = true;
  bool _autoRotateLandscape = false;
  int _rotate = 0;
  int _feedRows = 40;
  int _feedRowsMxw = 96;
  int? _gapThreshold;

  int get _activeFeedRows => _link?.dialect == Dialect.mxw ? _feedRowsMxw : _feedRows;
  String? _lastCrash;

  double _progress = 0;
  DateTime _lastProgress = DateTime(0);

  bool get _supportsDither =>
      _source == Source.image || _source == Source.collage || (_source == Source.label && _labelUsePhoto);

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    final savedDither = p.getString('ditherMode');
    final legacyDither = p.getBool('dither');
    final resolvedDither = switch (savedDither) {
      'atkinson' => DitherMode.atkinson,
      'floydSteinberg' => DitherMode.floydSteinberg,
      'threshold' => DitherMode.threshold,
      _ => legacyDither == false ? DitherMode.threshold : DitherMode.atkinson,
    };

    setState(() {
      _prefs = p;
      _density = p.getDouble('density') ?? _density;
      _gamma = p.getDouble('gamma') ?? _gamma;
      _contrast = p.getDouble('contrast') ?? _contrast;
      _ditherMode = resolvedDither;
      _lsbFirst = p.getBool('lsbFirst') ?? _lsbFirst;
      _trim = p.getBool('trim') ?? _trim;
      _squeeze = p.getBool('squeeze') ?? _squeeze;
      _autoRotateLandscape = p.getBool('autoRotateLandscape') ?? _autoRotateLandscape;
      _feedRows = p.getInt('feedRows') ?? _feedRows;
      _feedRowsMxw = p.getInt('feedRowsMxw') ?? _feedRowsMxw;
      _gapThreshold = p.getInt('gapThreshold');
      _lastCrash = p.getString('lastCrash');
    });
    try {
      _history = (jsonDecode(p.getString('history') ?? '[]') as List).cast<Map<String, dynamic>>();
    } catch (_) {}
    _share.setMethodCallHandler((call) async {
      if (call.method == 'shared') await _takeShared();
    });
    await _takeShared();
    await _rebuild();
    if (p.getString('lastPrinter') != null) {
      unawaited(_startScan(autoConnect: true));
    }
  }

  Future<void> _takeShared() async {
    try {
      final bytes = await _share.invokeMethod<Uint8List>('takeShared');
      if (bytes == null) return;
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return log('shared file is not an image');
      _photo = img.bakeOrientation(decoded);
      final autoRot = (_autoRotateLandscape && _photo!.width > _photo!.height) ? 90 : 0;
      log('received shared image ${_photo!.width}x${_photo!.height}');
      if (!mounted) return;
      setState(() {
        if (_source != Source.label) _source = Source.image;
        if (_source == Source.label) _labelUsePhoto = true;
        _rotate = autoRot;
        _tab = 0;
      });
      await _rebuild();
    } catch (e) {
      log('share check skipped: $e');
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
        final msg = t != null
            ? 'Label gap learned'
            : (link.lastGapReadingsCount == 0
                ? 'No gap sensor detected on this printer. Use continuous paper or fixed-height labels.'
                : 'No label gap found. Make sure die-cut label paper is loaded.');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
    p.setDouble('contrast', _contrast);
    p.setString('ditherMode', _ditherMode.name);
    p.setBool('dither', _ditherMode != DitherMode.threshold);
    p.setBool('lsbFirst', _lsbFirst);
    p.setBool('trim', _trim);
    p.setBool('squeeze', _squeeze);
    p.setBool('autoRotateLandscape', _autoRotateLandscape);
    p.setInt('feedRows', _feedRows);
    p.setInt('feedRowsMxw', _feedRowsMxw);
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
    _debounce?.cancel();
    _scan?.cancel();
    _link?.disconnect();
    _labelText.dispose();
    _noteTitle.dispose();
    _noteBody.dispose();
    _stickerCaption.dispose();
    _text.dispose();
    _qr.dispose();
    _qrCaption.dispose();
    _listTitle.dispose();
    _listItems.dispose();
    super.dispose();
  }

  // ---------------- Bluetooth ----------------

  Future<void> _startScan({bool autoConnect = false}) async {
    final perms = await [Permission.bluetoothScan, Permission.bluetoothConnect].request();
    if (perms.values.any((p) => !p.isGranted)) {
      log('Bluetooth permission denied');
      if (mounted && !autoConnect) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bluetooth permission is required to find nearby printers.')),
        );
      }
      return;
    }
    await _scan?.cancel();
    if (!mounted) return;
    setState(() {
      _found.clear();
      _scanning = true;
    });
    final want = _prefs?.getString('lastPrinter');
    _scan = _ble.scanForDevices(withServices: const [], scanMode: ScanMode.lowLatency).listen((d) {
      if (!d.serviceUuids.any(knownServices.contains)) return;
      if (!_found.containsKey(d.id)) log('found ${d.name} ${d.id} ${d.rssi} dBm');
      if (mounted) setState(() => _found[d.id] = d);
      if (autoConnect && d.id == want && _link == null && !_busy) _connect(d);
    }, onError: (Object e) => log('scan error: $e'));
    Future.delayed(const Duration(seconds: 12), _stopScan);
  }

  Future<void> _stopScan() async {
    await _scan?.cancel();
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _reconnectLast() async {
    final prev = _lastDevice;
    if (prev != null && !_busy) {
      await _connect(prev);
    } else {
      await _startScan(autoConnect: true);
    }
  }

  Future<void> _connect(DiscoveredDevice d) async {
    await _stopScan();
    await _link?.disconnect();
    if (!mounted) return;
    setState(() {
      _link = null;
      _busy = true;
    });
    _lastDevice = d;
    late final PrinterLink link;
    link = PrinterLink(
      _ble,
      d,
      log,
      onDisconnected: () {
        if (!mounted || _link != link) return;
        log('printer connection lost');
        unawaited(link.disconnect());
        setState(() {
          _link = null;
          _busy = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${link.name} disconnected'),
            action: SnackBarAction(label: 'Reconnect', onPressed: () => unawaited(_reconnectLast())),
          ),
        );
      },
    );
    try {
      await link.connect();
      link.gapThreshold = _gapThreshold;
      if (!mounted) return;
      setState(() {
        _link = link;
        _tab = 0;
      });
      unawaited(_rebuild());
      await _prefs?.setString('lastPrinter', d.id);
    } catch (e) {
      log('connect failed: $e');
      await link.disconnect();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not connect: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    await _link?.disconnect();
    if (mounted) setState(() => _link = null);
    log('disconnected');
  }

  // ---------------- Content ----------------

  void _rebuildSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), _rebuild);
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
          _content = null;
          _savedRows = 0;
        });
      }
      return;
    }
    src = decorate(src, border: _border, invert: _invert, rotate: _rotate);
    final usePhotoControls = _supportsDither;
    final activeMode = usePhotoControls ? _ditherMode : DitherMode.threshold;
    final (prev, bmp0) = prepare(
      src,
      gamma: usePhotoControls ? _gamma : 1.0,
      contrast: usePhotoControls ? _contrast : 1.0,
      lsbFirst: _lsbFirst,
      ditherMode: activeMode,
    );
    final isLabel = _source == Source.label;
    final rawRows = bmp0.rows;
    var bmp = (_trim && !isLabel) ? trimBlankRows(bmp0) : bmp0;
    if (_squeeze && !isLabel) bmp = collapseBlankRuns(bmp);
    final saved = (rawRows - bmp.rows).clamp(0, rawRows);
    bmp = isLabel ? bmp : repeat(bmp, _copies);
    final content = bmp;
    if (!isLabel) bmp = feed(bmp, _activeFeedRows);
    final png = Uint8List.fromList(img.encodePng(prev));
    if (!mounted) return;
    setState(() {
      _previewPng = png;
      _bitmap = bmp;
      _content = content;
      _savedRows = saved;
    });
  }

  Future<void> _pickPhoto(ImageSource from) async {
    final f = await ImagePicker().pickImage(source: from, maxWidth: 2000);
    if (f == null) return;
    final decoded = img.decodeImage(await f.readAsBytes());
    if (decoded == null) return log('could not decode image');
    _photo = img.bakeOrientation(decoded);
    _rotate = (_autoRotateLandscape && _photo!.width > _photo!.height) ? 90 : 0;
    await _rebuild();
  }

  Future<void> _clearPhoto() async {
    _photo = null;
    _rotate = 0;
    await _rebuild();
  }

  Future<void> _print() async {
    final b = _bitmap;
    if (b != null) {
      final isLabel = _source == Source.label;
      final contentRows = _content?.rows ?? b.rows;
      final feedRows = isLabel ? 0 : (b.rows - contentRows).clamp(0, b.rows);
      final summary = 'source=${_source.name} rot=$_rotate° dither=${_ditherMode.name} '
          'density=${_density.round()} content=${rowsToMm(contentRows).toStringAsFixed(1)}mm ($contentRows rows) '
          'feed=${rowsToMm(feedRows).toStringAsFixed(1)}mm ($feedRows rows) '
          'total=${rowsToMm(b.rows).toStringAsFixed(1)}mm (${b.rows} rows)';
      await _printJob(b, label: isLabel, copies: isLabel ? _copies : 1, summary: summary);
    }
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
    await _rebuild();
  }

  Future<void> _pickCollage() async {
    final files = await ImagePicker().pickMultiImage(maxWidth: 1600);
    for (final f in files) {
      final d = img.decodeImage(await f.readAsBytes());
      if (d != null) _collage.add(img.bakeOrientation(d));
    }
    await _rebuild();
  }

  void _addToQueue() {
    final c = _content;
    if (c == null || _source == Source.label) return;
    setState(() => _queue.add(c));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added to queue (${_queue.length} item${_queue.length == 1 ? '' : 's'})'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _printQueue() async {
    if (_queue.isEmpty) return;
    final b = feed(concat(_queue), _activeFeedRows);
    await _printJob(
      b,
      summary: 'source=queue items=${_queue.length} feed=${rowsToMm(_activeFeedRows).toStringAsFixed(1)}mm total=${rowsToMm(b.rows).toStringAsFixed(1)}mm (${b.rows} rows)',
    );
    if (mounted) setState(_queue.clear);
  }

  Future<void> _printRuler() async {
    final (_, bmp) = prepare(await renderTearRuler(), lsbFirst: _lsbFirst, dither: false);
    await _printJob(
      bmp,
      summary: 'source=tear_ruler length=${rowsToMm(bmp.rows).toStringAsFixed(1)}mm (${bmp.rows} rows, no extra feed)',
    );
  }

  Future<void> _printJob(Bitmap bmp, {bool label = false, int copies = 1, String? summary}) async {
    final link = _link;
    if (link == null) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    if (summary != null) log('job: $summary');
    final sw = Stopwatch()..start();
    try {
      for (var i = 0; i < copies; i++) {
        await link.printBitmap(
          bmp,
          density: _density.round(),
          label: label && _gapThreshold != null,
          onProgress: (p) {
            final now = DateTime.now();
            if (p < 1 && now.difference(_lastProgress).inMilliseconds < 100) return;
            _lastProgress = now;
            if (mounted) setState(() => _progress = (i + p) / copies);
          },
        );
      }
      final totalMm = rowsToMm(bmp.rows) * copies;
      final secs = sw.elapsedMilliseconds / 1000.0;
      final speed = secs > 0 ? (totalMm / secs).toStringAsFixed(1) : '?';
      log('printed ${bmp.rows * copies} rows (${totalMm.toStringAsFixed(1)}mm) in ${sw.elapsedMilliseconds} ms ($speed mm/s)');
      _remember(bmp);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Printed ${formatPaperLength(bmp.rows)} cleanly')),
        );
      }
    } catch (e) {
      log('print failed: $e');
      final msg = e.toString();
      final dropped = !link.isConnected ||
          msg.contains('Disconnected') ||
          msg.contains('disconnected') ||
          msg.contains('service_discovery_failure') ||
          msg.contains('did not acknowledge');
      if (dropped) {
        unawaited(link.disconnect());
        if (mounted && _link == link) setState(() => _link = null);
      }
      if (mounted) {
        final friendly = dropped
            ? 'Printer connection lost — turn it on and tap Reconnect.'
            : 'Print failed: $e';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendly),
            action: dropped
                ? SnackBarAction(label: 'Reconnect', onPressed: () => unawaited(_reconnectLast()))
                : null,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cycleThemeMode() {
    final next = switch (widget.themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    widget.onThemeModeChanged?.call(next);
  }

  void _openAbout() {
    showAboutPrivacySheet(
      context,
      themeMode: widget.themeMode,
      onThemeModeChanged: (m) => widget.onThemeModeChanged?.call(m),
    );
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pages = [_createTab, _historyTab, _printerTab, _logTab];
    final themeIcon = switch (widget.themeMode) {
      ThemeMode.system => Icons.brightness_auto_rounded,
      ThemeMode.light => Icons.light_mode_rounded,
      ThemeMode.dark => Icons.dark_mode_rounded,
    };

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.asset('assets/logo.png', width: 32, height: 32, fit: BoxFit.cover),
            ),
            const SizedBox(width: 10),
            const Text('Thermal Print'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Switch theme (${widget.themeMode.name})',
            onPressed: _cycleThemeMode,
            icon: Icon(themeIcon),
          ),
          IconButton(
            tooltip: 'About & Privacy',
            onPressed: _openAbout,
            icon: const Icon(Icons.info_outline_rounded),
          ),
          const SizedBox(width: 4),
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
                      child: CircularProgressIndicator(
                        strokeWidth: 2.8,
                        color: cs.onSecondary,
                        value: _progress == 0 ? null : _progress,
                      ),
                    )
                  : Icon(_link == null ? Icons.bluetooth_searching_rounded : Icons.print_rounded),
              label: Text(
                _busy
                    ? (_link == null ? 'Connecting…' : '${(_progress * 100).round()}%')
                    : (_link == null ? 'Connect' : 'Print'),
              ),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.edit_note_outlined),
            selectedIcon: Icon(Icons.edit_note_rounded),
            label: 'Create',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _history.isNotEmpty,
              label: Text('${_history.length}'),
              child: const Icon(Icons.history_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: _history.isNotEmpty,
              label: Text('${_history.length}'),
              child: const Icon(Icons.history_rounded),
            ),
            label: 'History',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _link != null,
              backgroundColor: AppPalette.sage,
              smallSize: 8,
              child: const Icon(Icons.print_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: _link != null,
              backgroundColor: AppPalette.sage,
              smallSize: 8,
              child: const Icon(Icons.print_rounded),
            ),
            label: 'Printer',
          ),
          const NavigationDestination(
            icon: Icon(Icons.terminal_outlined),
            selectedIcon: Icon(Icons.terminal_rounded),
            label: 'Log',
          ),
        ],
      ),
    );
  }

  Widget _createTab() {
    final bmp = _bitmap;
    final cs = Theme.of(context).colorScheme;
    final hasAdjustments = _gamma != 1.0 || _contrast != 1.0 || _border || _invert || _rotate != 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 100),
      children: [
        if (_lastCrash != null) ...[
          Card(
            color: cs.errorContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(
                children: [
                  Icon(Icons.bug_report_outlined, color: cs.onErrorContainer, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'App closed unexpectedly last time. Share the local crash report?',
                      style: TextStyle(color: cs.onErrorContainer, fontSize: 12.5, fontWeight: FontWeight.w500),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final crash = _lastCrash!;
                      await _prefs?.remove('lastCrash');
                      if (mounted) setState(() => _lastCrash = null);
                      try {
                        await _share.invokeMethod<bool>('shareText', {
                          'subject': 'Open Thermal Print Crash Report',
                          'text': crash,
                        });
                      } catch (_) {
                        await Clipboard.setData(ClipboardData(text: crash));
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Crash report copied to clipboard')),
                          );
                        }
                      }
                    },
                    child: const Text('Share'),
                  ),
                  IconButton(
                    tooltip: 'Dismiss',
                    onPressed: () async {
                      await _prefs?.remove('lastCrash');
                      if (mounted) setState(() => _lastCrash = null);
                    },
                    icon: Icon(Icons.close_rounded, color: cs.onErrorContainer, size: 18),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        // Elevated printer status bar
        PrinterStatusBanner(
          link: _link,
          scanning: _scanning,
          busy: _busy,
          queueCount: _queue.length,
          onTap: () => setState(() => _tab = 2),
          onScan: () {
            setState(() => _tab = 2);
            _startScan();
          },
          onDisconnect: _disconnect,
          onQueueTap: _queue.isNotEmpty && _link != null && !_busy ? _printQueue : null,
        ),
        const SizedBox(height: 12),

        // Adaptive creation tiles grid (4x3 on phones, 6x2 on tablets)
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 560 ? 6 : 4;
            return GridView.count(
              crossAxisCount: cols,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: cols == 6 ? 1.02 : 0.92,
              children: [
                for (final src in Source.values) _sourceTile(src),
                _historyShortcutTile(),
              ],
            );
          },
        ),
        const SizedBox(height: 10),

        // Active source editor card
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(_source.icon, size: 18, color: _source.accent),
                    const SizedBox(width: 8),
                    Text(_source.label, style: Theme.of(context).textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 10),
                ..._sourceEditor(),
              ],
            ),
          ),
        ),

        // Style & imaging controls card
        _section(
          'Style & Imaging',
          trailing: hasAdjustments
              ? TextButton(
                  onPressed: () => _set(() {
                    _gamma = 1.0;
                    _contrast = 1.0;
                    _border = false;
                    _invert = false;
                    _rotate = 0;
                  }),
                  child: const Text('Reset'),
                )
              : null,
          children: [
            if (_supportsDither) ...[
              Text('Dithering', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<DitherMode>(
                  showSelectedIcon: false,
                  segments: [
                    for (final m in DitherMode.values)
                      ButtonSegment(value: m, label: Text(m.shortLabel)),
                  ],
                  selected: {_ditherMode},
                  onSelectionChanged: (s) => _set(() => _ditherMode = s.first),
                ),
              ),
              const SizedBox(height: 4),
              Text(_ditherMode.description, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              _slider('Brightness', _gamma, 0.4, 2.0, (v) => _set(() => _gamma = v), digits: 2),
              _slider('Contrast', _contrast, 0.5, 2.0, (v) => _set(() => _contrast = v), digits: 2),
              const SizedBox(height: 4),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilterChip(
                  avatar: const Icon(Icons.crop_square_rounded, size: 16),
                  label: const Text('Border'),
                  selected: _border,
                  onSelected: (v) => _set(() => _border = v),
                ),
                FilterChip(
                  avatar: const Icon(Icons.invert_colors_rounded, size: 16),
                  label: const Text('Invert'),
                  selected: _invert,
                  onSelected: (v) => _set(() => _invert = v),
                ),
                ActionChip(
                  avatar: const Icon(Icons.rotate_90_degrees_ccw_rounded, size: 16),
                  label: const Text('Left 90°'),
                  onPressed: () => _set(() => _rotate = (_rotate + 270) % 360),
                ),
                ActionChip(
                  avatar: const Icon(Icons.rotate_90_degrees_cw_rounded, size: 16),
                  label: const Text('Right 90°'),
                  onPressed: () => _set(() => _rotate = (_rotate + 90) % 360),
                ),
                if (_rotate != 0)
                  ActionChip(
                    avatar: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text('$_rotate° (Reset)'),
                    backgroundColor: cs.secondaryContainer,
                    onPressed: () => _set(() => _rotate = 0),
                  ),
                if (_source == Source.image)
                  FilterChip(
                    avatar: const Icon(Icons.screen_rotation_rounded, size: 16),
                    label: const Text('Auto lengthways'),
                    selected: _autoRotateLandscape,
                    onSelected: (v) => _set(() {
                      _autoRotateLandscape = v;
                      if (v && _photo != null && _photo!.width > _photo!.height) {
                        _rotate = 90;
                      } else if (!v) {
                        _rotate = 0;
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Copies', style: TextStyle(fontWeight: FontWeight.w500)),
                const Spacer(),
                IconButton.outlined(
                  visualDensity: VisualDensity.compact,
                  onPressed: _copies > 1 ? () => _set(() => _copies--) : null,
                  icon: const Icon(Icons.remove, size: 18),
                ),
                SizedBox(
                  width: 36,
                  child: Text(
                    '$_copies',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                IconButton.outlined(
                  visualDensity: VisualDensity.compact,
                  onPressed: _copies < 20 ? () => _set(() => _copies++) : null,
                  icon: const Icon(Icons.add, size: 18),
                ),
              ],
            ),
          ],
        ),

        // Print queue card
        if (_queue.isNotEmpty)
          Card(
            color: cs.secondaryContainer.withValues(alpha: 0.7),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: cs.secondary,
                    foregroundColor: cs.onSecondary,
                    radius: 20,
                    child: Text('${_queue.length}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Print Queue (${_queue.length} item${_queue.length == 1 ? '' : 's'})',
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(color: cs.onSecondaryContainer),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${formatPaperLength(_queue.fold<int>(0, (a, b) => a + b.rows + 16) + _activeFeedRows)} on one strip, one tear-off',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSecondaryContainer),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Clear queue',
                    onPressed: () => setState(_queue.clear),
                    icon: Icon(Icons.delete_outline_rounded, color: cs.onSecondaryContainer),
                  ),
                  FilledButton(
                    onPressed: (_link != null && !_busy) ? _printQueue : null,
                    child: const Text('Print all'),
                  ),
                ],
              ),
            ),
          ),

        // Tactile thermal receipt preview OR inviting empty state
        if (_previewPng != null && bmp != null)
          ThermalReceiptPreview(
            previewPng: _previewPng!,
            totalRows: bmp.rows,
            savedRows: _savedRows,
            isLabel: _source == Source.label,
            ditherLabel: _supportsDither ? _ditherMode.label : null,
            onAddToQueue: _source == Source.label ? null : _addToQueue,
            onChangePhoto: _source == Source.image ? () => _pickPhoto(ImageSource.gallery) : null,
            onCameraPhoto: _source == Source.image ? () => _pickPhoto(ImageSource.camera) : null,
            onClearPhoto: (_source == Source.image && _photo != null) ? _clearPhoto : null,
          )
        else
          _emptyPreviewCard(),
      ],
    );
  }

  Widget _emptyPreviewCard() {
    final cs = Theme.of(context).colorScheme;
    final (IconData icon, String title, String subtitle, String? actionLabel, VoidCallback? action) = switch (_source) {
      Source.image => (
          Icons.add_photo_alternate_outlined,
          'Choose a photo to preview',
          'Pick from your gallery or camera, or share an image from any app.',
          'Open Gallery',
          () => _pickPhoto(ImageSource.gallery),
        ),
      Source.collage => (
          Icons.collections_outlined,
          'Build a multi-photo strip',
          'Select two or more photos to arrange into a compact thermal strip.',
          'Add Photos',
          _pickCollage,
        ),
      Source.doodle => (
          Icons.draw_outlined,
          'Sketch something quick',
          'Draw with your finger on the pad and print it straight to thermal paper.',
          'Open Drawing Pad',
          _openDoodle,
        ),
      _ => (
          Icons.receipt_long_outlined,
          'Nothing to preview yet',
          'Enter some text above to see your live 58 mm thermal receipt preview.',
          null,
          null,
        ),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            CircleAvatar(
              radius: 26,
              backgroundColor: cs.surfaceContainer,
              child: Icon(icon, size: 26, color: cs.primary),
            ),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleSmall, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
            if (actionLabel != null && action != null) ...[
              const SizedBox(height: 14),
              FilledButton.tonal(onPressed: action, child: Text(actionLabel)),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _sourceEditor() {
    final fontControls = <Widget>[
      _slider('Size', _fontSize, 14, 96, (v) => _set(() => _fontSize = v)),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<FontChoice>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: FontChoice.sans, label: Text('Sans')),
              ButtonSegment(value: FontChoice.serif, label: Text('Serif')),
              ButtonSegment(value: FontChoice.mono, label: Text('Mono')),
            ],
            selected: {_font},
            onSelectionChanged: (s) => _set(() => _font = s.first),
          ),
          FilterChip(
            label: const Text('Bold'),
            selected: _bold,
            onSelected: (v) => _set(() => _bold = v),
          ),
        ],
      ),
    ];

    switch (_source) {
      case Source.text:
        return [
          _field(_text, 'Text', lines: 5),
          const SizedBox(height: 4),
          ...fontControls,
          const SizedBox(height: 8),
          SegmentedButton<TextAlign>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: TextAlign.left, icon: Icon(Icons.format_align_left_rounded)),
              ButtonSegment(value: TextAlign.center, icon: Icon(Icons.format_align_center_rounded)),
              ButtonSegment(value: TextAlign.right, icon: Icon(Icons.format_align_right_rounded)),
            ],
            selected: {_align},
            onSelectionChanged: (s) => _set(() => _align = s.first),
          ),
        ];
      case Source.banner:
        return [
          _field(_text, 'Banner text', lines: 2),
          const SizedBox(height: 6),
          Text(
            'Prints along the paper strip, as tall as the 48 mm print head.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilterChip(label: const Text('Bold'), selected: _bold, onSelected: (v) => _set(() => _bold = v)),
            ],
          ),
        ];
      case Source.image:
        return [
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(_photo == null ? 'Gallery' : 'Change photo'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera'),
                ),
              ),
            ],
          ),
        ];
      case Source.qr:
        return [
          _field(_qr, 'Link or text', lines: 2),
          _field(_qrCaption, 'Caption (optional)'),
        ];
      case Source.note:
        return [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in NoteTemplate.values)
                ChoiceChip(
                  label: Text(t.label),
                  selected: _note == t,
                  onSelected: (_) => _set(() => _note = t),
                ),
            ],
          ),
          const SizedBox(height: 6),
          _field(
            _noteTitle,
            switch (_note) {
              NoteTemplate.giftTag => 'To',
              NoteTemplate.nameBadge => 'Name',
              NoteTemplate.receipt => 'Shop name',
              _ => 'Title',
            },
          ),
          _field(
            _noteBody,
            switch (_note) {
              NoteTemplate.giftTag => 'From',
              NoteTemplate.nameBadge => 'Subtitle',
              NoteTemplate.receipt => 'Lines, e.g. "Coffee 3.50"',
              _ => 'Note',
            },
            lines: 6,
          ),
        ];
      case Source.sticker:
        return [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final ic in stickerIcons)
                IconButton.filledTonal(
                  isSelected: _sticker == ic,
                  onPressed: () => _set(() => _sticker = ic),
                  icon: Icon(ic),
                ),
            ],
          ),
          const SizedBox(height: 6),
          _field(_stickerCaption, 'Caption (optional)'),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              label: const Text('Rounded outline'),
              selected: _stickerOutline,
              onSelected: (v) => _set(() => _stickerOutline = v),
            ),
          ),
        ];
      case Source.doodle:
        return [
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _openDoodle,
                  icon: const Icon(Icons.brush_rounded),
                  label: Text(_strokes.isEmpty ? 'Open drawing pad' : 'Keep drawing (${_strokes.length})'),
                ),
              ),
              if (_strokes.isNotEmpty) ...[
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: 'Clear drawing',
                  onPressed: () {
                    _strokes.clear();
                    _rebuild();
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ],
          ),
        ];
      case Source.collage:
        return [
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _pickCollage,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text('Add photos (${_collage.length})'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Clear collage',
                onPressed: _collage.isEmpty
                    ? null
                    : () {
                        _collage.clear();
                        _rebuild();
                      },
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 1, label: Text('1 col')),
              ButtonSegment(value: 2, label: Text('2 cols')),
              ButtonSegment(value: 3, label: Text('3 cols')),
            ],
            selected: {_collageCols},
            onSelectionChanged: (v) => _set(() => _collageCols = v.first),
          ),
        ];
      case Source.label:
        return [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final sz in labelSizes)
                ChoiceChip(
                  label: Text('${sz.$1}×${sz.$2} mm'),
                  selected: _labelSize == sz,
                  onSelected: (_) => _set(() => _labelSize = sz),
                ),
            ],
          ),
          const SizedBox(height: 6),
          _field(_labelText, 'Label text', lines: 4),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              FilterChip(
                label: const Text('Use photo'),
                selected: _labelUsePhoto,
                onSelected: (v) => _set(() => _labelUsePhoto = v),
              ),
              FilterChip(
                label: const Text('Add QR'),
                selected: _labelQr,
                onSelected: (v) => _set(() => _labelQr = v),
              ),
              FilterChip(
                label: const Text('Bold'),
                selected: _bold,
                onSelected: (v) => _set(() => _bold = v),
              ),
            ],
          ),
          if (_labelUsePhoto)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _pickPhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(_photo == null ? 'Pick image (or share from another app)' : 'Change image'),
              ),
            ),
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
          Text(
            'The solid block should print on the LEFT and the arrow should point LEFT. '
            'If not, flip "Bit order: LSB first" in the Printer tab.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.45),
          ),
        ];
    }
  }

  Widget _printerTab() {
    final cs = Theme.of(context).colorScheme;
    final link = _link;

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 32),
      children: [
        if (link != null)
          ValueListenableBuilder<PrinterStatus?>(
            valueListenable: link.status,
            builder: (context, status, _) => Card(
              color: cs.primaryContainer.withValues(alpha: 0.65),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: cs.primary,
                          foregroundColor: cs.onPrimary,
                          child: const Icon(Icons.print_rounded),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(link.name, style: Theme.of(context).textTheme.titleMedium),
                              Text(
                                '${link.device.id}  ·  ${link.dialect == Dialect.mxw ? 'MXW01 (22 21)' : 'Classic (51 78)'}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Refresh status',
                          onPressed: link.requestStatus,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                        IconButton(
                          tooltip: 'Disconnect',
                          onPressed: _busy ? null : _disconnect,
                          icon: const Icon(Icons.link_off_rounded),
                        ),
                      ],
                    ),
                    if (status != null) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (status.battery != null)
                            Chip(
                              avatar: const Icon(Icons.battery_std_rounded, size: 16),
                              label: Text('Battery ${status.battery}%'),
                              visualDensity: VisualDensity.compact,
                            ),
                          if (status.temperature != null)
                            Chip(
                              avatar: const Icon(Icons.thermostat_rounded, size: 16),
                              label: Text('${status.temperature}°C'),
                              visualDensity: VisualDensity.compact,
                            ),
                          if (status.warning != null)
                            Chip(
                              avatar: Icon(Icons.warning_amber_rounded, size: 16, color: cs.onErrorContainer),
                              backgroundColor: cs.errorContainer,
                              label: Text(status.warning!, style: TextStyle(color: cs.onErrorContainer)),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

        // Nearby Bluetooth devices
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 0, 4),
          child: Row(
            children: [
              Text('Nearby Bluetooth Printers', style: Theme.of(context).textTheme.titleSmall),
              const Spacer(),
              _scanning
                  ? TextButton.icon(
                      onPressed: _stopScan,
                      icon: const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      label: const Text('Stop'),
                    )
                  : FilledButton.tonalIcon(
                      onPressed: _busy ? null : _startScan,
                      icon: const Icon(Icons.bluetooth_searching_rounded, size: 18),
                      label: const Text('Scan'),
                    ),
            ],
          ),
        ),
        if (_found.isEmpty && !_scanning)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(Icons.bluetooth_rounded, color: cs.primary),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text('Power on your thermal printer and tap Scan. Uses Bluetooth LE only — no account or internet required.'),
                  ),
                ],
              ),
            ),
          ),
        for (final d in _found.values)
          if (d.id != link?.device.id)
            Card(
              child: ListTile(
                leading: _SignalIcon(d.rssi),
                title: Text(d.name.isEmpty ? 'Unnamed printer' : d.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${d.id}  ·  ${d.rssi} dBm'),
                trailing: _busy ? null : const Icon(Icons.chevron_right_rounded),
                onTap: _busy ? null : () => _connect(d),
              ),
            ),

        const SizedBox(height: 8),

        // Print settings
        _section(
          'Print Settings',
          children: [
            _slider('Density (heat)', _density, 0, 100, (v) => _set(() => _density = v, rebuild: false)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Trim blank space'),
              subtitle: const Text('Cut empty rows above and below content'),
              value: _trim,
              onChanged: (v) => _set(() => _trim = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Squeeze gaps'),
              subtitle: const Text('Shorten long blank stretches inside content'),
              value: _squeeze,
              onChanged: (v) => _set(() => _squeeze = v),
            ),
            _slider(
              link?.dialect == Dialect.mxw ? 'Tear-off feed · MXW01 (mm)' : 'Tear-off feed · Classic (mm)',
              _activeFeedRows / 8,
              0,
              30,
              (v) => _set(() {
                final rows = (v * 8).round();
                if (link?.dialect == Dialect.mxw) {
                  _feedRowsMxw = rows;
                } else {
                  _feedRows = rows;
                }
              }),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Print the ruler, tear it off, and set the feed to the number at the torn edge.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: (link != null && !_busy) ? _printRuler : null,
                  child: const Text('Print ruler'),
                ),
              ],
            ),
            const Divider(height: 22),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Label gap paper'),
              subtitle: Text(_gapThreshold == null ? 'Not learned' : 'Learned (sensor level $_gapThreshold)'),
              trailing: FilledButton.tonal(
                onPressed: (link != null && link.dialect == Dialect.mxw && !_busy) ? _learnGap : null,
                child: const Text('Learn gap'),
              ),
            ),
            if (link != null) ...[
              const SizedBox(height: 6),
              Text('Protocol dialect', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<Dialect>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: Dialect.catPrinter, label: Text('Classic (51 78)')),
                    ButtonSegment(value: Dialect.mxw, label: Text('MXW (22 21)')),
                  ],
                  selected: {link.dialect},
                  onSelectionChanged: (s) {
                    setState(() => link.dialect = s.first);
                    log('manual dialect set to ${link.dialect.name}');
                    unawaited(link.requestStatus());
                    unawaited(_rebuild());
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Bit order: LSB first'),
              subtitle: const Text('Flip if the test pattern prints scrambled'),
              value: _lsbFirst,
              onChanged: (v) => _set(() => _lsbFirst = v),
            ),
          ],
        ),

        // Appearance & About
        _section(
          'Appearance & Privacy',
          children: [
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_rounded, size: 16), label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_rounded, size: 16), label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_rounded, size: 16), label: Text('Dark')),
                ],
                selected: {widget.themeMode},
                onSelectionChanged: (s) => widget.onThemeModeChanged?.call(s.first),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.verified_user_outlined, color: cs.tertiary),
              title: const Text('About & Privacy'),
              subtitle: const Text('100% offline, Bluetooth-only, MIT open source'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _openAbout,
            ),
          ],
        ),
      ],
    );
  }

  Widget _historyTab() {
    final cs = Theme.of(context).colorScheme;
    if (_history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 32,
                backgroundColor: cs.surfaceContainer,
                child: Icon(Icons.history_rounded, size: 32, color: cs.primary),
              ),
              const SizedBox(height: 14),
              Text('No print history yet', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                'Everything you print is saved locally on your device so you can reprint with one tap.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 640 ? 4 : (constraints.maxWidth >= 420 ? 3 : 2);
        return GridView.builder(
          padding: const EdgeInsets.all(14),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 0.72,
          ),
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
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          leading: const Icon(Icons.print_rounded),
                          title: const Text('Print again'),
                          subtitle: Text(_link == null ? 'Connect a printer first' : 'Send to ${_link!.name}'),
                          enabled: _link != null && !_busy,
                          onTap: () {
                            Navigator.pop(ctx);
                            _reprint(h);
                          },
                        ),
                        ListTile(
                          leading: Icon(Icons.delete_outline_rounded, color: cs.error),
                          title: Text('Delete from history', style: TextStyle(color: cs.error)),
                          onTap: () {
                            Navigator.pop(ctx);
                            setState(() => _history.removeAt(i));
                            _prefs?.setString('history', jsonEncode(_history));
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: Container(
                        color: AppPalette.thermalPaper,
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        child: Image.memory(
                          base64Decode(h['png'] as String),
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.none,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      child: Row(
                        children: [
                          Icon(Icons.schedule_rounded, size: 12, color: cs.onSurfaceVariant),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '${when.month}/${when.day} ${when.hour}:${when.minute.toString().padLeft(2, '0')}',
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _logTab() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
      child: Column(
        children: [
          Row(
            children: [
              Text('BLE & Protocol Log', style: Theme.of(context).textTheme.titleSmall),
              const Spacer(),
              if (_log.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(_log.clear),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('Clear'),
                ),
              TextButton.icon(
                onPressed: _log.isEmpty
                    ? null
                    : () async {
                        final text = _log.reversed.join('\n');
                        try {
                          await _share.invokeMethod<bool>('shareText', {
                            'subject': 'Open Thermal Print BLE Log',
                            'text': text,
                          });
                        } catch (_) {
                          await Clipboard.setData(ClipboardData(text: text));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Log copied')));
                          }
                        }
                      },
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Share'),
              ),
              TextButton.icon(
                onPressed: _log.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: _log.reversed.join('\n')));
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Log copied')));
                        }
                      },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Card(
              margin: EdgeInsets.zero,
              color: cs.surfaceContainer,
              child: _log.isEmpty
                  ? Center(
                      child: Text(
                        'Bluetooth and printer frames will appear here.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _log.length,
                      itemBuilder: (_, i) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          _log[i],
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.35),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------- helpers ----------------

  void _set(VoidCallback f, {bool rebuild = true}) {
    setState(f);
    _save();
    if (rebuild) _rebuildSoon();
  }

  Widget _sourceTile(Source src) {
    final selected = _source == src;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accent = src.accent;

    return Material(
      color: selected
          ? accent.withValues(alpha: isDark ? 0.28 : 0.16)
          : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? accent : cs.outlineVariant,
          width: selected ? 1.8 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          setState(() => _source = src);
          _rebuild();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: selected ? accent : accent.withValues(alpha: isDark ? 0.22 : 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  src.icon,
                  size: 20,
                  color: selected ? Colors.white : (isDark ? accent.withValues(alpha: 0.95) : accent),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                src.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _historyShortcutTile() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    const accent = Color(0xFF4A6B7C);

    return Material(
      color: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _tab = 1),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: _history.isNotEmpty,
                label: Text('${_history.length}'),
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: isDark ? 0.22 : 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.history_rounded, size: 20, color: accent),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'History',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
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
          decoration: InputDecoration(labelText: label),
        ),
      );

  Widget _section(String title, {Widget? trailing, required List<Widget> children}) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  const Spacer(),
                  if (trailing != null) trailing,
                ],
              ),
              const SizedBox(height: 6),
              ...children,
            ],
          ),
        ),
      );

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> onChanged, {int digits = 0}) =>
      Row(
        children: [
          SizedBox(
            width: 132,
            child: Text(
              '$label  ${v.toStringAsFixed(digits)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(
            child: Slider(value: v.clamp(min, max), min: min, max: max, onChanged: onChanged),
          ),
        ],
      );
}

class _SignalIcon extends StatelessWidget {
  const _SignalIcon(this.rssi);
  final int rssi;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CircleAvatar(
      backgroundColor: cs.surfaceContainer,
      child: Icon(
        rssi > -60
            ? Icons.signal_cellular_4_bar
            : rssi > -75
                ? Icons.signal_cellular_alt
                : Icons.signal_cellular_alt_1_bar,
        color: cs.primary,
        size: 20,
      ),
    );
  }
}

class DoodlePage extends StatefulWidget {
  const DoodlePage({super.key, required this.strokes});
  final List<Stroke> strokes;

  @override
  State<DoodlePage> createState() => _DoodlePageState();
}

class _DoodlePageState extends State<DoodlePage> {
  double _pen = 6;
  static const _presets = <(String, double)>[
    ('Fine', 3),
    ('Medium', 7),
    ('Bold', 14),
    ('Marker', 24),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Drawing Pad'),
          actions: [
            IconButton(
              tooltip: 'Undo',
              onPressed: widget.strokes.isEmpty ? null : () => setState(widget.strokes.removeLast),
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: 'Clear',
              onPressed: widget.strokes.isEmpty ? null : () => setState(widget.strokes.clear),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                DoodlePad(strokes: widget.strokes, penWidth: _pen, onChanged: () => setState(() {})),
                const SizedBox(height: 14),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final p in _presets)
                              ChoiceChip(
                                label: Text(p.$1),
                                selected: (_pen - p.$2).abs() < 1.5,
                                onSelected: (_) => setState(() => _pen = p.$2),
                              ),
                          ],
                        ),
                        Row(
                          children: [
                            Text('Pen ${_pen.round()} px', style: const TextStyle(fontWeight: FontWeight.w500)),
                            Expanded(
                              child: Slider(
                                value: _pen,
                                min: 2,
                                max: 30,
                                onChanged: (v) => setState(() => _pen = v),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
