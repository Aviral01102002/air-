import 'dart:js_interop';
import 'dart:math';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:web/web.dart' as web;

@JS('airSketchStart')
external JSPromise<JSAny?> startCamera(
  web.HTMLVideoElement video,
  JSFunction onFrame,
  JSFunction onStatus,
  JSFunction onVoice,
);

@JS('airSketchStop')
external void stopCamera();

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff5844ad)),
        scaffoldBackgroundColor: const Color(0xfff5f3fa),
      ),
      home: const Sketchbook(),
    ));

enum Tool { pen, eraser, line, rectangle, ellipse }

class Stroke {
  Stroke(this.tool, this.color, this.width, Offset first) : points = [first];

  final Tool tool;
  final Color color;
  final double width;
  final List<Offset> points;

  bool get freehand => tool == Tool.pen || tool == Tool.eraser;

  void add(Offset point) {
    if (freehand || points.length == 1) {
      points.add(point);
    } else {
      points[1] = point;
    }
  }
}

class InkNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

class Sketchbook extends StatefulWidget {
  const Sketchbook({super.key});

  @override
  State<Sketchbook> createState() => _SketchbookState();
}

class _SketchbookState extends State<Sketchbook> {
  static const colors = [
    Color(0xff252238),
    Color(0xff5148c8),
    Color(0xff2379ca),
    Color(0xff13836b),
    Color(0xffefb545),
    Color(0xffe66b34),
    Color(0xffce4162),
    Color(0xff994caa),
  ];
  static const toolIcons = {
    Tool.pen: Icons.edit_outlined,
    Tool.eraser: Icons.auto_fix_normal,
    Tool.line: Icons.show_chart,
    Tool.rectangle: Icons.crop_square,
    Tool.ellipse: Icons.circle_outlined,
  };

  final _artwork = GlobalKey();
  final _ink = InkNotifier();
  final _cursor = ValueNotifier<Offset?>(null);
  final _strokes = <Stroke>[];
  final _redo = <Stroke>[];
  late final web.HTMLVideoElement _video;
  Stroke? _active;
  int? _pointer;
  bool _pinched = false;
  bool _tracked = false;
  bool _camera = false;
  bool _loading = false;
  bool _exporting = false;
  bool _showCameraBackground = false;
  String? _lastVoiceCommand;
  String _status =
      'Raise only your index finger to draw. Raise two fingers to stop. Speak commands like "red", "gola banao", "mitao", "saaf".';
  Tool _tool = Tool.pen;
  Color _color = colors.first;
  double _width = 6;

  @override
  void initState() {
    super.initState();
    _video = web.HTMLVideoElement()
      ..autoplay = true
      ..muted = true
      ..setAttribute('playsinline', '')
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover'
      ..style.transform = 'scaleX(-1)'
      ..style.pointerEvents = 'none';
    ui_web.platformViewRegistry.registerViewFactory(
      'air-sketch-camera',
      (_) => _video,
    );
  }

  @override
  void dispose() {
    stopCamera();
    _cursor.dispose();
    _ink.dispose();
    super.dispose();
  }

  RenderRepaintBoundary? get _canvas =>
      _artwork.currentContext?.findRenderObject() as RenderRepaintBoundary?;

  Offset _unit(Offset point, Size size) => Offset(
        (point.dx / size.width).clamp(0.0, 1.0).toDouble(),
        (point.dy / size.height).clamp(0.0, 1.0).toDouble(),
      );

  void _begin(Offset point) {
    _active = Stroke(_tool, _color, _width, point);
    _ink.notify();
  }

  void _move(Offset point) {
    _active?.add(point);
    _ink.notify();
  }

  void _finish() {
    final stroke = _active;
    if (stroke != null) {
      setState(() {
        _strokes.add(stroke);
        _redo.clear();
        _active = null;
      });
    }
  }

  void _endPointer(PointerEvent event) {
    if (_pointer != event.pointer) {
      return;
    }
    _pointer = null;
    _finish();
  }

  void _resetTracking() {
    _cursor.value = null;
    if (_tracked || _pinched) {
      setState(() {
        _tracked = false;
        _pinched = false;
      });
    }
    if (_pointer == null) {
      _finish();
    }
  }

  void _showVoiceToast(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.mic, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Text(message, style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xff5844ad),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _autoDrawShape(String shape) {
    setState(() {
      if (shape == 'circle') {
        final stroke = Stroke(Tool.ellipse, _color, _width, const Offset(0.35, 0.35));
        stroke.add(const Offset(0.65, 0.65));
        _strokes.add(stroke);
      } else if (shape == 'square') {
        final stroke = Stroke(Tool.rectangle, _color, _width, const Offset(0.35, 0.35));
        stroke.add(const Offset(0.65, 0.65));
        _strokes.add(stroke);
      } else if (shape == 'line') {
        final stroke = Stroke(Tool.line, _color, _width, const Offset(0.3, 0.5));
        stroke.add(const Offset(0.7, 0.5));
        _strokes.add(stroke);
      } else if (shape == 'heart') {
        final stroke = Stroke(Tool.pen, _color, _width, const Offset(0.5, 0.4));
        for (double t = 0; t <= 2 * pi; t += 0.1) {
          final x = 16 * sin(t) * sin(t) * sin(t);
          final y = -(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t));
          stroke.add(Offset(0.5 + x * 0.012, 0.48 + y * 0.012));
        }
        _strokes.add(stroke);
      } else if (shape == 'star') {
        final stroke = Stroke(Tool.pen, _color, _width, const Offset(0.5, 0.32));
        const cx = 0.5;
        const cy = 0.5;
        const outerR = 0.18;
        const innerR = 0.08;
        for (int i = 0; i <= 10; i++) {
          final r = (i % 2 == 0) ? outerR : innerR;
          final angle = (i * 36) * pi / 180 - pi / 2;
          stroke.add(Offset(cx + r * cos(angle), cy + r * sin(angle)));
        }
        _strokes.add(stroke);
      }
      _redo.clear();
    });
  }

  void _handleVoiceCommand(JSString jsText) {
    if (!mounted) {
      return;
    }
    final text = jsText.toDart.toLowerCase();
    setState(() {
      _lastVoiceCommand = text;
    });

    // 1. COLORS
    if (text.contains('red') || text.contains('lal') || text.contains('लाल')) {
      setState(() => _color = const Color(0xffce4162));
      _showVoiceToast('Color: Red');
    } else if (text.contains('blue') || text.contains('neela') || text.contains('नीला')) {
      setState(() => _color = const Color(0xff2379ca));
      _showVoiceToast('Color: Blue');
    } else if (text.contains('green') || text.contains('hara') || text.contains('हरा')) {
      setState(() => _color = const Color(0xff13836b));
      _showVoiceToast('Color: Green');
    } else if (text.contains('yellow') || text.contains('peela') || text.contains('पीला') || text.contains('gold')) {
      setState(() => _color = const Color(0xffefb545));
      _showVoiceToast('Color: Yellow');
    } else if (text.contains('purple') || text.contains('begani') || text.contains('बैंगनी')) {
      setState(() => _color = const Color(0xff994caa));
      _showVoiceToast('Color: Purple');
    } else if (text.contains('orange') || text.contains('narangi') || text.contains('नारंगी')) {
      setState(() => _color = const Color(0xffe66b34));
      _showVoiceToast('Color: Orange');
    } else if (text.contains('black') || text.contains('kala') || text.contains('काला') || text.contains('charcoal')) {
      setState(() => _color = const Color(0xff252238));
      _showVoiceToast('Color: Black');
    }

    // 2. TOOLS / SHAPES
    else if (text.contains('eraser') || text.contains('mitao') || text.contains('rubber') || text.contains('मिटाओ')) {
      setState(() => _tool = Tool.eraser);
      _showVoiceToast('Tool: Eraser');
    } else if (text.contains('pen') || text.contains('pencil') || text.contains('kalam') || text.contains('कलम')) {
      setState(() => _tool = Tool.pen);
      _showVoiceToast('Tool: Pen');
    } else if (text.contains('star') || text.contains('tara') || text.contains('तारा')) {
      _autoDrawShape('star');
      _showVoiceToast('Drawing Star');
    } else if (text.contains('heart') || text.contains('dil') || text.contains('दिल')) {
      _autoDrawShape('heart');
      _showVoiceToast('Drawing Heart');
    } else if (text.contains('circle') || text.contains('gola') || text.contains('गोला') || text.contains('vritt')) {
      if (text.contains('banao') || text.contains('draw') || text.contains('bana') || text.contains('बनाओ') || text.contains('banaye')) {
        _autoDrawShape('circle');
        _showVoiceToast('Drawing Circle');
      } else {
        setState(() => _tool = Tool.ellipse);
        _showVoiceToast('Tool: Circle/Ellipse');
      }
    } else if (text.contains('square') || text.contains('rectangle') || text.contains('chaukona') || text.contains('aayat')) {
      if (text.contains('banao') || text.contains('draw') || text.contains('bana') || text.contains('बनाओ') || text.contains('banaye')) {
        _autoDrawShape('square');
        _showVoiceToast('Drawing Square');
      } else {
        setState(() => _tool = Tool.rectangle);
        _showVoiceToast('Tool: Rectangle');
      }
    } else if (text.contains('line') || text.contains('rekha') || text.contains('रेखा')) {
      if (text.contains('banao') || text.contains('draw') || text.contains('khincho') || text.contains('बनाओ')) {
        _autoDrawShape('line');
        _showVoiceToast('Drawing Line');
      } else {
        setState(() => _tool = Tool.line);
        _showVoiceToast('Tool: Line');
      }
    }

    // 3. ACTIONS
    else if (text.contains('clear') || text.contains('saaf') || text.contains('delete') || text.contains('साफ') || text.contains('hatao')) {
      _editHistory(() {
        _strokes.clear();
        _redo.clear();
      });
      _showVoiceToast('Canvas Cleared');
    } else if (text.contains('undo') || text.contains('piche') || text.contains('पीछे')) {
      if (_strokes.isNotEmpty) {
        _editHistory(() => _redo.add(_strokes.removeLast()));
        _showVoiceToast('Undo');
      }
    } else if (text.contains('redo')) {
      if (_redo.isNotEmpty) {
        _editHistory(() => _strokes.add(_redo.removeLast()));
        _showVoiceToast('Redo');
      }
    } else if (text.contains('mota') || text.contains('thicker') || text.contains('bada') || text.contains('मोटा')) {
      setState(() => _width = (_width + 6).clamp(2.0, 32.0));
      _showVoiceToast('Thicker Pen (${_width.round()}px)');
    } else if (text.contains('patla') || text.contains('thinner') || text.contains('chhota') || text.contains('पतला')) {
      setState(() => _width = (_width - 6).clamp(2.0, 32.0));
      _showVoiceToast('Thinner Pen (${_width.round()}px)');
    }
  }

  void _frame(JSBoolean tracked, JSNumber x, JSNumber y, JSNumber ratio) {
    if (!mounted || !_camera) {
      return;
    }
    final isTrackedNow = tracked.toDart;
    if (!isTrackedNow) {
      _resetTracking();
      return;
    }

    final sample = _unit(Offset(x.toDartDouble, y.toDartDouble), const Size(1, 1));
    final current = _cursor.value;

    if (current != null) {
      final jump = (sample - current).distance;
      if (jump > 0.25) {
        _cursor.value = sample;
        _finish();
        return;
      }
    }

    final point = Offset.lerp(current ?? sample, sample, 0.42)!;
    _cursor.value = point;
    final wasPinched = _pinched;
    final isPinchedNow = ratio.toDartDouble < (wasPinched ? 0.38 : 0.28);

    if (isTrackedNow != _tracked || isPinchedNow != _pinched) {
      setState(() {
        _tracked = isTrackedNow;
        _pinched = isPinchedNow;
      });
    }

    if (_pointer != null) {
      return;
    }
    if (!isPinchedNow) {
      _finish();
    } else if (!wasPinched) {
      _begin(point);
    } else if (_active != null) {
      _move(point);
    }
  }

  void _toggleCamera() {
    if (_camera || _loading) {
      stopCamera();
      _resetTracking();
      setState(() {
        _camera = false;
        _loading = false;
        _tracked = false;
        _showCameraBackground = false;
        _lastVoiceCommand = null;
        _status = 'Camera off. Draw with mouse/touch or enable camera.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _status = 'Waiting for camera & mic permissions…';
    });
    startCamera(_video, _frame.toJS, ((JSBoolean ready, JSString message) {
      if (!mounted) {
        return;
      }
      if (!ready.toDart) {
        _resetTracking();
      }
      setState(() {
        _camera = ready.toDart;
        _loading = false;
        if (!ready.toDart) {
          _tracked = false;
        }
        _status = message.toDart;
      });
    }).toJS, _handleVoiceCommand.toJS);
  }

  void _editHistory(VoidCallback edit) {
    setState(() {
      _active = null;
      _pointer = null;
      edit();
    });
  }

  Future<void> _export() async {
    final canvas = _canvas;
    if (canvas == null || _exporting) {
      return;
    }
    setState(() => _exporting = true);
    ui.Image? image;
    try {
      image = await canvas.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw StateError('PNG encoding failed');
      }
      final blob = web.Blob(
        <JSAny>[data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes).toJS]
            .toJS,
        web.BlobPropertyBag(type: 'image/png'),
      );
      final url = web.URL.createObjectURL(blob);
      final link = web.HTMLAnchorElement()
        ..href = url
        ..download = 'air-sketch.png';
      web.document.body?.appendChild(link);
      link.click();
      link.remove();
      Future<void>.delayed(const Duration(seconds: 5), () {
        web.URL.revokeObjectURL(url);
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export the sketch.')),
        );
      }
    } finally {
      image?.dispose();
      if (mounted) {
        setState(() => _exporting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1320),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      Text('Air Sketch',
                          style: theme.textTheme.headlineMedium
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _camera
                                ? () => setState(() =>
                                    _showCameraBackground =
                                        !_showCameraBackground)
                                : null,
                            icon: Icon(_showCameraBackground
                                ? Icons.layers
                                : Icons.layers_outlined),
                            label: Text(_showCameraBackground
                                ? 'Hide camera bg'
                                : 'Camera bg'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _toggleCamera,
                            icon: Icon(_camera || _loading
                                ? Icons.videocam_off_outlined
                                : Icons.videocam_outlined),
                            label: Text(_loading
                                ? 'Cancel camera'
                                : _camera
                                    ? 'Disable camera'
                                    : 'Enable camera & mic'),
                          ),
                          FilledButton.icon(
                            onPressed: _exporting ? null : _export,
                            icon: const Icon(Icons.download),
                            label: const Text('Export PNG'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final entry in toolIcons.entries)
                          IconButton(
                            tooltip: entry.key.name,
                            isSelected: _tool == entry.key,
                            style: IconButton.styleFrom(
                              backgroundColor: _tool == entry.key
                                  ? theme.colorScheme.secondaryContainer
                                  : null,
                            ),
                            onPressed: () => setState(() => _tool = entry.key),
                            icon: Icon(entry.value),
                          ),
                        const SizedBox(width: 12),
                        for (var i = 0; i < colors.length; i++)
                          IconButton(
                            tooltip: const [
                              'Charcoal',
                              'Indigo',
                              'Blue',
                              'Green',
                              'Gold',
                              'Orange',
                              'Rose',
                              'Purple',
                            ][i],
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(() {
                              _color = colors[i];
                              if (_tool == Tool.eraser) {
                                _tool = Tool.pen;
                              }
                            }),
                            icon: CircleAvatar(
                              radius: 12,
                              backgroundColor: colors[i],
                              child: _color == colors[i] && _tool != Tool.eraser
                                  ? const Icon(Icons.check,
                                      size: 15, color: Colors.white)
                                  : null,
                            ),
                          ),
                        const SizedBox(width: 12),
                        Text('${_width.round()} px'),
                        SizedBox(
                          width: 112,
                          child: Slider(
                            min: 2,
                            max: 32,
                            divisions: 30,
                            value: _width,
                            onChanged: (value) =>
                                setState(() => _width = value),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Undo',
                          onPressed: _strokes.isEmpty
                              ? null
                              : () => _editHistory(
                                  () => _redo.add(_strokes.removeLast())),
                          icon: const Icon(Icons.undo),
                        ),
                        IconButton(
                          tooltip: 'Redo',
                          onPressed: _redo.isEmpty
                              ? null
                              : () => _editHistory(
                                  () => _strokes.add(_redo.removeLast())),
                          icon: const Icon(Icons.redo),
                        ),
                        IconButton(
                          tooltip: 'Clear canvas',
                          onPressed: _strokes.isEmpty ? null : _clear,
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xffded9e8)),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(1),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(15),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final size = constraints.biggest;
                              return Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (_camera && _showCameraBackground) ...[
                                    Positioned.fill(
                                      child: Opacity(
                                        opacity: 0.35,
                                        child: const HtmlElementView(
                                            viewType: 'air-sketch-camera'),
                                      ),
                                    ),
                                  ],
                                  MouseRegion(
                                    cursor: SystemMouseCursors.precise,
                                    child: Listener(
                                      behavior: HitTestBehavior.opaque,
                                      onPointerDown: (event) {
                                        if (_pointer != null ||
                                            event.buttons != 1) {
                                          return;
                                        }
                                        _finish();
                                        _pointer = event.pointer;
                                        _begin(_unit(event.localPosition, size));
                                      },
                                      onPointerMove: (event) {
                                        if (_pointer == event.pointer) {
                                          _move(_unit(event.localPosition, size));
                                        }
                                      },
                                      onPointerUp: _endPointer,
                                      onPointerCancel: _endPointer,
                                      child: RepaintBoundary(
                                        key: _artwork,
                                        child: CustomPaint(
                                          painter: InkPainter(
                                            _strokes,
                                            () => _active,
                                            _ink,
                                            drawWhiteBackground:
                                                !_showCameraBackground ||
                                                    _exporting,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  IgnorePointer(
                                    child: CustomPaint(
                                        painter: CursorPainter(_cursor)),
                                  ),
                                  if (_lastVoiceCommand != null)
                                    Positioned(
                                      top: 16,
                                      right: 16,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: const Color.fromRGBO(0, 0, 0, 0.7),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.mic,
                                                color: Colors.greenAccent,
                                                size: 16),
                                            const SizedBox(width: 6),
                                            Text(
                                              '"$_lastVoiceCommand"',
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13,
                                                  fontWeight:
                                                      FontWeight.w600),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: !_camera || !_tracked
                              ? Colors.red
                              : _pinched
                                  ? Colors.green
                                  : Colors.grey,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(_status,
                              style: theme.textTheme.bodySmall)),
                      if (!_showCameraBackground &&
                          (_camera || _loading)) ...[
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 96,
                          height: 64,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: const HtmlElementView(
                                viewType: 'air-sketch-camera'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the canvas?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Clear')),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      _editHistory(() {
        _strokes.clear();
        _redo.clear();
      });
    }
  }
}

class InkPainter extends CustomPainter {
  InkPainter(
    this.strokes,
    this.active,
    Listenable repaint, {
    this.drawWhiteBackground = true,
  }) : super(repaint: repaint);

  final List<Stroke> strokes;
  final Stroke? Function() active;
  final bool drawWhiteBackground;

  @override
  void paint(Canvas canvas, Size size) {
    if (drawWhiteBackground) {
      canvas.drawPaint(Paint()..color = Colors.white);
    }
    for (final stroke in strokes) {
      _draw(canvas, size, stroke);
    }
    final current = active();
    if (current != null) {
      _draw(canvas, size, current);
    }
  }

  void _draw(Canvas canvas, Size size, Stroke stroke) {
    Offset scale(Offset point) =>
        Offset(point.dx * size.width, point.dy * size.height);
    final paint = Paint()
      ..color = stroke.tool == Tool.eraser ? Colors.white : stroke.color
      ..strokeWidth = stroke.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final first = scale(stroke.points.first);
    if (stroke.points.length == 1) {
      canvas.drawCircle(
          first, stroke.width / 2, paint..style = PaintingStyle.fill);
      return;
    }
    final last = scale(stroke.points.last);
    final bounds = Rect.fromPoints(first, last);
    switch (stroke.tool) {
      case Tool.line:
        canvas.drawLine(first, last, paint);
      case Tool.rectangle:
        canvas.drawRect(bounds, paint);
      case Tool.ellipse:
        canvas.drawOval(bounds, paint);
      case Tool.pen:
      case Tool.eraser:
        final path = Path()..moveTo(first.dx, first.dy);
        var previous = first;
        for (var i = 1; i < stroke.points.length; i++) {
          final next = scale(stroke.points[i]);
          final middle = (previous + next) / 2;
          path.quadraticBezierTo(
              previous.dx, previous.dy, middle.dx, middle.dy);
          previous = next;
        }
        path.lineTo(last.dx, last.dy);
        canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant InkPainter oldDelegate) => true;
}

class CursorPainter extends CustomPainter {
  CursorPainter(this.cursor) : super(repaint: cursor);

  final ValueListenable<Offset?> cursor;

  @override
  void paint(Canvas canvas, Size size) {
    final point = cursor.value;
    if (point == null) {
      return;
    }
    final position = Offset(point.dx * size.width, point.dy * size.height);
    final paint = Paint()..style = PaintingStyle.stroke;
    canvas.drawCircle(
        position, 9, paint..color = Colors.white..strokeWidth = 4);
    canvas.drawCircle(
        position, 9, paint..color = const Color(0xff5844ad)..strokeWidth = 2);
    canvas.drawCircle(position, 2, Paint()..color = const Color(0xff5844ad));
  }

  @override
  bool shouldRepaint(covariant CursorPainter oldDelegate) =>
      oldDelegate.cursor != cursor;
}
