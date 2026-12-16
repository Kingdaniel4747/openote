import 'text_context_menu.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../theme/onote_theme.dart';
import '../theme/tokens.dart';
import '../l10n/app_strings.dart';
import 'onote_dialog.dart';

/// The picker's own hex convention, decoded: `RRGGBB` (opaque) or `RRGGBBAA`.
/// Public because everything that STORES a picked colour needs the same
/// reading of it when it draws — a second parser is a second convention.
Color? onoteColorFromHex(String? hex) {
  if (hex == null) return null;
  final h = hex.replaceFirst('#', '');
  final v = int.tryParse(h, radix: 16);
  if (v == null) return null;
  if (h.length == 6) return Color(0xFF000000 | v);
  if (h.length == 8) return Color(((v & 0xFF) << 24) | (v >> 8));
  return null;
}

/// Presets and recent colours, with a wheel and exact RRGGBB or RRGGBBAA input.
/// [title] names what the colour is FOR. The dialog used to say "Text
/// colour" whichever caller opened it, so choosing "Background colour…" on a
/// box put up a window headed "Text colour" — one of the two callers was
/// always contradicting the menu item that opened it.
Future<String?> showOnoteColorPicker(
  BuildContext context,
  AppState app, {
  String? initial,
  String title = 'Text colour',
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onAddToToolbar,
}) {
  return showOnoteDialog<String>(
    context: context,
    builder: (ctx) => _ColorPickerDialog(
      app: app,
      initial: initial,
      title: title,
      onChanged: onChanged,
      onAddToToolbar: onAddToToolbar,
    ),
  );
}

// 10 hues × 5 shades, OneNote-style standard grid.
const _baseHues = <double>[0, 25, 48, 90, 140, 175, 210, 240, 275, 320];

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({
    required this.app,
    this.initial,
    required this.title,
    this.onChanged,
    this.onAddToToolbar,
  });
  final AppState app;
  final String? initial;

  /// What the colour is FOR, so the heading agrees with the menu item that
  /// opened it.
  final String title;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onAddToToolbar;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late HSVColor _hsv;
  bool _customOpen = false;
  late final TextEditingController _hex;

  @override
  void initState() {
    super.initState();
    final c = _parse(widget.initial) ?? const Color(0xFFC63838);
    _hsv = HSVColor.fromColor(c);
    _hex = TextEditingController(text: _toHex(c));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  static Color? _parse(String? hex) {
    if (hex == null) return null;
    final h = hex.replaceFirst('#', '');
    final v = int.tryParse(h, radix: 16);
    if (v == null) return null;
    if (h.length == 6) return Color(0xFF000000 | v);
    if (h.length == 8) return Color(((v & 0xFF) << 24) | (v >> 8));
    return null;
  }

  static String _toHex(Color c) {
    final a = (c.a * 255).round(), r = (c.r * 255).round();
    final g = (c.g * 255).round(), b = (c.b * 255).round();
    String two(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    return a == 255
        ? '${two(r)}${two(g)}${two(b)}'
        : '${two(r)}${two(g)}${two(b)}${two(a)}';
  }

  Color get _color => _hsv.toColor();

  void _setColor(Color c) {
    setState(() {
      _hsv = HSVColor.fromColor(c);
      _hex.text = _toHex(c);
    });
    widget.onChanged?.call(_toHex(c));
  }

  @override
  Widget build(BuildContext context) {
    void choose(Color color) {
      final hex = _toHex(color);
      widget.onChanged?.call(hex);
      Navigator.pop(context, hex);
    }

    void submit({bool addToToolbar = false}) {
      final color = onoteColorFromHex(_hex.text.trim());
      if (color == null) return;
      final hex = _toHex(color);
      widget.app.rememberCustomColor(hex);
      if (addToToolbar) widget.onAddToToolbar!(hex);
      choose(color);
    }

    Widget swatch(Color c, {double size = 24}) => Tooltip(
        message: '#${_toHex(c)}',
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: () => _customOpen ? _setColor(c) : choose(c),
          borderRadius: BorderRadius.circular(4),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: _color.toARGB32() == c.toARGB32()
                    ? Theme.of(context).colorScheme.primary
                    : OnoteColors.paper300,
                width: _color.toARGB32() == c.toARGB32() ? 2 : 1,
              ),
            ),
          ),
        ));

    return AlertDialog(
      title: AppText(widget.title),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The standard grid is the complete fixed palette. The former
              // top row mixed theme-aware ink and special colours into it,
              // making the same position mean different things by tool/theme.
              for (final shade in const [0.95, 0.75, 0.55, 0.35])
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Wrap(
                    spacing: 5,
                    children: [
                      for (final h in _baseHues)
                        swatch(
                          HSVColor.fromAHSV(
                            1,
                            h,
                            shade < 0.6 ? 1 : .85,
                            shade,
                          ).toColor(),
                        ),
                    ],
                  ),
                ),
              if (widget.app.customColors.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'RECENT',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .6,
                    color: context.surfaces.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 5,
                  children: [
                    for (final hex in widget.app.customColors)
                      if (_parse(hex) != null) swatch(_parse(hex)!),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              TextButton.icon(
                icon: Icon(
                  _customOpen ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                ),
                label: const AppText('More colours'),
                onPressed: () => setState(() => _customOpen = !_customOpen),
              ),
              if (_customOpen) ...[
                Center(
                  child: SizedBox.square(
                    dimension: 152,
                    child: LayoutBuilder(builder: (context, constraints) {
                      final size = constraints.biggest;
                      return GestureDetector(
                        onPanDown: (event) => _wheelAt(event.localPosition, size),
                        onPanUpdate: (event) => _wheelAt(event.localPosition, size),
                        child: CustomPaint(painter: _WheelPainter(_hsv)),
                      );
                    }),
                  ),
                ),
                Row(children: [
                  const AppText('Brightness'),
                  Expanded(child: Slider(
                    value: _hsv.value,
                    onChanged: (value) => _updateMix(_hsv.withValue(value)),
                  )),
                ]),
                Row(
                  children: [
                    const Text('Hex  #', style: TextStyle(fontSize: 12)),
                    SizedBox(
                      width: 110,
                      child: TextField(
                        contextMenuBuilder: onoteDefaultTextContextMenu,
                        controller: _hex,
                        style: const TextStyle(
                          fontSize: 13,
                          fontFamily: 'JetBrains Mono',
                          fontFamilyFallback: onoteFontFallback,
                        ),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: UnderlineInputBorder(),
                        ),
                        onChanged: (value) {
                          final color = onoteColorFromHex(value.trim());
                          if (color != null) {
                            setState(() => _hsv = HSVColor.fromColor(color));
                            widget.onChanged?.call(_toHex(color));
                          }
                        },
                        onSubmitted: (_) => submit(),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      width: 40,
                      height: 24,
                      decoration: BoxDecoration(
                        color: _color,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: OnoteColors.paper300),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_customOpen)
          TextButton(
            onPressed: () => submit(),
            child: const AppText('Use colour'),
          ),
        if (widget.onAddToToolbar != null)
          TextButton.icon(
            icon: const Icon(Icons.add, size: 18),
            label: const AppText('Add to toolbar'),
            onPressed: () => submit(addToToolbar: true),
          ),
      ],
    );
  }

  void _wheelAt(Offset position, Size size) {
    final delta = position - size.center(Offset.zero);
    final hue = (math.atan2(delta.dy, delta.dx) * 180 / math.pi + 360) % 360;
    final saturation = (delta.distance / (size.shortestSide / 2)).clamp(0.0, 1.0);
    _updateMix(_hsv.withHue(hue).withSaturation(saturation));
  }

  void _updateMix(HSVColor value) {
    setState(() {
      _hsv = value;
      _hex.text = _toHex(_color);
    });
    widget.onChanged?.call(_toHex(_color));
  }
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = size.shortestSide / 2;
    final value = hsv.value;
    canvas.drawCircle(center, radius, Paint()..shader = SweepGradient(
      colors: [
        for (final hue in const [0, 60, 120, 180, 240, 300, 0])
          HSVColor.fromAHSV(1, hue.toDouble(), 1, value).toColor(),
      ],
    ).createShader(rect));
    final gray = HSVColor.fromAHSV(1, 0, 0, value).toColor();
    canvas.drawCircle(center, radius, Paint()..shader = RadialGradient(
      colors: [gray, gray.withValues(alpha: 0)],
    ).createShader(rect));
    final angle = hsv.hue * math.pi / 180;
    final point = center + Offset(math.cos(angle), math.sin(angle)) *
        (radius * hsv.saturation);
    canvas.drawCircle(point, 6, Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3);
    canvas.drawCircle(point, 6, Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_WheelPainter oldDelegate) => oldDelegate.hsv != hsv;
}
