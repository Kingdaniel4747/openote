/// Import a PDF as annotatable pages (D1 — the lecture-slide flagship).
///
/// **The pitch:** drop the lecture PDF in, write on the slides with your pen,
/// and search the slide text later.
///
/// This is the workflow GoodNotes and Notability built businesses on, and it
/// is Apple-locked and paid there. OneNote's equivalent ("Insert → PDF
/// printout") rasterises pages into images.
///
/// **The PDF is stored ONCE, and every slide gets a durable preview.** The
/// source PDF remains one content-addressed blob, preserving searchable text
/// and lossless export. Previews are prepared sequentially with progress before
/// the slides are inserted. Only the visible images need decoding for display.
///
/// This intentionally spends disk space for reliability. The blobs are
/// content-addressed, so identical bytes are deduplicated and cannot become
/// stale. Legacy slides retain their on-demand fallback.
///
/// Two deliberate choices survive from the raster era:
///
/// - **Slides keep their layout.** A slide's layout is the information;
///   re-flowing it into our block model would destroy the thing the student
///   is annotating. The text layer rides alongside for search.
/// - **The background is locked.** An annotation layer is only usable if the
///   thing underneath cannot be nudged.
library;

import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../model/models.dart';
import '../state/app_state.dart';
import '../media/pdf_runtime.dart';
import '../media/pdf_pages.dart';

/// Page width we lay imported slides out at, matching the default page width
/// so a slide fills the page the way it does in a PDF reader.
const double kPdfPageWidth = 1100.0;

/// Gap between stacked slides on a single page, and above the first one.
const double kPdfStackGap = AppState.mediaImportGap;

/// Where the imported slides go.
enum PdfPlacement {
  /// Every slide stacked down the CURRENT page, below whatever is already
  /// there. The default, because a printout is what a student reaches for:
  /// one continuous page you scroll through and write on, exactly like
  /// OneNote's "Insert ▸ PDF printout", and it keeps the slides next to the
  /// notes already on that page.
  currentPage,

  /// One Openote page per PDF page, in a new section named after the file.
  /// Better for a 200-slide unit you want in the navigator as separate pages.
  pagePerSlide,

  /// Fixed-size pages: the PDF is the paper, without extra drawing margins.
  pdfOnly,
}

/// Result of an import, for the caller's summary.
typedef PdfImportResult = ({int pages, String? sectionId, String? firstPageId});

/// Pick a PDF and import it into the current notebook.
Future<PdfImportResult?> importPdfAsPages(
  AppState app, {
  BuildContext? progressContext,
  PdfPlacement placement = PdfPlacement.currentPage,
  void Function(int done, int total)? onProgress,
  void Function(String message)? onStatus,
  void Function(int done, int total, int page, int pages, String name)?
      onBatchProgress,
}) async {
  const typeGroup = XTypeGroup(label: 'PDF', extensions: ['pdf']);
  final files = await openFiles(acceptedTypeGroups: [typeGroup]);
  if (files.isEmpty) return null;
  if (placement == PdfPlacement.currentPage && app.pageProps.pdfOnly) {
    app.setPdfEditorView(false);
  }
  PdfImportResult? first;
  var pages = 0;
  for (var i = 0; i < files.length; i++) {
    final file = files[i];
    onStatus?.call('PDF ${i + 1} / ${files.length}: ${file.name}');
    onBatchProgress?.call(i, files.length, 0, 0, file.name);
    final result = await importPdfFile(app, file.path, file.name,
        placement: placement, onProgress: (done, total) {
      onProgress?.call(done, total);
      onBatchProgress?.call(i, files.length, done, total, file.name);
    });
    onBatchProgress?.call(i + 1, files.length, 0, 0, file.name);
    first ??= result;
    pages += result.pages;
  }
  return (
    pages: pages,
    sectionId: first?.sectionId,
    firstPageId: first?.firstPageId,
  );
}

/// Import [path] — onto the current page, as one page per slide, or as a card.
///
/// Exposed separately from the picker so it can be driven by a drop, by a
/// test, or by a future "attach the reading list" flow.
Future<PdfImportResult> importPdfFile(
  AppState app,
  String path,
  String displayName, {
  PdfPlacement placement = PdfPlacement.currentPage,
  void Function(int done, int total)? onProgress,
}) async {
  return importPdfBytes(app, await File(path).readAsBytes(), displayName,
      placement: placement, onProgress: onProgress);
}

/// Import a PDF already received in memory, such as a phone scan.
///
/// [pairedPage] binds a phone upload to the page that opened the QR dialog.
Future<PdfImportResult> importPdfBytes(
  AppState app,
  Uint8List bytes,
  String displayName, {
  PdfPlacement placement = PdfPlacement.currentPage,
  void Function(int done, int total)? onProgress,
  ({String notebookId, String pageId})? pairedPage,
}) =>
    app.runMediaImport(() => _importPdfBytes(app, bytes, displayName,
        placement: placement, onProgress: onProgress, pairedPage: pairedPage));

Future<PdfImportResult> _importPdfBytes(
  AppState app,
  Uint8List bytes,
  String displayName, {
  PdfPlacement placement = PdfPlacement.currentPage,
  void Function(int done, int total)? onProgress,
  ({String notebookId, String pageId})? pairedPage,
}) async {
  void checkPairedPage() {
    if (pairedPage != null &&
        (placement != PdfPlacement.currentPage ||
            app.notebookId != pairedPage.notebookId ||
            app.pageId != pairedPage.pageId ||
            app.notebookIsReadOnly(pairedPage.notebookId))) {
      throw StateError('The paired page cannot accept this PDF.');
    }
  }

  checkPairedPage();
  final nb = app.notebookId;
  if (nb == null) return (pages: 0, sectionId: null, firstPageId: null);
  final separatePages = placement == PdfPlacement.pagePerSlide;
  if (placement != PdfPlacement.pdfOnly &&
      !separatePages &&
      app.pageId == null) {
    // No page open — make one and put it there.
    //
    // This used to silently switch to one-page-per-slide, which is a different
    // feature, not a fallback: the deck arrived scattered across dozens of
    // navigator entries and nothing said why. Honour the mode that was asked
    // for; only the arrow menu switches modes.
    await app.addPage();
    if (app.pageId == null) {
      return (pages: 0, sectionId: null, firstPageId: null);
    }
  }

  // The source file, once, into the content-addressed store. Everything else
  // in this import is a reference to this hash.
  final doc = await PdfRuntime.open(bytes, displayName);
  try {
    if (doc.pages.isEmpty) throw StateError('The PDF contains no pages.');
    // Finish expensive rendering before publishing any slide blocks. Retain
    // only hashes, never a whole deck of PNGs or decoded images in memory.
    final previews =
        await preparePdfPreviews(app, nb, doc, onProgress: onProgress);
    checkPairedPage();
    if (pairedPage != null && app.pageProps.pdfOnly) {
      app.setPdfEditorView(false);
    }
    final title =
        displayName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');

    // PDF editor mode is one Openote page in the current section. Further
    // PDFs selected in the same picker append to that page instead of creating
    // one section or one navigator page per PDF sheet.
    if (placement == PdfPlacement.pdfOnly && !app.pageProps.pdfOnly) {
      final sectionId = app.sectionOf(app.pageId) ?? app.activeSectionId;
      await app.addPage(sectionId: sectionId);
      if (app.pageId != null) {
        app.renameNode(app.pageId!, title.isEmpty ? 'PDF' : title);
        app.pendingTitleEdit = null;
      }
    }
    if (app.pageId == null) {
      return (pages: 0, sectionId: null, firstPageId: null);
    }

    final pdfHash = separatePages
        ? app.importBlob(nb, bytes, 'application/pdf')
        : app.addBlob(bytes, 'application/pdf');

    if (placement == PdfPlacement.currentPage) {
      return await _importOntoCurrentPage(app, doc, pdfHash, previews,
          yieldBetweenSlides: pairedPage == null);
    }
    if (placement == PdfPlacement.pdfOnly) {
      return await _importIntoPdfPage(app, doc, pdfHash, previews);
    }

    // A section per PDF: a 60-slide deck dumped into an existing section
    // would bury everything already there.
    final section = app.importNode(
        nb,
        TreeNode(
          kind: NodeKind.section,
          title: title.isEmpty ? 'PDF' : title,
          position: 'a${nowMs().toString().padLeft(15, '0')}',
        ));

    String? firstPageId;
    var made = 0;
    final total = doc.pages.length;
    var pos = nowMs();

    // Chunked transactions keep large imports responsive. Page previews are
    // deliberately rendered before the batch write: once imported, a slide
    // is an ordinary immutable image and never depends on an open PDF worker.
    const chunkSize = 16;
    for (var start = 0; start < total; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, total);
      final batch =
          <({PdfPage page, String? text, String? preview, int index})>[];
      for (var i = start; i < end; i++) {
        final page = doc.pages[i];
        batch.add((
          page: page,
          // Text extraction is optional search metadata, never a reason to
          // hold up importing an otherwise valid worksheet. Some scanned or
          // malformed school PDFs keep PDFium in this call for many seconds.
          text: null,
          preview: previews[i],
          index: i,
        ));
      }

      app.importBatch(nb, () {
        for (final item in batch) {
          final node = app.importNode(
              nb,
              TreeNode(
                kind: NodeKind.page,
                parentId: section.id,
                title: '${item.index + 1}',
                position: 'a${(pos++).toString().padLeft(15, '0')}',
              ));
          firstPageId ??= node.id;

          const w = kPdfPageWidth;
          final h = item.page.height / item.page.width * w;
          app.importPage(
            nb,
            node.id,
            [
              _slideBlock(pdfHash, item.page, item.index, item.text,
                  x: 0, y: 0, w: w, background: true, preview: item.preview)
                ..h = h
            ],
            PageProps(
                pageWidth: w,
                layout: placement == PdfPlacement.pdfOnly ? 'pdf' : 'canvas',
                pdfPageHeight: h),
          );
          made++;
        }
      });
      // A real delay, not Duration.zero: this loop runs on the UI isolate, and
      // on Windows posted work outranks hardware input, so a queue that never
      // goes idle starves the mouse and keyboard for the whole import.
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }

    app.reloadNodes();
    return (pages: made, sectionId: section.id, firstPageId: firstPageId);
  } finally {
    await doc.dispose().timeout(const Duration(seconds: 5), onTimeout: () {});
  }
}

/// Prepare durable previews sequentially, before committing visible pages.
/// A failed page fails the import instead of reporting a partially ready deck.
@visibleForTesting
Future<List<String>> preparePdfPreviews(
  AppState app,
  String notebookId,
  PdfDocument doc, {
  void Function(int done, int total)? onProgress,
  Future<RenderedPdfPage?> Function(PdfPage)? render,
}) async {
  final refs = <String>[];
  onProgress?.call(0, doc.pages.length);
  for (var i = 0; i < doc.pages.length; i++) {
    final image = await (render ?? renderPdfPageToPng)(doc.pages[i]);
    if (image == null) {
      throw StateError(
          'Could not prepare PDF page ${i + 1}. Import incomplete.');
    }
    final hash = app.importBlob(notebookId, image.png, 'image/png');
    refs.add('sha256:$hash');
    onProgress?.call(i + 1, doc.pages.length);
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  return refs;
}

/// One reference block for one slide.
Block _slideBlock(
  String pdfHash,
  PdfPage page,
  int index,
  String? text, {
  required double x,
  required double y,
  required double w,
  bool background = false,
  String? preview,
}) =>
    Block(
      type: BlockType.image,
      x: x,
      y: y,
      w: w,
      content: {
        'pdf': 'sha256:$pdfHash',
        if (preview != null) 'blob': preview,
        'page': index,
        'mime': 'application/pdf',
        // The PDF's own geometry, so aspect and proportional resize never
        // need the pixels.
        'naturalW': page.width,
        'naturalH': page.height,
        // The two properties that make this an annotation surface rather
        // than a picture someone dropped on the page.
        // A normal printout is an ordinary canvas object and can be selected,
        // moved and arranged. In PDF-only/page-per-slide mode it is the page
        // itself, so it stays fixed as the background.
        'locked': background,
        if (background) 'background': true,
        if (text != null && text.isNotEmpty) 'sourceText': text,
      },
    );

/// Prepare reference blocks for a bounded remote printout. Publishing the
/// blob and blocks is left to the caller after rechecking the target page.
Future<List<Block>> pdfPrintoutBlocks(Uint8List bytes, String hash,
    {required double x, required double y, required double width}) async {
  final doc = await PdfRuntime.open(bytes, 'Openote MCP PDF');
  try {
    if (doc.pages.isEmpty || doc.pages.length > 24) {
      throw const FormatException('A PDF import must contain 1..24 pages.');
    }
    final blocks = <Block>[];
    for (final (index, page) in doc.pages.indexed) {
      final height = page.height / page.width * width;
      if (!height.isFinite || height < 1 || height > 12000) {
        throw const FormatException('Unsupported PDF page dimensions.');
      }
      blocks.add(_slideBlock(hash, page, index, null, x: x, y: y, w: width)
        ..h = height);
      y += height + 24;
    }
    return blocks;
  } finally {
    await doc.dispose().timeout(const Duration(seconds: 5), onTimeout: () {});
  }
}

/// Stack every slide down the page that is currently open, below whatever is
/// already on it.
///
/// One `pushUndo` for the whole import, so Ctrl+Z takes the deck back out in
/// one go rather than sixty times. With rendering gone from the import path,
/// the whole deck lands in one visible step.
Future<PdfImportResult> _importOntoCurrentPage(
  AppState app,
  PdfDocument doc,
  String pdfHash,
  List<String> previews, {
  required bool yieldBetweenSlides,
}) async {
  final total = doc.pages.length;
  app.pushUndo();
  Block? first;
  var made = 0;
  for (var i = 0; i < total; i++) {
    // Re-read after each published slide, including any interleaved image insert.
    final placement = app.mediaImportPlacement();
    final width = placement.width;
    final page = doc.pages[i];
    // Rendering has finished; publishing a slide only writes its references.
    const String? text = null;
    final preview = previews[i];
    final h = page.height / page.width * width;
    final block = app.addBlock(
      _slideBlock(pdfHash, page, i, text,
          x: placement.left, y: placement.top, w: width, preview: preview)
        ..h = h,
      recordUndo: false,
    );
    first ??= block;
    made++;
    // A desktop import can yield between slides. After the QR target has
    // been checked, a paired batch goes onto it in one synchronous step.
    if (yieldBetweenSlides) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }
  // Bring the result into view — the slides land below everything already on
  // the page, which on a page with content means off screen.
  if (first != null) {
    app.select(first.id);
    app.canvas.centerOn(Offset(first.x + first.w / 2, first.y + 200));
  }
  await app.flushSave();
  return (pages: made, sectionId: null, firstPageId: app.pageId);
}

/// Put every sheet of a PDF into one continuous, marginless Openote page.
/// The PDF blocks are fixed backgrounds; ink remains the only editable layer.
Future<PdfImportResult> _importIntoPdfPage(
  AppState app,
  PdfDocument doc,
  String pdfHash,
  List<String> previews,
) async {
  const width = kPdfPageWidth;
  var y = 0.0;
  for (final b in app.blocks) {
    final bottom = b.y + (b.h ?? 0);
    if (bottom > y) y = bottom;
  }

  app.pushUndo();
  app.pageProps
    ..layout = 'pdf'
    ..background = 'blank'
    ..pageWidth = width;

  final firstY = y;
  Block? first;
  for (var i = 0; i < doc.pages.length; i++) {
    final page = doc.pages[i];
    const String? text = null;
    final preview = previews[i];
    final height = page.height / page.width * width;
    final block = app.addBlock(
      _slideBlock(pdfHash, page, i, text,
          x: 0, y: y, w: width, background: true, preview: preview)
        ..h = height,
      recordUndo: false,
    );
    first ??= block;
    y += height + kPdfStackGap;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }

  app.pageProps.pdfPageHeight = y <= 0 ? 1.0 : math.max(1.0, y - kPdfStackGap);
  app.markDirty();
  app.select(null);
  if (first != null) {
    app.canvas.centerOn(Offset(width / 2, firstY + 200));
  }
  await app.flushSave();
  return (
    pages: doc.pages.length,
    sectionId: app.sectionOf(app.pageId),
    firstPageId: app.pageId,
  );
}
