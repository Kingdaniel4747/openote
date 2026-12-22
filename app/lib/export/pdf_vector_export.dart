/// Vector PDF export (OPEN-7) — text as text, ink as paths.
///
/// **Why this replaces the raster capture.** Students share notes as PDFs; it is
/// the one export a classmate will actually open. The previous exporter
/// screenshotted the canvas at 2×, which meant the result was unsearchable,
/// unselectable, enormous, and blurry when zoomed — three of the four things
/// people do with a shared PDF. It also made "print revision sheets" pointless.
///
/// So every block is emitted as real PDF content:
///
/// - **text** becomes PDF text runs in the bundled Inter face, so Ctrl+F works
///   in any reader and the file is a few hundred KB rather than tens of MB;
/// - **ink** becomes stroked paths, so a diagram stays crisp at any zoom;
/// - **images** are embedded once, at their stored bytes.
///
/// **Pagination is the other half.** An Openote page is one tall canvas — a PDF
/// printout of a 40-slide deck is metres long — so the canvas is sliced into
/// sheets and every block is drawn into whichever sheets it overlaps, with the
/// clip doing the cutting. A block that straddles a boundary appears on both,
/// cut at the fold, which is what a printer does and what the reader expects.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect, Size;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:flutter/material.dart' show Colors, SizedBox, TextStyle;
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:pdf/widgets.dart' as pw;

import '../math/substitute.dart';
import '../canvas/ink_painter.dart' show colorFromHex;
import '../math/latex_compat.dart';
import '../media/pdf_pages.dart';
import '../media/pdf_runtime.dart';
import '../math/graph_plot.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import 'md_common.dart';
import 'pdf_export.dart' show buildPageRasterPdf;
import 'widget_raster.dart';

/// Page px per PDF point.
///
/// The canvas works in a 120 dpi space (the OneNote importer's unit), and PDF
/// points are 72 dpi, so 120/72 keeps an exported page the physical size it
/// claims to be — an A4-width note comes out A4 width.
const double _pxPerPoint = 120.0 / 72.0;

/// Sheet height, in page px, at the page's own width.
///
/// Derived from the page width so the aspect matches whatever the note is set
/// to rather than forcing everything to A4 portrait: a wide "slides" page
/// paginates into wide sheets. √2 is the ISO ratio, which is what makes an A4
/// note print without scaling.
double _sheetHeight(double widthPx) => widthPx * 1.41421356;

/// One output sheet: a vertical band of the page, in page px.
typedef _Sheet = ({double top, double height});

/// Where the page is cut into sheets.
///
/// Imported PDF slides set the cuts: each slide starts a sheet, so a stacked
/// deck never comes out with a slide sliced across two sheets. Without slides
/// the page is cut at the ISO height (or at the paper / single-slide size).
List<_Sheet> _sheetRanges(
    List<Block> blocks, PageProps props, double Function(Block) heightOf) {
  final paper = props.isPaged ? props.paper : null;
  final widthPx = paper?.width ?? props.pageWidth;
  var bottom = 0.0;
  for (final b in blocks) {
    bottom = math.max(bottom, b.y + heightOf(b));
  }
  if (bottom <= 0) bottom = _sheetHeight(widthPx);

  List<_Sheet> slice(double from, double to, double height) => [
        for (var top = from; top < to - .5; top += height)
          (top: top, height: height)
      ];

  if (paper != null) return slice(0, bottom, paper.height).take(500).toList();
  final single = _slideHeight(blocks, widthPx);
  if (single != null) return [(top: 0, height: math.max(bottom, single))];

  // shortcut: a PDF counts as a slide when it is at least half the page wide,
  // so a small PDF dropped into a note does not cut the page around it.
  final slides = [
    for (final b in blocks)
      if (b.type == BlockType.image &&
          b.content['pdf'] is String &&
          b.w >= widthPx / 2)
        b
  ]..sort((a, b) => a.y.compareTo(b.y));
  if (slides.isEmpty) {
    if (props.pdfOnly) return [(top: 0, height: props.pdfPageHeight)];
    return slice(0, bottom, _sheetHeight(widthPx)).take(500).toList();
  }

  // Slides that overlap vertically (side by side) share one sheet.
  final starts = <double>[];
  var slidesBottom = double.negativeInfinity;
  for (final s in slides) {
    if (s.y >= slidesBottom - 1) starts.add(s.y);
    slidesBottom = math.max(slidesBottom, s.y + heightOf(s));
  }
  // Notes written above the first slide keep normal sheets; otherwise the
  // first slide's sheet starts at the top and carries the title band.
  final slideIds = {for (final s in slides) s.id};
  final notesAbove = blocks.any(
      (b) => !slideIds.contains(b.id) && b.y + heightOf(b) <= starts.first);
  final out = <_Sheet>[
    // The last notes sheet stops at the slide instead of printing part of it.
    if (notesAbove)
      for (final s in slice(0, starts.first, _sheetHeight(widthPx)))
        (top: s.top, height: math.min(s.height, starts.first - s.top)),
  ];
  for (var i = 0; i < starts.length; i++) {
    final top = i == 0 && !notesAbove ? 0.0 : starts[i];
    final end = i + 1 < starts.length
        ? starts[i + 1]
        : math.max(bottom, slidesBottom);
    out.add((top: top, height: end - top));
  }
  return out.take(500).toList();
}

/// Export the current page as a vector PDF. Returns the written path.
Future<String?> exportPagePdfVector(AppState app,
    {int perSheet = 1, void Function(int done, int total)? onProgress}) async {
  final pageId = app.pageId;
  if (pageId == null) return null;
  final page = app.nodes.where((n) => n.id == pageId).firstOrNull;
  if (page == null) return null;

  final location = await getSaveLocation(
    suggestedName: '${safeFilename(page.title, fallback: 'page')}.pdf',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PDF', extensions: ['pdf'])
    ],
  );
  if (location == null) return null;

  // If the vector build cannot be produced, still produce a PDF. A picture of
  // the page is worse than real text — unsearchable, unselectable, bigger —
  // but it is a document the user can hand in, and "the export failed" is not.
  // The reasoning is theirs: "if we are able to render it on screen there must
  // be a way to render it in the pdf too."
  Uint8List bytes;
  try {
    bytes = await buildPagePdf(app, pageId,
        title: page.title, perSheet: perSheet, onProgress: onProgress);
  } catch (_) {
    final fallback = await buildPageRasterPdf(app);
    if (fallback == null) rethrow;
    bytes = fallback;
  }
  await File(location.path).writeAsBytes(bytes);
  return location.path;
}

/// Build the PDF bytes for a page.
///
/// Separated from the file-picker half so annotated-slide
/// re-export can reuse it, and so it is testable without a UI.
Future<Uint8List> buildPagePdf(AppState app, String pageId,
    {required String title,
    int perSheet = 1,
    void Function(int done, int total)? onProgress}) async {
  return buildSnapshotPdf(PdfPageSnapshot.capture(app, pageId),
      title: title, perSheet: perSheet, onProgress: onProgress);
}

/// Frozen input: asynchronous exports never borrow another notebook's blobs
/// or a newly selected page. Also used by the read-only learning interface.
class PdfPageSnapshot {
  PdfPageSnapshot._(
      this.pageId,
      this.blocks,
      this.pageProps,
      this._nodes,
      this._blobs,
      this.renderSizes,
      this._heights,
      this._bounds,
      this.region,
      this.fitPdfToCanvas);

  factory PdfPageSnapshot.capture(AppState app, String pageId,
      {PageData? data,
      Iterable<TreeNode>? sourceNodes,
      Uint8List? Function(String)? sourceBlob,
      bool linkedTitles = true,
      bool expandCanvas = false,
      bool fitPdfToCanvas = false,
      Rect? region}) {
    data ??= pageId == app.pageId
        ? PageData(app.blocks, app.pageProps)
        : app.readPage(pageId);
    final blocks =
        (jsonDecode(jsonEncode(data.blocks.map((b) => b.toJson()).toList()))
                as List)
            .map((b) => Block.fromJson((b as Map).cast<String, dynamic>()))
            .toList();
    final nodes = <String, TreeNode>{};
    for (final n in sourceNodes ?? app.nodes) {
      if (n.id == pageId || linkedTitles) {
        nodes[n.id] = TreeNode(
            id: n.id, kind: n.kind, title: n.title, createdAt: n.createdAt);
      }
    }
    final blobs = <String, Uint8List>{};
    void captureBlob(Object? ref) {
      if (ref is! String || blobs.containsKey(ref)) return;
      final bytes = (sourceBlob ?? app.blob)(ref);
      if (bytes != null) blobs[ref] = bytes;
    }

    // Freeze only bytes the renderer actually needs. A PDF preview is enough:
    // do not read a 200 MB deck, or re-read ink already decoded in the blocks,
    // just to show one page to the learning client.
    for (final b in blocks) {
      if (b.type == BlockType.image) {
        captureBlob(b.content['blob']);
        if (!blobs.containsKey(b.content['blob'])) {
          captureBlob(b.content['pdf']);
        }
      }
      if (b.type == BlockType.text && b.content['text'] is String) {
        for (final line in (b.content['text'] as String).split('\n')) {
          final image = _imageLineRe.firstMatch(line);
          if (image != null) captureBlob(image.group(1));
        }
      }
    }
    final props = PageProps.fromJson(data.props.toJson());
    if (expandCanvas && !props.isPaged && !props.pdfOnly) {
      for (final block in blocks) {
        props.pageWidth =
            math.max(props.pageWidth, app.blockVisualBounds(block).right + 24);
      }
    }
    return PdfPageSnapshot._(
        pageId,
        blocks,
        props,
        nodes,
        blobs,
        Map.of(app.renderSizes),
        {for (final b in blocks) b.id: app.estimatedHeight(b)},
        {for (final b in blocks) b.id: app.blockVisualBounds(b)},
        region,
        fitPdfToCanvas);
  }

  final String pageId;
  final List<Block> blocks;
  final PageProps pageProps;
  final Map<String, TreeNode> _nodes;
  final Map<String, Uint8List> _blobs;
  final Map<String, Size> renderSizes;
  final Map<String, double> _heights;
  final Map<String, Rect> _bounds;
  final Rect? region;

  /// Draw PDF sheets like the canvas does (contain, top-left), so positions
  /// read from a rendered region match the page. Exports keep `fill`.
  final bool fitPdfToCanvas;
  Rect get contentBounds {
    var bounds = Rect.fromLTWH(
        0,
        0,
        pageProps.isPaged ? pageProps.paper.width : pageProps.pageWidth,
        pageProps.pdfOnly ? pageProps.pdfPageHeight : 1);
    for (final rect in _bounds.values) {
      bounds = bounds.expandToInclude(rect);
    }
    return bounds;
  }

  TreeNode? node(String id) => _nodes[id];
  Uint8List? blob(String hash) => _blobs[hash];
  double estimatedHeight(Block b) => _heights[b.id] ?? 60;
  Rect blockVisualBounds(Block b) => _bounds[b.id] ?? Rect.zero;
}

/// With [sheetIndex], render only one sheet of a long note, keeping learning
/// requests bounded without moving the user's canvas or selection.
Future<Uint8List> buildSnapshotPdf(PdfPageSnapshot snapshot,
    {required String title,
    int? sheetIndex,
    int perSheet = 1,
    void Function(int done, int total)? onProgress}) async {
  final doc = pw.Document(title: title, creator: 'Openote');
  final theme = await _theme();
  await _addPageSheets(doc, snapshot, snapshot.pageId, theme,
      sheetIndex: sheetIndex, perSheet: perSheet, onProgress: onProgress);
  final bytes = await doc.save();
  onProgress?.call(1, 1);
  return bytes;
}

int snapshotSheetCount(PdfPageSnapshot snapshot) {
  if (snapshot.region != null) return 1;
  return _snapshotSheets(snapshot).length;
}

List<_Sheet> _snapshotSheets(PdfPageSnapshot s) =>
    _sheetRanges(s.blocks, s.pageProps,
        (b) => b.h ?? s.renderSizes[b.id]?.height ?? s.estimatedHeight(b));

/// Append one Openote page to [doc] as one or more sheets.
///
/// Reads the snapshot's own properties so exports of a closed page retain
/// its dimensions instead of borrowing the active page's width.
Future<void> _addPageSheets(
    pw.Document doc, PdfPageSnapshot app, String pageId, pw.ThemeData? theme,
    {int? sheetIndex,
    int perSheet = 1,
    void Function(int done, int total)? onProgress}) async {
  final blocks = app.blocks;
  final props = app.pageProps;

  // The page's own width wins over the content's, so a note narrower than its
  // page still exports at the page size the user set. A PAGED page uses its
  // real paper, not `pageWidth` (the canvas-mode surface width).
  final widthPx = props.isPaged ? props.paper.width : props.pageWidth;
  // Sheet cuts: paper size, one slide per sheet, or ISO height (_sheetRanges).
  final region = app.region;
  final ranges = region != null
      ? <_Sheet>[(top: region.top, height: region.height)]
      : _snapshotSheets(app);
  final sheets = ranges.length;
  if (sheetIndex != null && (sheetIndex < 0 || sheetIndex >= sheets)) {
    throw RangeError('Sheet outside page (0..${sheets - 1})');
  }
  PdfPageFormat formatOf(_Sheet s) => PdfPageFormat(
      (region?.width ?? widthPx) / _pxPerPoint, s.height / _pxPerPoint);

  final renderingBlocks = region != null
      ? blocks.where((b) => app.blockVisualBounds(b).overlaps(region)).toList()
      : sheetIndex == null
          ? blocks
          : blocks
              .where((b) => _overlaps(app, b, ranges[sheetIndex].top,
                  ranges[sheetIndex].top + ranges[sheetIndex].height))
              .toList();
  // Equations are painted BEFORE the document is laid out: rasterising a
  // widget is asynchronous and the sheet builder below is not. One image per
  // math block, keyed by block id. PDF slides join the same map for the same
  // reason — an on-demand slide (storage wave 1c) has no stored pixels until
  // something renders them, and the sheet builder cannot await.
  final totalSteps = renderingBlocks.length + sheets + 2;
  var completedSteps = 0;
  onProgress?.call(completedSteps, totalSteps);
  final maths = await _renderMaths(renderingBlocks);
  onProgress?.call(++completedSteps, totalSteps);
  for (final b in renderingBlocks) {
    try {
      final pdf = b.content['pdf'];
      if (b.type != BlockType.image || pdf is! String) continue;
      final preview = b.content['blob'];
      if (preview is String) {
        final bytes = app.blob(preview);
        if (bytes != null) {
          maths[b.id] = bytes;
          continue;
        }
      }
      final bytes = app.blob(pdf);
      if (bytes == null) continue;
      final source = await PdfRuntime.open(bytes, pdf);
      try {
        final index = (b.content['page'] as num?)?.toInt() ?? 0;
        if (index >= 0 && index < source.pages.length) {
          final png = await renderPdfPageToPng(source.pages[index]);
          if (png != null) maths[b.id] = png.png;
        }
      } finally {
        await source.dispose();
      }
    } finally {
      onProgress?.call(++completedSteps, totalSteps);
    }
  }

  // Built first and laid out after, so several sheets can share one paper.
  final built = <({PdfPageFormat format, pw.Widget body})>[];
  for (var sheet = 0; sheet < sheets; sheet++) {
    onProgress?.call(++completedSteps, totalSteps);
    if (sheetIndex != null && sheet != sheetIndex) continue;
    final top = ranges[sheet].top;
    final bottom = top + ranges[sheet].height;
    // Only what this sheet shows. A block straddling the fold is drawn on both
    // sheets and clipped by the page edge, which is how a printout works.
    final visible = [
      for (final b in renderingBlocks)
        if (_overlaps(app, b, top, bottom)) b
    ]..sort((a, b) {
        // Match the canvas: annotation ink stays above images, PDFs and tables.
        final inkOrder = (a.type == BlockType.ink ? 1 : 0) -
            (b.type == BlockType.ink ? 1 : 0);
        return inkOrder != 0 ? inkOrder : a.z.compareTo(b.z);
      });
    if (visible.isEmpty && sheet > 0 && sheetIndex == null) continue;

    built.add((
      format: formatOf(ranges[sheet]),
      body: pw.Stack(
        children: [
          // The title band, on the first sheet only — the same place and the
          // same shape the canvas draws it (page_title_view.dart). The exporter
          // iterates `blocks`, and the title is not a block: it lives on the
          // TreeNode. So a PDF of a note came out with no indication of which
          // note it was, which is most of what you need from a page you have
          // shared or handed in.
          if (sheet == 0 &&
              top == 0 &&
              (region?.left ?? 0) == 0 &&
              !props.pdfOnly)
            ..._titleBand(app, pageId, widthPx),
          for (final b in visible)
            if (_blockWidget(app, b, top, maths, originX: region?.left ?? 0)
                case final w?)
              w,
        ],
      ),
    ));
  }

  if (perSheet <= 1) {
    for (final s in built) {
      doc.addPage(pw.Page(
          pageFormat: s.format,
          theme: theme,
          margin: pw.EdgeInsets.zero,
          build: (_) => s.body));
    }
    return;
  }

  // Handout: 2 per sheet stacked on portrait A4, 4 per sheet 2x2 on landscape.
  final columns = perSheet >= 4 ? 2 : 1;
  final rows = perSheet >= 4 ? 2 : perSheet;
  final paper = columns > 1 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
  const gap = 12.0;
  pw.Widget cell(({PdfPageFormat format, pw.Widget body}) s) => pw.Center(
        child: pw.FittedBox(
          child: pw.Container(
            width: s.format.width,
            height: s.format.height,
            decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400, width: .5)),
            child: pw.ClipRect(child: s.body),
          ),
        ),
      );
  for (var i = 0; i < built.length; i += columns * rows) {
    final group = built.skip(i).take(columns * rows).toList();
    doc.addPage(pw.Page(
      pageFormat: paper,
      theme: theme,
      margin: const pw.EdgeInsets.all(24),
      build: (_) => pw.Column(children: [
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) pw.SizedBox(height: gap),
          pw.Expanded(
            child: pw.Row(children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) pw.SizedBox(width: gap),
                pw.Expanded(
                  child: r * columns + c < group.length
                      ? cell(group[r * columns + c])
                      : pw.SizedBox(),
                ),
              ],
            ]),
          ),
        ],
      ]),
    ));
  }
}

/// The height of the slide this page IS, or null if it isn't one.
///
/// "Is a slide" means exactly one locked background image, at the top, filling
/// the page width — which is what `pdf_import` writes for one-page-per-slide.
/// Anything else (a note that happens to contain a picture) is a normal page.
/// What a text block decomposes into, in order: `text`, `image` or `card`.
///
/// Exposed because the thing worth testing — that an in-flow picture becomes a
/// PICTURE rather than being deleted — is not observable in the finished file.
/// Once a TTF is embedded the content stream carries glyph indices, not words,
/// which is why no test in here has ever searched the output for note text.
@visibleForTesting
List<String> debugFlowKinds(AppState app, Block b) {
  final text = b.content['text'] as String? ?? '';
  final out = <String>[];
  var pendingText = false;
  for (final line in text.split('\n')) {
    final img = _imageLineRe.firstMatch(line);
    if (img != null && app.blob(img.group(1)!) != null) {
      if (pendingText) {
        out.add('text');
        pendingText = false;
      }
      out.add('image');
      continue;
    }
    if (_cardLineRe.hasMatch(line)) {
      if (pendingText) {
        out.add('text');
        pendingText = false;
      }
      out.add('card');
      continue;
    }
    pendingText = true;
  }
  if (pendingText) out.add('text');
  return out;
}

/// The sheet size the exporter would use for a page, in POINTS.
///
/// Exposed because the defect it guards — "the exported pdf page size doesnt
/// even match the actual page size" — is invisible in the byte stream and
/// trivially checkable here.
@visibleForTesting
PdfPageFormat debugPageFormat(AppState app, String pageId) {
  final data = app.pageId == pageId ? null : app.readPage(pageId);
  final props = data?.props ?? app.pageProps;
  final blocks = data?.blocks ?? app.blocks;
  final widthPx = props.isPaged ? props.paper.width : props.pageWidth;
  final first = _sheetRanges(blocks, props,
          (b) => b.h ?? app.renderSizes[b.id]?.height ?? app.estimatedHeight(b))
      .first;
  return PdfPageFormat(widthPx / _pxPerPoint, first.height / _pxPerPoint);
}

@visibleForTesting
double? slideHeightOf(List<Block> blocks, double widthPx) =>
    _slideHeight(blocks, widthPx);

double? _slideHeight(List<Block> blocks, double widthPx) {
  Block? found;
  for (final b in blocks) {
    if (b.type != BlockType.image) continue;
    if (b.content['background'] != true || b.content['locked'] != true) {
      continue;
    }
    if (found != null) return null; // two backgrounds: not a slide page
    found = b;
  }
  final h = found?.h;
  if (found == null || h == null) return null;
  if (found.y > 1) return null;
  if ((found.w - widthPx).abs() > 2) return null;
  return found.y + h;
}

bool _overlaps(PdfPageSnapshot app, Block b, double top, double bottom) {
  final bounds = app.blockVisualBounds(b);
  return bounds.top < bottom && bounds.bottom > top;
}

/// One block, positioned for the sheet starting at [sheetTop].
///
/// Returns null for a block this exporter has nothing useful to say about, so
/// an unknown future block type is skipped rather than drawn as a placeholder.
pw.Widget? _blockWidget(
    PdfPageSnapshot app, Block b, double sheetTop, Map<String, Uint8List> maths,
    {double originX = 0}) {
  final h = b.h ?? app.renderSizes[b.id]?.height ?? app.estimatedHeight(b);
  final left = (b.x - originX) / _pxPerPoint;
  final top = (b.y - sheetTop) / _pxPerPoint;
  final w = b.w / _pxPerPoint;

  final child = switch (b.type) {
    BlockType.ink => _inkWidget(b, h),
    BlockType.image => _imageWidget(app, b, h, prerendered: maths[b.id]),
    BlockType.math => _mathWidget(b, maths[b.id]),
    BlockType.text || BlockType.code => _textWidget(app, b, maths),
    BlockType.table => _tableWidget(b),
    BlockType.embed => _embedWidget(app, b, h),
    BlockType.graph => _graphWidget(b, h),
    BlockType.substitute => _substituteWidget(b),
    _ => null,
  };
  if (child == null) return null;
  return pw.Positioned(
    left: left,
    top: top,
    child: b.type == BlockType.image && b.rotation != 0
        ? pw.Transform.rotate(
            angle: -b.rotation * math.pi / 180,
            child: pw.SizedBox(width: w, height: h / _pxPerPoint, child: child),
          )
        : pw.SizedBox(width: w, child: child),
  );
}

/// A page window (live embed). Print cannot be live, and v1 keeps no
/// snapshot to inline (EMBED-8's fallback), so the export draws the frame
/// with its attribution rather than pretending the content was here.
pw.Widget _embedWidget(PdfPageSnapshot app, Block b, double h) {
  final ref = (b.content['ref'] as Map?)?.cast<String, dynamic>();
  final title = (app.node(ref?['pageId'] as String? ?? '')?.title ?? '').trim();
  return pw.Container(
    height: h / _pxPerPoint,
    padding: const pw.EdgeInsets.all(4),
    decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey400, width: .5)),
    child: pw.Text(
      'Window onto: ${title.isEmpty ? 'another page' : title}',
      style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600),
    ),
  );
}

/// The page's name and when it was made, drawn where the canvas draws them.
///
/// Positions come from the same constants the screen uses
/// (`AppState.pageLeftMargin`, `titleBandHeight`), so the exported band lines
/// up with the content beneath it rather than being a header invented here.
List<pw.Widget> _titleBand(PdfPageSnapshot app, String pageId, double widthPx) {
  final node = app.node(pageId);
  final title = (node?.title ?? '').trim();
  if (title.isEmpty) return const [];
  const left = AppState.pageLeftMargin;
  return [
    pw.Positioned(
      left: left / _pxPerPoint,
      top: 20 / _pxPerPoint,
      child: pw.SizedBox(
        width: (widthPx - left * 2) / _pxPerPoint,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(title,
                style: pw.TextStyle(
                    fontSize: 26 / _pxPerPoint,
                    fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6 / _pxPerPoint),
            pw.Text(_dateLine(node?.createdAt ?? 0),
                style: const pw.TextStyle(
                    fontSize: 12 * 72 / 120, color: PdfColors.grey600)),
          ],
        ),
      ),
    ),
  ];
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Kept textually in step with `PageTitleView._dateLine` — the exported page
/// saying a different date to the screen would be its own small betrayal.
String _dateLine(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final ap = d.hour < 12 ? 'AM' : 'PM';
  final mm = d.minute.toString().padLeft(2, '0');
  return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year}'
      '    $h:$mm $ap';
}

/// Text as real text — the whole point of this exporter.
///
/// Markdown markers are stripped rather than styled. Faithful inline styling
/// would mean re-implementing the renderer against the `pdf` package's very
/// different text model; the thing that matters for a shared or printed note is
/// that the words are *there*, selectable and searchable, at roughly the right
/// size. Headings keep their weight because that carries the structure.
pw.Widget? _textWidget(PdfPageSnapshot app, Block b,
    [Map<String, Uint8List> maths = const {}]) {
  // A text block is a container of MIXED content (Data Model §5.1): pictures
  // and flashcards live on their own lines inside the prose. The exporter used
  // to delete both — `_stripInline` threw away every `![](sha256:…)` on the
  // grounds that "the image itself is a separate block", which was true before
  // in-flow images existed and has been false since. So a picture you put in
  // the middle of your notes simply was not in the PDF.
  if (b.type == BlockType.text) {
    final mixed = _mixedFlow(app, b, maths);
    if (mixed != null) return mixed;
  }
  return _plainTextWidget(b, maths: maths);
}

/// A block whose text carries in-flow pictures or cards, as a column of real
/// widgets. Null when it is ordinary prose, which is the overwhelming majority
/// and keeps the simple path simple.
pw.Widget? _mixedFlow(PdfPageSnapshot app, Block b,
    [Map<String, Uint8List> maths = const {}]) {
  final text = b.content['text'] as String? ?? '';
  if (!text.contains('![') && !text.contains('?[')) return null;
  final lines = text.split('\n');
  final children = <pw.Widget>[];
  final run = <String>[];

  void flushRun() {
    if (run.isEmpty) return;
    final w = _plainTextWidget(b, override: run.join('\n'), maths: maths);
    if (w != null) children.add(w);
    run.clear();
  }

  for (final line in lines) {
    final img = _imageLineRe.firstMatch(line);
    if (img != null) {
      final bytes = app.blob(img.group(1)!);
      if (bytes != null) {
        flushRun();
        // The stored ` =WxH` is in page px, like everything else here.
        final wPx = double.tryParse(img.group(2) ?? '');
        final hPx = double.tryParse(img.group(3) ?? '');
        try {
          // A picture with no ` =WxH` has no size in POINTS, and leaving it
          // null lets the encoder read its intrinsic PIXEL dimensions as
          // points — a 600px screenshot drawn 8 inches wide. Falling back to
          // the block's own width is what the screen does too.
          final wPt = (wPx ?? b.w) / _pxPerPoint;
          children.add(pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 2),
            child: pw.Image(pw.MemoryImage(bytes),
                width: wPt,
                height: hPx == null ? null : hPx / _pxPerPoint,
                fit: pw.BoxFit.contain,
                alignment: pw.Alignment.centerLeft),
          ));
        } catch (_) {
          // An image the encoder cannot read must not take the words with it.
        }
        continue;
      }
      // No bytes: fall through and let the reference print as text, so the
      // reader can see something is missing rather than nothing at all.
    }
    final card = _cardLineRe.firstMatch(line);
    if (card != null) {
      flushRun();
      children.add(_cardWidget(card.group(1) ?? '', card.group(2) ?? ''));
      continue;
    }
    run.add(line);
  }
  flushRun();
  if (children.isEmpty) return null;
  return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start, children: children);
}

/// Kept textually in step with the renderers' own patterns
/// (`md_render._reImage`, `live_markdown_controller._imageLineRe`).
final _imageLineRe =
    RegExp(r'^\s*!\[[^\]]*\]\(([^)\s]+)(?:\s+=(\d+)x(\d+))?\)\s*$');
final _cardLineRe = RegExp(r'^\s*\?\[([^\]]*)\]\(([^)]*)\)\s*$');

/// Paint every equation on the page, once, off screen.
///
/// Returns only what succeeded — a block missing from the map falls back to
/// printing its source, which is what the exporter did for everything before.
Future<Map<String, Uint8List>> _renderMaths(List<Block> blocks) async {
  final out = <String, Uint8List>{};
  final tried = <String>{};
  for (final b in blocks) {
    if (b.type == BlockType.text) {
      // **Inline maths inside prose** (task #78). `_stripInline` had no `$…$`
      // case, so an equation written into a sentence printed as its raw LaTeX
      // — backslashes and braces in the middle of the words — while only a
      // standalone maths BLOCK was ever typeset. That is why the owner's
      // re-import came out of the PDF full of backslashes, and it stopped
      // being cosmetic the moment the importer started leaving equations
      // where OneNote put them: inline is now the common case, not the rare
      // one.
      for (final line in (b.content['text'] as String? ?? '').split('\n')) {
        if (!line.contains(r'$')) continue;
        for (final run in splitInlineMaths(line)) {
          if (!run.isMaths) continue;
          // Keyed by the LaTeX, not by block id: one page repeating `$\Z$`
          // forty times paints it once. The prefix keeps the key space clear
          // of the block ids this same map carries.
          final key = inlineMathKey(run.text);
          if (!tried.add(key)) continue;
          final png = await _rasteriseTex(run.text, inline: true);
          if (png != null) out[key] = png;
        }
      }
      continue;
    }
    if (b.type != BlockType.math) continue;
    final tex = (b.content['latex'] as String? ?? '').trim();
    if (tex.isEmpty) continue;
    final png = await _rasteriseTex(tex, inline: false);
    if (png != null) out[b.id] = png;
  }
  return out;
}

/// The map key an inline equation's picture is filed under.
@visibleForTesting
String inlineMathKey(String tex) => 'inline-math:$tex';

/// Paint one equation off screen, at [_mathRasterEm] logical pixels per em.
///
/// **Display style, inline or not** — because that is what the screen does
/// now. It used to be TeX's *text* style here, matching both `OnoteMath` and
/// OneNote's own export (whose inline fractions sit at 0.727 of the prose
/// size). The owner overruled that on screen — *"i want it to still be full
/// size even when inlined with text"* — and a printout smaller than the app
/// draws is the same complaint in a different medium. [inline] still says
/// which kind of equation this is, for the caller's layout.
Future<Uint8List?> _rasteriseTex(String tex, {required bool inline}) =>
    // 3x, so the equation is still crisp when the reader zooms in — the whole
    // complaint about the OLD raster exporter was that its output went to mush.
    rasteriseOffscreen(
      // Same rewrite the on-screen renderer applies (math/latex_compat.dart).
      // Without it an `\begin{align}` equation drew on the page and printed as
      // backslashes in the PDF — the export would have been half the fix.
      Math.tex(renderableLatex(tex),
          mathStyle: MathStyle.display,
          textStyle:
              const TextStyle(fontSize: _mathRasterEm, color: Colors.black),
          onErrorFallback: (_) => const SizedBox.shrink()),
      pixelRatio: _mathPixelRatio,
    );

/// Font size, in logical pixels, every equation is painted at before being
/// scaled to the size of the text it belongs to.
const double _mathRasterEm = 24.0;
const double _mathPixelRatio = 3.0;

/// A text line, cut into the words and the equations it is made of.
///
/// A `\$` is **not** a delimiter: without that, one stray dollar sign ("costs
/// \$5 and \$6 more") swallows the rest of the sentence into an equation that
/// then prints as garbage. Note this is stricter than the app's own inline
/// grammar (`md_syntax.dart`'s `mdInlineRe`, which has no escape at all) —
/// reported upward rather than changed here, because that pattern is shared
/// with the live editor.
///
/// Exposed because the finished PDF cannot be asked what it split: text is
/// written as glyph indices into an embedded font subset.
@visibleForTesting
List<({String text, bool isMaths})> splitInlineMaths(String line) {
  final out = <({String text, bool isMaths})>[];
  final buf = StringBuffer();
  void flush() {
    if (buf.isEmpty) return;
    out.add((text: buf.toString(), isMaths: false));
    buf.clear();
  }

  var i = 0;
  while (i < line.length) {
    if (line[i] == r'\' && i + 1 < line.length && line[i + 1] == r'$') {
      buf.write(r'\$');
      i += 2;
      continue;
    }
    if (line[i] == r'$') {
      final close = _unescapedDollar(line, i + 1);
      // `close > i + 1` rejects an empty `$$`, exactly as the screen's
      // `\$([^$\n]+?)\$` does — an empty equation is two dollar signs the
      // writer typed, not maths.
      if (close > i + 1) {
        flush();
        out.add((text: line.substring(i + 1, close), isMaths: true));
        i = close + 1;
        continue;
      }
    }
    buf.write(line[i]);
    i++;
  }
  flush();
  return out;
}

int _unescapedDollar(String s, int from) {
  for (var i = from; i < s.length; i++) {
    if (s[i] == r'\') {
      i++;
      continue;
    }
    if (s[i] == r'$') return i;
  }
  return -1;
}

/// A PNG's pixel dimensions, straight out of its IHDR.
///
/// The exporter has to know how big the picture is to scale it to the size of
/// the words around it, and decoding the image to ask would mean holding every
/// equation on the page in memory as raw pixels.
({int w, int h})? _pngSize(Uint8List png) {
  if (png.length < 24) return null;
  final b = ByteData.sublistView(png);
  final w = b.getUint32(16);
  final h = b.getUint32(20);
  if (w == 0 || h == 0) return null;
  return (w: w, h: h);
}

/// One equation, as an inline span sized and seated for text of [sizePt].
///
/// **Where it sits.** A `pw.WidgetSpan` with `baseline: 0` puts the picture's
/// BOTTOM on the text baseline, which would hang every fraction off the line.
/// The equation is dropped so its vertical centre lands on the TeX maths axis
/// — 0.25 em above the baseline — which is measured, not chosen: in OneNote's
/// own PDF export of "Finite and Infinite Countable Sets" the inline
/// `f(n) = ⟨cases⟩` is centred on y=404.15 against a prose baseline of
/// y=407.69 at 10.82 pt, i.e. 0.327 em above it. Verified in our own output:
/// the same sentence exports with the picture spanning y 133.14…155.39 beside
/// prose on baseline 146.51 at 9 pt — centred 0.249 em above the line, and
/// starting at x=192.69 where the words end at x=190.15.
///
/// The residual: `rasteriseOffscreen` hands back pixels, not the equation's
/// own baseline, so a SHORT expression with no descender (`$x^2$`) is seated
/// by the same axis rule and lands ~0.12 em low — measured 180.62 against a
/// baseline of 179.50. Fixing that properly means the rasteriser reporting
/// where it put the baseline, which is a change to `widget_raster.dart`.
pw.InlineSpan? _inlineMathSpan(Uint8List? png, double sizePt) {
  if (png == null) return null;
  final size = _pngSize(png);
  if (size == null) return null;
  try {
    final scale = sizePt / _mathRasterEm / _mathPixelRatio;
    final w = size.w * scale;
    final h = size.h * scale;
    return pw.WidgetSpan(
      baseline: -(h / 2 - 0.25 * sizePt),
      child: pw.Image(pw.MemoryImage(png), width: w, height: h),
    );
  } catch (_) {
    // An image the encoder cannot read must not take the sentence with it.
    return null;
  }
}

/// An equation as the picture the app draws, or as its source when that could
/// not be painted.
///
/// A picture, and deliberately: "its fine to rasterise it into an image, it
/// does not need to remain selectable". Nothing else in this exporter is
/// rasterised, and the file stays searchable everywhere else — an equation is
/// the one thing nobody Ctrl+Fs for.
pw.Widget? _mathWidget(Block b, Uint8List? png) {
  if (png == null) return _plainTextWidget(b);
  try {
    return pw.Image(pw.MemoryImage(png),
        fit: pw.BoxFit.contain, alignment: pw.Alignment.centerLeft);
  } catch (_) {
    return _plainTextWidget(b);
  }
}

/// A flashcard, printed as both sides. On paper there is nothing to flip, and
/// a question with its answer withheld is not something anyone can revise from.
pw.Widget _cardWidget(String front, String back) => pw.Container(
      margin: const pw.EdgeInsets.symmetric(vertical: 3),
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey400, width: 0.7),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(_stripInline(front),
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 2),
          pw.Text(_stripInline(back), style: const pw.TextStyle(fontSize: 9)),
        ],
      ),
    );

pw.Widget? _plainTextWidget(Block b,
    {String? override, Map<String, Uint8List> maths = const {}}) {
  // `source`, not `code`. Nothing in the app has ever written `content['code']`
  // — the code editor reads and writes `source` (code_block_view.dart), as do
  // the Markdown and open-folder exporters — so this key missed, `raw` came
  // back null, and every code block was dropped from the PDF in silence. The
  // same wrong key in `debugPlainText` below is why no test caught it: the
  // oracle repeated the defect.
  //
  // `linearSource` is preferred over `latex` for maths because it is what the
  // user actually typed and reads as an equation; `latex` is the machine form,
  // full of backslashes and braces. Neither is SYMBOLS — see the note on
  // _blockWidget.
  final raw = override ??
      (b.content['text'] ??
          b.content['source'] ??
          b.content['linearSource'] ??
          b.content['latex']) as String?;
  if (raw == null || raw.trim().isEmpty) return null;
  final sizePx = (b.content['fontSize'] as num?)?.toDouble() ?? 15.0;
  final size = sizePx / _pxPerPoint;
  // Code keeps a monospaced face — alignment IS the content in a code block.
  final mono = b.type == BlockType.code ? (_mono ?? pw.Font.courier()) : null;

  final spans = <pw.InlineSpan>[];
  for (final line in raw.split('\n')) {
    // Headings are the one piece of Markdown structure worth keeping: it is
    // what makes a printed note skimmable.
    final heading = RegExp(r'^(#{1,3})\s+(.*)$').firstMatch(line);
    final body = heading != null ? heading.group(2)! : line;
    final lineSize =
        heading != null ? size * (1.6 - 0.2 * heading.group(1)!.length) : size;
    final style = pw.TextStyle(
      fontSize: lineSize,
      fontWeight: heading != null ? pw.FontWeight.bold : pw.FontWeight.normal,
      font: mono,
      lineSpacing: size * 0.25,
    );
    // The line is cut on `$…$` FIRST and the words stripped afterwards, one
    // piece at a time. The other order runs `_stripInline` over the LaTeX,
    // where `$a*b*c$` loses its asterisks to the italic rule and the equation
    // silently changes meaning on the way to the printer.
    //
    // Never in a CODE block: `$HOME`, `${x}` and `$(cmd)` are code, and a
    // shell script is not a place to go looking for equations. (Nothing
    // rasterises a code block's maths either — `_renderMaths` only scans text
    // blocks — so this is belt as well as braces.)
    final runs = b.type == BlockType.code
        ? [(text: body, isMaths: false)]
        : splitInlineMaths(body);
    for (final run in runs) {
      if (run.isMaths) {
        final span = _inlineMathSpan(maths[inlineMathKey(run.text)], lineSize);
        if (span != null) {
          spans.add(span);
          continue;
        }
        // Nothing painted: print the source, delimiters and all. That is what
        // a maths BLOCK does when its raster fails, and the equation the
        // student wrote is worth more on the page as backslashes than gone.
        spans.add(pw.TextSpan(text: '\$${run.text}\$', style: style));
        continue;
      }
      final text = _stripInline(run.text);
      if (text.isEmpty) continue;
      spans.add(pw.TextSpan(text: text, style: style));
    }
    // The newline is its own span, as it was when the whole line was one:
    // a blank line between paragraphs is content, and must still take a line.
    spans.add(pw.TextSpan(text: '\n', style: style));
  }
  return pw.RichText(text: pw.TextSpan(children: spans));
}

/// The plain text this exporter will draw for [b].
///
/// Exposed because the PDF itself cannot be checked for it: text is written as
/// hex glyph indices into an embedded Inter subset (with a `/ToUnicode` CMap, so
/// readers search and copy it correctly), which means a byte search for a word
/// finds nothing however right the export is. This is the same string the
/// exporter emits, so pinning it here pins what lands on the page.
@visibleForTesting
String debugPlainText(Block b) {
  final raw =
      // The same wrong key the real path had — see `_textWidget`. Keeping the
      // oracle in step with the exporter is the whole reason it exists.
      (b.content['text'] ??
          b.content['source'] ??
          b.content['linearSource'] ??
          b.content['latex']) as String?;
  if (raw == null) return '';
  return [
    for (final line in raw.split('\n'))
      RegExp(r'^(#{1,3})\s+(.*)$').firstMatch(line)?.group(2) ??
          _plainRuns(line)
  ].join('\n');
}

/// One line, as the exporter's TEXT would read it — equations left as their
/// `$…$` source, which is exactly what the drawing path falls back to when an
/// equation cannot be painted. Split first, strip second, for the reason given
/// in `_plainTextWidget`: stripping the whole line first eats an asterisk out
/// of `$a*b*c$`.
String _plainRuns(String line) => [
      for (final run in splitInlineMaths(line))
        run.isMaths ? '\$${run.text}\$' : _stripInline(run.text)
    ].join();

/// Drop the inline markers, keeping the words.
String _stripInline(String s) {
  var out = s;
  for (final re in [
    RegExp(r'\*\*(.+?)\*\*'),
    RegExp(r'(?<!\*)\*(?!\*)(.+?)(?<!\*)\*(?!\*)'),
    RegExp(r'\+\+(.+?)\+\+'),
    RegExp(r'~~(.+?)~~'),
    RegExp(r'==(.+?)=='),
    RegExp(r'`(.+?)`'),
    RegExp(r'\{\{[#=][0-9A-Fa-f]{6,8} (.+?)\}\}'),
    RegExp(r'\[\[([^\]|]+)(?:\|[^\]]+)?\]\]'),
  ]) {
    out = out.replaceAllMapped(re, (m) => m.group(1) ?? '');
  }
  // An in-flow image reference has no textual meaning; the image itself is a
  // separate block, so leaving the raw `![](sha256:…)` would just be noise.
  out = out.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
  return out;
}

pw.Widget? _tableWidget(Block b) {
  final rows = (b.content['cells'] as List?) ?? const [];
  if (rows.isEmpty) return null;
  final scale = (b.content['tableScale'] as num?)?.toDouble() ?? 1;
  return pw.Table(
    border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey600),
    children: [
      for (final r in rows)
        pw.TableRow(children: [
          for (final c in (r as List? ?? const []))
            pw.Padding(
              padding: pw.EdgeInsets.all(3 * scale),
              child: pw.Text(_stripInline(c?.toString() ?? ''),
                  style: pw.TextStyle(fontSize: 8 * scale)),
            ),
        ]),
    ],
  );
}

pw.Widget? _imageWidget(PdfPageSnapshot app, Block b, double h,
    {Uint8List? prerendered}) {
  final wPt = b.w / _pxPerPoint;
  final hPt = h / _pxPerPoint;

  // The picture, if it can be drawn at all. A missing blob or an image the PDF
  // encoder can't read (an odd PNG variant) must not take the whole export
  // down — and, since the text layer below is independent of it, must not take
  // the slide's *words* with it either. Losing the picture is bad; losing the
  // picture and silently losing everything written on it is worse.
  //
  // [prerendered] is an on-demand PDF slide's pixels, painted in the async
  // pass above; a stored image still reads its own blob here.
  pw.Widget? image;
  final ref = b.content['blob'] as String?;
  final bytes = prerendered ?? (ref == null ? null : app.blob(ref));
  if (bytes != null) {
    try {
      final contain = app.fitPdfToCanvas && b.content['pdf'] is String;
      image = pw.Image(pw.MemoryImage(bytes),
          width: wPt,
          height: hPt,
          fit: contain ? pw.BoxFit.contain : pw.BoxFit.fill,
          alignment: contain ? pw.Alignment.topLeft : pw.Alignment.center);
    } catch (_) {
      image = null;
    }
  }

  // An imported slide carries the text pdfium pulled out of it. Emitting it
  // closes the loop the importer opened: "the slide's text stays searchable"
  // was true inside Openote and stopped being true the moment the annotated
  // deck was exported to hand in — the picture went out, the words did not.
  final source = b.content['sourceText'];
  final searchable = source is String && source.trim().isNotEmpty
      ? _searchableLayer(source, wPt, hPt)
      : null;

  if (image == null) return searchable;
  if (searchable == null) return image;
  return pw.Stack(children: [image, searchable]);
}

/// The slide's text, present to a reader but not to the eye.
///
/// Rendering mode 3 is the PDF standard's own "neither fill nor stroke" — the
/// technique every OCR layer uses. The glyphs are real text operators in the
/// content stream, so Ctrl+F, copy-paste and any indexer see them; nothing is
/// painted, so the slide looks exactly as it did.
///
/// **What this layer is not:** per-word positioned. pdfium hands us the page's
/// text in reading order, not a box per word, so selecting part of the slide
/// gives you the whole slide's text rather than the phrase under the cursor.
/// Searching — which is what the feature promised — works either way, and
/// per-word geometry is a much larger piece of pdfium plumbing.
pw.Widget _searchableLayer(String text, double wPt, double hPt) => pw.SizedBox(
      width: wPt,
      height: hPt,
      child: pw.ClipRect(
        child: pw.Text(
          text,
          style: pw.TextStyle(
            fontSize: _invisibleFontSize(wPt, hPt, text.length),
            renderingMode: PdfTextRenderingMode.invisible,
          ),
        ),
      ),
    );

/// A size at which [chars] characters fit inside [wPt]×[hPt].
///
/// Sized to fit rather than fixed, because the layer is clipped to the slide
/// and a font too large for a text-heavy slide would push the tail outside the
/// box — losing exactly the words a search was most likely to be for. Assumes
/// an average glyph around half the point size wide and lines at 1.2×, which is
/// close enough for a bound that only has to avoid overflow.
@visibleForTesting
double invisibleFontSize(double wPt, double hPt, int chars) =>
    _invisibleFontSize(wPt, hPt, chars);

double _invisibleFontSize(double wPt, double hPt, int chars) {
  if (chars <= 0) return 6;
  // capacity(s) ≈ (w / 0.5s) * (h / 1.2s) = w*h / 0.6s²  ⇒  s = √(w*h/0.6n)
  final s = math.sqrt((wPt * hPt) / (0.6 * chars));
  return s.clamp(0.5, 8.0);
}

/// Ink as stroked PDF paths.
///
/// A polyline through the sample points, stroked with a round join and cap,
/// rather than the tessellated variable-width outline the screen uses.
/// Reproducing perfect-freehand's outline as a filled path would be closer to
/// the screen, but it multiplies the point count by ~4 and a 65 000-stroke
/// notebook is already the biggest thing in the file — and at print resolution
/// the difference is a fraction of a millimetre of nib shape.
/// A graph, drawn as REAL PATHS rather than a picture of one.
///
/// The same route ink takes, for the same reason: a curve is a polyline, and a
/// vector PDF that rasterised it would print a blurry graph on a page where
/// everything else is sharp. It also means a printed graph is the same curve
/// the screen drew, sampled at print resolution.
///
/// This case existing at all is the point: five switches in this codebase skip
/// an unhandled block type in silence, and the last type added was left out of
/// three of them for a whole release — a graph would simply have been absent
/// from every PDF and every printout, with nothing to say so.
pw.Widget? _graphWidget(Block b, double h) {
  final latex = b.content['latex'] as String? ?? '';
  final source = graphSourceFromLatex(latex);
  if (!source.isOk) return null;
  // The same window the screen opens at, for a graph nobody has moved.
  final view = b.content['view'] == null
      ? initialViewFor(latex)
      : GraphView.fromJson(b.content['view']);
  final wpt = b.w / _pxPerPoint;
  final hpt = h / _pxPerPoint;
  // Print resolution, not screen: a curve is cheap and the page is not
  // redrawn per frame.
  final plot = source.verticalAt != null
      ? Plot(pieces: const [], view: view)
      : plotFunction(source.fn!, view,
          samples: (b.w * 2).clamp(2, 4000).round(),
          fitY: b.content['fitY'] != false);
  final v = plot.view;
  if (!v.isSane) return null;

  return pw.SizedBox(
    width: wpt,
    height: hpt,
    child: pw.CustomPaint(
      size: PdfPoint(wpt, hpt),
      painter: (canvas, size) {
        double px(double x) => (x - v.x0) / v.width * size.x;
        // PDF's y axis points UP from the bottom-left, which is the direction
        // maths uses — so this one, unlike the screen's, does not flip.
        double py(double y) => (y - v.y0) / v.height * size.y;

        canvas
          ..setStrokeColor(PdfColors.grey400)
          ..setLineWidth(0.3);
        // The same spacing, and the same walk, as the screen. Asking for a
        // flat eight lines printed a different graph from the one on the
        // page; adding the step up as it went could, far enough from zero,
        // fail to advance at all and never finish printing.
        final stepX = gridStep(v.width, target: math.max(3, b.w ~/ 90));
        final stepY = gridStep(v.height, target: math.max(3, h ~/ 60));
        for (final x in ticks(v.x0, v.x1, stepX)) {
          canvas
            ..moveTo(px(x), 0)
            ..lineTo(px(x), size.y);
        }
        for (final y in ticks(v.y0, v.y1, stepY)) {
          canvas
            ..moveTo(0, py(y))
            ..lineTo(size.x, py(y));
        }
        canvas.strokePath();

        canvas
          ..setStrokeColor(PdfColors.grey700)
          ..setLineWidth(0.6)
          ..moveTo(0, py(0).clamp(0, size.y))
          ..lineTo(size.x, py(0).clamp(0, size.y))
          ..moveTo(px(0).clamp(0, size.x), 0)
          ..lineTo(px(0).clamp(0, size.x), size.y)
          ..strokePath();

        canvas
          ..setStrokeColor(const PdfColor(0.11, 0.42, 0.66))
          ..setLineWidth(1)
          ..setLineCap(PdfLineCap.round)
          ..setLineJoin(PdfLineJoin.round);
        if (source.verticalAt != null) {
          canvas
            ..moveTo(px(source.verticalAt!), 0)
            ..lineTo(px(source.verticalAt!), size.y);
        }
        for (final piece in plot.pieces) {
          if (piece.length < 2) continue;
          canvas.moveTo(px(piece.first.dx), py(piece.first.dy));
          for (var k = 1; k < piece.length; k++) {
            canvas.lineTo(px(piece[k].dx), py(piece[k].dy));
          }
        }
        canvas.strokePath();
      },
    ),
  );
}

/// The line a substitute block prints, pulled out pure: PDF text goes in as
/// hex indices into an embedded subset font (see `debugFlowKinds`'s doc
/// comment), so no test in this file can search the finished bytes for a
/// word — this is the one place that string is actually built, and the one
/// a test can check directly.
@visibleForTesting
String substituteLine(Map<String, dynamic> content) {
  final latex = (content['latex'] as String? ?? '').trim();
  final at = substituteProjection(content);
  if (at == null) return latex;
  return '$latex   (${at.given} → ${at.answer})';
}

/// A substitute block, as plain text: the equation, and — once a value has
/// been typed in — what it works out to. The same "cheap and honest" choice
/// a graph's axes get, rather than trying to typeset the equation for a
/// single line that names its own variable anyway.
pw.Widget? _substituteWidget(Block b) {
  final latex = b.content['latex'] as String? ?? '';
  if (latex.isEmpty) return null;
  return pw.Text(substituteLine(b.content),
      style: const pw.TextStyle(fontSize: 10));
}

pw.Widget? _inkWidget(Block b, double h) {
  final raw = (b.content['strokes'] as List?) ?? const [];
  if (raw.isEmpty) return null;
  final strokes = <Stroke>[];
  for (final s in raw) {
    if (s is Map) strokes.add(Stroke.fromJson(s.cast<String, dynamic>()));
  }
  if (strokes.isEmpty) return null;

  // Stroke coordinates are page-absolute; the widget is positioned at the
  // block's origin, so draw relative to it.
  final ox = b.x, oy = b.y;
  return pw.SizedBox(
    width: b.w / _pxPerPoint,
    height: h / _pxPerPoint,
    child: pw.CustomPaint(
      size: PdfPoint(b.w / _pxPerPoint, h / _pxPerPoint),
      painter: (canvas, size) {
        for (final s in strokes) {
          if (s.x.length < 2) continue;
          final c = s.colorHex == 'auto'
              ? const PdfColor(0.13, 0.12, 0.11)
              : _pdfColor(s.colorHex);
          canvas
            ..setStrokeColor(c)
            ..setLineWidth(
                (s.size * (s.tool == 'highlighter' ? 3 : 1)) / _pxPerPoint)
            ..setLineCap(
                s.tool == 'shape-rectangle' || s.tool == 'shape-triangle'
                    ? PdfLineCap.butt
                    : PdfLineCap.round)
            ..setLineJoin(
                s.tool == 'shape-rectangle' || s.tool == 'shape-triangle'
                    ? PdfLineJoin.miter
                    : PdfLineJoin.round)
            ..setGraphicState(PdfGraphicState(strokeOpacity: s.opacity));
          // PDF's y axis points UP from the bottom-left; the canvas's points
          // down from the top-left. Flip inside the block's own box.
          double fy(double v) => size.y - (v - oy) / _pxPerPoint;
          canvas.moveTo((s.x.first - ox) / _pxPerPoint, fy(s.y.first));
          for (var i = 1; i < s.x.length && i < s.y.length; i++) {
            canvas.lineTo((s.x[i] - ox) / _pxPerPoint, fy(s.y[i]));
          }
          canvas.strokePath();
        }
      },
    ),
  );
}

PdfColor _pdfColor(String hex) {
  final c = colorFromHex(hex);
  return PdfColor(c.r, c.g, c.b);
}

/// The document theme, using the bundled Inter so exported text carries the
/// same glyph coverage the app has — a maths note full of ∀ ∃ ⊆ would otherwise
/// export with holes in it, since the PDF standard fonts are Latin-1 only.
/// The embedded monospace face, once the theme has loaded it. Null in a test
/// harness with no assets, where [_textWidget] falls back to Courier.
pw.Font? _mono;

/// Faces borrowed from the operating system so writing that is not Latin
/// survives the export.
///
/// Inter covers Latin, Greek and Cyrillic and nothing else — so a note with
/// Chinese, Japanese, Korean, Arabic, Hebrew, Thai or Devanagari in it came
/// out blank. The `pdf` package does not substitute for a glyph the embedded
/// font lacks; it has to be handed an alternative.
///
/// BORROWED, not bundled, and that is a trade made deliberately: a CJK face
/// alone is 16 MB or more, which would roughly double an install already
/// larger than the user wants. Every
/// desktop that can DISPLAY these scripts already has a font for them, so the
/// export reads one off disk when it needs one and embeds only the glyphs used.
///
/// All best-effort: a missing path, a format the encoder will not read, a
/// locked file — each is skipped. An export that loses a script is bad; one
/// that fails outright because a font moved is worse.
///
/// **What this reaches, and what it does not.** Greek, Cyrillic, Arabic,
/// Hebrew, Thai and the Indic scripts are covered on every desktop. Chinese,
/// Japanese and Korean usually are NOT on Windows or macOS, because the system
/// faces for them are `.ttc` collections the encoder cannot read; on Linux,
/// Noto's plain OTF build does work. Bundling a CJK face would fix it
/// everywhere and cost 16 MB — a decision that belongs with the install-size
/// work, not here.
Future<List<pw.Font>> _systemFallbacks() async {
  final cached = _systemFallbackCache;
  if (cached != null) return cached;
  // **No `.ttc`.** A TrueType Collection holds several faces in one file and
  // the `pdf` package's parser cannot read one — and it fails at LAYOUT, deep
  // inside `Document.save`, not when the bytes are loaded. So a collection in
  // this list does not degrade an export, it destroys it. That rules out most
  // of Windows' and macOS's CJK faces, which are all collections.
  final candidates = <String>[
    // Windows. Tahoma is the wide one: Greek, Cyrillic, Arabic, Hebrew, Thai.
    r'C:\Windows\Fonts\tahoma.ttf',
    r'C:\Windows\Fonts\Nirmala.ttf', // Devanagari and the Indic scripts
    r'C:\Windows\Fonts\malgun.ttf', // Korean
    // macOS.
    '/Library/Fonts/Arial Unicode.ttf',
    '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
    // Linux, where Noto is the near-universal answer and ships as plain TTF.
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf',
    '/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf',
    '/usr/share/fonts/opentype/noto/NotoSansCJKsc-Regular.otf',
  ];
  final out = <pw.Font>[];
  for (final path in candidates) {
    if (out.length >= 3) break; // enough coverage; each one costs memory
    try {
      if (path.endsWith('.ttc')) continue; // see above
      final f = File(path);
      if (!f.existsSync()) continue;
      out.add(pw.Font.ttf(ByteData.sublistView(await f.readAsBytes())));
    } catch (_) {
      // Unreadable, or a format the encoder rejects — try the next.
    }
  }
  return _systemFallbackCache = out;
}

List<pw.Font>? _systemFallbackCache;

Future<pw.ThemeData?> _theme() async {
  try {
    final regular = pw.Font.ttf(
        await rootBundle.load('assets/fonts/inter/Inter-Regular.ttf'));
    final bold = pw.Font.ttf(
        await rootBundle.load('assets/fonts/inter/Inter-SemiBold.ttf'));
    final italic = pw.Font.ttf(
        await rootBundle.load('assets/fonts/inter/Inter-Italic.ttf'));
    // The app's own code face, embedded. `pw.Font.courier()` is a PDF base-14
    // font and costs no embedding, which is why it was reached for — but it is
    // WinAnsi only, so a code block containing an arrow, an accent or a box
    // character loses those glyphs on the way out. Alignment IS the content in
    // a code block; silently dropping characters from one is worse than the
    // ~270 KB.
    _mono = pw.Font.ttf(await rootBundle
        .load('assets/fonts/jetbrains-mono/JetBrainsMono-Regular.ttf'));
    return pw.ThemeData.withFont(
      base: regular,
      bold: bold,
      italic: italic,
      fontFallback: [if (_mono != null) _mono!, ...await _systemFallbacks()],
    );
  } catch (_) {
    // No bundled font (a test harness without assets): fall back to the PDF
    // standard faces rather than failing the export.
    return null;
  }
}
