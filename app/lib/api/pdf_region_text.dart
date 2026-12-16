import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:pdfrx/pdfrx.dart';

import '../media/pdf_runtime.dart';
import '../model/models.dart';

typedef PdfTextLine = ({String text, Rect bounds});
typedef PdfRegionText = ({List<PdfTextLine> lines, bool truncated});

/// Read only the original text of one displayed sheet, with canvas positions.
Future<PdfRegionText> readPdfRegion(
    Uint8List bytes, Block block, Rect region) async {
  final doc = await PdfRuntime.open(bytes, 'Openote MCP PDF text');
  try {
    // Same reading as the canvas: a missing page means the first sheet.
    final index = (block.content['page'] as num?)?.toInt() ?? 0;
    if (index < 0 || index >= doc.pages.length) {
      throw const FormatException('PDF sheet unavailable.');
    }
    final page = doc.pages[index];
    final height = block.h ?? block.w * page.height / page.width;
    final canvas = Rect.fromLTWH(block.x, block.y, block.w, height);
    // The canvas draws the sheet BoxFit.contain from the top-left.
    final scale =
        math.min(canvas.width / page.width, canvas.height / page.height);
    final angle = block.rotation * math.pi / 180;
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    final raw = await page.loadText().timeout(const Duration(seconds: 10));
    return pdfTextInRegion(raw, region, (glyph) {
      final upright = glyph.toRect(page: page);
      final rect = Rect.fromLTRB(
          canvas.left + upright.left * scale,
          canvas.top + upright.top * scale,
          canvas.left + upright.right * scale,
          canvas.top + upright.bottom * scale);
      if (block.rotation == 0) return rect;
      Offset rotate(Offset point) {
        final d = point - canvas.center;
        return canvas.center +
            Offset(d.dx * cos - d.dy * sin, d.dx * sin + d.dy * cos);
      }

      final first = rotate(rect.topLeft);
      return [rect.topRight, rect.bottomLeft, rect.bottomRight]
          .map(rotate)
          .fold(
              Rect.fromPoints(first, first),
              (bounds, point) =>
                  bounds.expandToInclude(Rect.fromPoints(point, point)));
    });
  } on TimeoutException {
    return (lines: const <PdfTextLine>[], truncated: false);
  } finally {
    await doc.dispose().timeout(const Duration(seconds: 5), onTimeout: () {});
  }
}

/// Select contiguous spans in PDF reading order, with bounded output.
PdfRegionText pdfTextInRegion(
    PdfPageRawText? raw, Rect region, Rect Function(PdfRect) toCanvas) {
  final lines = <PdfTextLine>[];
  if (raw == null) return (lines: lines, truncated: false);
  final text = StringBuffer();
  Rect? bounds;
  var count = 0;
  void finishLine() {
    final span = text.toString().trim();
    if (span.isNotEmpty && bounds != null) {
      lines.add((text: span, bounds: bounds!));
    }
    text.clear();
    bounds = null;
  }

  // PDFium gives one rectangle per Unicode character, not per UTF-16 unit.
  var i = 0;
  for (final rune in raw.fullText.runes) {
    if (i == raw.charRects.length) break;
    final char = String.fromCharCode(rune);
    final glyph = raw.charRects[i++];
    final rect = glyph.isEmpty ? null : toCanvas(glyph);
    if (char == '\r' ||
        char == '\n' ||
        (rect != null && !region.contains(rect.center))) {
      finishLine();
      continue;
    }
    if (rect == null && (bounds == null || char.trim().isNotEmpty)) continue;
    if (lines.length >= 100 || count >= 4000) {
      finishLine();
      return (lines: lines, truncated: true);
    }
    text.write(char);
    count++;
    if (rect != null && char.trim().isNotEmpty) {
      bounds = bounds?.expandToInclude(rect) ?? rect;
    }
  }
  finishLine();
  return (lines: lines, truncated: false);
}
