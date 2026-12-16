library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import '../export/pdf_import.dart';
import '../model/models.dart';
import '../state/app_state.dart';

/// Import an upload using the same placement rules as the desktop tools.
Future<void> importScannerUpload(
  AppState app, {
  required String notebookId,
  required String pageId,
  required Uint8List bytes,
  required String mime,
  required String filename,
  void Function(int done, int total)? onProgress,
}) async {
  if (mime == 'application/pdf') {
    // The printout importer works on the open canvas. The modal pairing
    // window keeps that canvas in place during the import.
    if (app.notebookId != notebookId || app.pageId != pageId ||
        app.notebookIsReadOnly(notebookId)) {
      throw StateError('The paired page cannot accept this PDF.');
    }
    if (app.pageProps.pdfOnly) app.setPdfEditorView(false);
    final result = await importPdfBytes(app, bytes, filename, onProgress: onProgress);
    if (result.pages == 0) throw StateError('The PDF was not imported.');
  } else {
    await importPhoneFile(app, notebookId: notebookId, pageId: pageId,
        bytes: bytes, mime: mime, filename: filename);
  }
}

/// Store one phone scan in [notebookId] and continue the page's media row.
/// The target is captured when the QR code is created, so navigating elsewhere
/// while the phone scanner is open cannot put a worksheet on the wrong page.
Future<Block> importPhoneScan(
  AppState app, {
  required String notebookId,
  required String pageId,
  required Uint8List bytes,
  required String mime,
}) =>
    app.runMediaImport(() => _importPhoneScan(app,
        notebookId: notebookId, pageId: pageId, bytes: bytes, mime: mime));

Future<Block> _importPhoneScan(
  AppState app, {
  required String notebookId,
  required String pageId,
  required Uint8List bytes,
  required String mime,
}) async {
  if (mime != 'image/jpeg' && mime != 'image/png') {
    throw const FormatException('The scanner sent an unsupported image type.');
  }
  if (!app.notebooks.any((notebook) => notebook.id == notebookId)) {
    throw StateError('The target notebook no longer exists.');
  }
  if (!app.readNodesOf(notebookId).any(
        (node) => node.id == pageId && node.kind == NodeKind.page,
      )) {
    throw StateError('The target page no longer exists.');
  }
  if (app.notebookIsReadOnly(notebookId)) {
    throw StateError('The target notebook is read-only.');
  }

  // Finish any edit already in progress before deciding whether the captured
  // target is still the live page or now needs the off-screen import path.
  await app.flushSave();
  final onScreen = app.notebookId == notebookId && app.pageId == pageId;
  final data = onScreen
      ? PageData(app.blocks, app.pageProps)
      : app.readPageOf(notebookId, pageId);
  final hash = app.importBlob(notebookId, bytes, mime);
  final dimensions = await _imageDimensions(bytes);

  final placement = app.mediaImportPlacement(page: onScreen ? null : data);
  final width = placement.width;
  final height =
      dimensions == null ? null : width * dimensions.$2 / dimensions.$1;
  final scan = Block(
    type: BlockType.image,
    x: placement.left,
    y: placement.top,
    w: width,
    h: height,
    content: {
      'blob': 'sha256:$hash',
      'mime': mime,
      'source': 'phone-scan',
      if (dimensions != null) 'naturalW': dimensions.$1,
      if (dimensions != null) 'naturalH': dimensions.$2,
    },
  );

  if (onScreen) {
    app.addBlock(scan);
    await app.flushSave();
  } else {
    app.importPage(
      notebookId,
      pageId,
      [...data.blocks, scan],
      data.props,
    );
  }
  return scan;
}

/// Store a phone-selected file on the paired page. Images retain the scan
/// layout; PDFs and other documents become lossless attachment cards.
Future<Block> importPhoneFile(
  AppState app, {
  required String notebookId,
  required String pageId,
  required Uint8List bytes,
  required String mime,
  required String filename,
}) =>
    app.runMediaImport(() => _importPhoneFile(app,
        notebookId: notebookId,
        pageId: pageId,
        bytes: bytes,
        mime: mime,
        filename: filename));

Future<Block> _importPhoneFile(
  AppState app, {
  required String notebookId,
  required String pageId,
  required Uint8List bytes,
  required String mime,
  required String filename,
}) async {
  if (mime == 'image/jpeg' || mime == 'image/png') {
    return _importPhoneScan(
      app,
      notebookId: notebookId,
      pageId: pageId,
      bytes: bytes,
      mime: mime,
    );
  }
  if (!app.notebooks.any((notebook) => notebook.id == notebookId)) {
    throw StateError('The target notebook no longer exists.');
  }
  if (!app.readNodesOf(notebookId).any(
        (node) => node.id == pageId && node.kind == NodeKind.page,
      )) {
    throw StateError('The target page no longer exists.');
  }
  if (app.notebookIsReadOnly(notebookId)) {
    throw StateError('The target notebook is read-only.');
  }
  await app.flushSave();
  final onScreen = app.notebookId == notebookId && app.pageId == pageId;
  final data = onScreen
      ? PageData(app.blocks, app.pageProps)
      : app.readPageOf(notebookId, pageId);
  final hash = app.importBlob(notebookId, bytes, mime);
  final placement = app.mediaImportPlacement(page: onScreen ? null : data);
  final file = Block(
    type: BlockType.file,
    x: placement.left,
    y: placement.top,
    w: 320,
    content: {
      'blob': 'sha256:$hash',
      'mime': mime,
      'name': filename,
      'source': 'phone-file',
    },
  );
  if (onScreen) {
    app.addBlock(file);
    await app.flushSave();
  } else {
    app.importPage(notebookId, pageId, [...data.blocks, file], data.props);
  }
  return file;
}

Future<(double, double)?> _imageDimensions(Uint8List bytes) async {
  ui.Codec? codec;
  ui.FrameInfo? frame;
  try {
    codec = await ui.instantiateImageCodec(bytes);
    frame = await codec.getNextFrame();
    return (frame.image.width.toDouble(), frame.image.height.toDouble());
  } catch (_) {
    // A valid MIME type with unusual metadata is still worth importing. Its
    // widget will determine a display height when it decodes normally.
    return null;
  } finally {
    frame?.image.dispose();
    codec?.dispose();
  }
}
