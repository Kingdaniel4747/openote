import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../export/md_common.dart' show tableToMarkdown;
import '../export/pdf_import.dart' show pdfPrintoutBlocks;
import '../export/pdf_vector_export.dart';
import '../ink/ink_storage.dart';
import '../media/pdf_pages.dart';
import '../media/pdf_runtime.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import '../store/notebook_writer.dart' show sha256Hex;
import 'flashcard_tools.dart';
import 'mcp_server.dart';
import 'page_edit.dart';
import 'pdf_region_text.dart';

typedef _Page = ({String notebook, TreeNode node});

/// The workspace permission boundary for every MCP read and edit.
class LearningAccess extends ChangeNotifier {
  LearningAccess(this.root,
      {required this.readSettings,
      required this.writeSettings,
      this.renderSheet = renderLearningSheet,
      this.preparePdf = pdfPrintoutBlocks,
      this.extractPdfRegion = readPdfRegion});
  final AppState root;
  final Object? Function() readSettings;
  final void Function(Map<String, dynamic>) writeSettings;
  final Future<Uint8List> Function(PdfPageSnapshot, int, int) renderSheet;
  final Future<List<Block>> Function(Uint8List, String,
      {required double x, required double y, required double width}) preparePdf;
  final Future<PdfRegionText> Function(Uint8List, Block, Rect) extractPdfRegion;
  bool running = false;
  String? error;
  int? port;
  String? _token;
  McpServer? _server;
  int _generation = 0;
  final _undo = <(String, String), ({String before, String after})>{};
  bool busy = false;
  bool _disposed = false;
  final _images = <String, Uint8List>{};
  int _imageBytes = 0;
  Future<void> _renderQueue = Future.value();
  late final _flashcards = FlashcardTools(root, () => _notebooks);
  AppState get editor => root.learningEditor;
  String? get url => port == null ? null : 'http://127.0.0.1:$port/mcp';
  String get authorizationHeader => 'Bearer $_token';
  String get clientConfig => '[mcp_servers.openote]\nurl = "$url"\n'
      'http_headers = { Authorization = "Bearer $_token" }\n';

  Future<void> start() async {
    if (busy || running || _disposed) return;
    final generation = ++_generation;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final saved = readSettings();
      if (saved is Map) {
        final token = saved['token'];
        if (saved['version'] == 2 && token is String && token.length >= 40) {
          _token ??= token;
        }
        final savedPort = saved['port'];
        if (savedPort is int && savedPort > 1023 && savedPort < 65536) {
          port ??= savedPort;
        }
      }
      _token ??= McpServer.newToken();
      final server = _server =
          McpServer(tools: tools, callTool: call, maxRequestBytes: 11 << 20);
      try {
        port = await server.start(token: _token!, port: port ?? 27191);
      } on SocketException {
        if (generation != _generation) return;
        port = await server.start(token: _token!, port: 0);
      }
      if (generation != _generation) {
        await server.stop();
        return;
      }
      writeSettings({'version': 2, 'token': _token, 'port': port});
      running = true;
    } catch (_) {
      if (generation == _generation) {
        error = 'MCP could not start. The local port may already be in use.';
        await _server?.stop();
        _server = null;
      }
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Iterable<NotebookRef> get _notebooks =>
      root.notebooks.where((n) => n.deletedAt == null);

  List<TreeNode> _tree(String notebook) {
    if (!_notebooks.any((n) => n.id == notebook)) {
      throw const FormatException('Notebook unavailable.');
    }
    try {
      return root.readNodesOf(notebook);
    } catch (_) {
      throw const FormatException('Notebook unavailable.');
    }
  }

  Iterable<_Page> _pages(String? notebook) sync* {
    if (notebook != null && !_notebooks.any((n) => n.id == notebook)) {
      throw const FormatException('Notebook unavailable.');
    }
    for (final book in _notebooks) {
      if (notebook != null && notebook != book.id) continue;
      final List<TreeNode> tree;
      try {
        tree = _tree(book.id);
      } on FormatException {
        if (notebook != null) rethrow;
        continue;
      }
      final byId = {for (final node in tree) node.id: node};
      for (final node in tree) {
        if (node.kind == NodeKind.page &&
            !root.learningNodeProtected(book.id, node.id, byId, tree)) {
          yield (notebook: book.id, node: node);
        }
      }
    }
  }

  _Page _page(String? notebook, String? id) {
    final active = editor;
    if (id == null) {
      if (active.learningNavigationBusy ||
          (notebook != null && notebook != active.notebookId)) {
        throw const FormatException('Provide a notebookId and pageId.');
      }
      id = active.pageId;
      notebook = active.notebookId;
    }
    if (id == null) throw const FormatException('No current page.');
    if (notebook != null) {
      final tree = _tree(notebook);
      final byId = {for (final node in tree) node.id: node};
      final node = byId[id];
      if (node != null &&
          node.kind == NodeKind.page &&
          !root.learningNodeProtected(notebook, id, byId, tree)) {
        return (notebook: notebook, node: node);
      }
      throw const FormatException('Page unavailable.');
    }
    final candidates =
        _pages(null).where((p) => p.node.id == id).take(2).toList();
    if (candidates.length != 1) {
      throw const FormatException(
          'Page unavailable. Use list_pages with notebookId.');
    }
    return candidates.single;
  }

  PageData _data(_Page page) =>
      root.learningPageData(page.node.id, notebook: page.notebook);

  static String _revision(TreeNode node, PageData data) =>
      sha256Hex(Uint8List.fromList(utf8.encode(jsonEncode([
        node.title,
        data.props.toJson(),
        [
          for (final b in data.blocks)
            b.toJson()
              ..['content'] = InkStorage.toPersisted(b.content, sha256Hex)
        ]
      ]))));

  void _requireRunning() {
    if (_disposed || !running) {
      throw const FormatException('MCP is unavailable.');
    }
  }

  static int _integer(Map<String, dynamic> args, String name, int fallback,
      int minimum, int maximum) {
    final value = args[name] ?? fallback;
    if (value is! int || value < minimum || value > maximum) {
      throw FormatException('$name must be an integer ($minimum..$maximum).');
    }
    return value;
  }

  static String _title(Object? value) {
    final title = (value as String).trim();
    if (title.isEmpty || title.length > 200) {
      throw const FormatException('Title must contain 1..200 characters.');
    }
    return title;
  }

  static Rect _region(Map<String, dynamic> args) => Rect.fromLTWH(
      _integer(args, 'x', 0, -1000000, 1000000).toDouble(),
      _integer(args, 'y', 0, -1000000, 1000000).toDouble(),
      _integer(args, 'width', 1000, 32, 2400).toDouble(),
      _integer(args, 'height', 1000, 32, 2400).toDouble());

  static Map<String, dynamic> _text(Map<String, dynamic> data) => {
        'content': [
          {'type': 'text', 'text': jsonEncode(data)}
        ],
      };

  Future<Map<String, dynamic>> call(
      String name, Map<String, dynamic> args) async {
    final definition = tools.where((t) => t['name'] == name).firstOrNull;
    if (definition == null) throw const FormatException('Unknown tool.');
    final properties = (definition['inputSchema'] as Map)['properties'] as Map;
    final required = (definition['inputSchema'] as Map)['required'] as List;
    if (args.keys.any((key) => !properties.containsKey(key)) ||
        required.any((key) => !args.containsKey(key))) {
      throw const FormatException('Unsupported argument.');
    }
    for (final entry in args.entries) {
      final type = (properties[entry.key] as Map)['type'];
      if ((type == 'string' && entry.value is! String) ||
          (type == 'integer' && entry.value is! int) ||
          (type == 'boolean' && entry.value is! bool) ||
          (type == 'array' && entry.value is! List)) {
        throw FormatException('Invalid ${entry.key}.');
      }
    }
    _requireRunning();
    final generation = _generation;
    final notebook = args['notebookId'] as String?;
    final pageId = args['pageId'] as String?;
    _Page check(_Page page) {
      _requireRunning();
      if (generation != _generation) {
        throw const FormatException('MCP connection changed. Retry.');
      }
      return _page(page.notebook, page.node.id);
    }

    switch (name) {
      case 'get_context':
        final active = editor;
        final nb = active.notebookId;
        final id = active.pageId;
        final visible = nb != null &&
            id != null &&
            !active.learningNavigationBusy &&
            _notebooks.any((n) => n.id == nb) &&
            _pages(nb).any((p) => p.node.id == id);
        return _text({
          'notebooks': [
            for (final book in _notebooks)
              {'notebookId': book.id, 'title': _short(book.title, 200)}
          ],
          'currentNotebookId': nb,
          'currentPageId': visible ? id : null,
          'guidance': 'Use get_openote_guide for editing and studying notes.',
        });
      case 'get_openote_guide':
        return _text({'guide': openoteGuide});
      case 'list_sections':
        final tree = _tree(notebook!);
        final byId = {for (final node in tree) node.id: node};
        return _text({
          'sections': [
            for (final node in tree)
              if (node.kind == NodeKind.section &&
                  !root.learningNodeProtected(notebook, node.id, byId, tree))
                {'sectionId': node.id, 'title': _short(node.title, 200)}
          ]
        });
      case 'create_notebook':
        final title = _title(args['title']);
        final sectionTitle = _title(args['sectionTitle'] ?? 'Section 1');
        final pageTitle = _title(args['pageTitle']);
        final seed =
            await root.createLearningNotebook(title, sectionTitle, pageTitle);
        final target = check((notebook: seed.notebook.id, node: seed.page));
        return _text({
          'notebookId': seed.notebook.id,
          'sectionId': seed.section.id,
          'pageId': seed.page.id,
          'revision': _revision(target.node, _data(target)),
        });
      case 'create_page':
        final tree = _tree(notebook!);
        final byId = {for (final node in tree) node.id: node};
        final section = byId[args['sectionId']];
        if (section?.kind != NodeKind.section ||
            root.learningNodeProtected(notebook, section!.id, byId, tree)) {
          throw const FormatException('Section unavailable.');
        }
        final page = root.createLearningPage(
            notebook, section, _title(args['title']), tree);
        return _text({
          'notebookId': notebook,
          'pageId': page.id,
          'title': page.title,
          'revision': _revision(page, PageData([], PageProps())),
        });
      case 'import_pdf':
        final page = _page(notebook, pageId);
        if (args['expectedRevision'] != _revision(page.node, _data(page))) {
          throw const FormatException(
              'Page changed. Read the latest revision.');
        }
        final encoded = args['pdfBase64'] as String;
        if (encoded.isEmpty || encoded.length > 11184812) {
          throw const FormatException('Provide a PDF of at most 8 MiB.');
        }
        final bytes = base64Decode(encoded);
        if (bytes.length > 8 << 20 ||
            bytes.length < 5 ||
            ascii.decode(bytes.take(5).toList(), allowInvalid: true) !=
                '%PDF-') {
          throw const FormatException('Provide a PDF of at most 8 MiB.');
        }
        final x = _integer(args, 'x', 64, 0, 1000000).toDouble();
        final y = _integer(args, 'y', 120, 0, 1000000).toDouble();
        final props = _data(page).props;
        final printableWidth = props.isPaged
            ? math.min(
                800,
                props.paper.width.floor() -
                    x.toInt() -
                    AppState.sheetMargin.ceil())
            : 800;
        final width =
            _integer(args, 'width', printableWidth, 64, 2000).toDouble();
        final hash = sha256Hex(bytes);
        final prepared =
            await preparePdf(bytes, hash, x: x, y: y, width: width);
        check(page);
        final current = _page(notebook, pageId);
        final data = _data(current);
        if (args['expectedRevision'] != _revision(current.node, data)) {
          throw const FormatException(
              'Page changed during import. Read the latest revision.');
        }
        final revision = _applyEdit(
            current, data, [...data.blocks, ...prepared],
            sourcePdf: bytes);
        return _text({
          'notebookId': current.notebook,
          'pageId': current.node.id,
          'revision': revision,
          'pdfBlocks': prepared.map(describeBlock).toList(),
          'undoAvailable':
              _undo.containsKey((current.notebook, current.node.id)),
        });
      case 'read_pdf_region':
        final page = _page(notebook, pageId);
        final data = _data(page);
        final revision = _revision(page.node, data);
        final block = data.blocks
            .where((b) => b.id == args['blockId'] && b.type == BlockType.image)
            .firstOrNull;
        final ref = block?.content['pdf'];
        if (block == null || ref is! String) {
          throw const FormatException('PDF block unavailable.');
        }
        final region = _region(args);
        final source = root.blobOf(page.notebook, ref);
        if (source == null)
          throw const FormatException('PDF source unavailable.');
        final result = await extractPdfRegion(
            source, Block.fromJson(block.toJson()), region);
        final current = check(page);
        if (_revision(current.node, _data(current)) != revision) {
          throw const FormatException(
              'Page changed during text extraction. Retry.');
        }
        return _text({
          'revision': revision,
          'lines': [
            for (final line in result.lines)
              {
                'text': line.text,
                'x': line.bounds.left.round(),
                'y': line.bounds.top.round(),
                'width': line.bounds.width.round(),
                'height': line.bounds.height.round()
              }
          ],
          if (result.truncated) 'truncated': true,
          if (result.lines.isEmpty) 'needsImage': true,
        });
      case 'list_blocks':
      case 'edit_page':
      case 'undo_page_edit':
        final page = _page(notebook, pageId);
        final data = _data(page);
        final revision = _revision(page.node, data);
        if (name == 'list_blocks') {
          final offset = _integer(args, 'offset', 0, 0, 1000000);
          final limit = _integer(args, 'limit', 12, 1, 25);
          final blocks =
              data.blocks.skip(offset).take(limit).map(describeBlock).toList();
          return _text({
            'notebookId': page.notebook,
            'pageId': page.node.id,
            'revision': revision,
            'blocks': blocks,
            'nextOffset': offset + blocks.length < data.blocks.length
                ? offset + blocks.length
                : null,
          });
        }
        if (args['expectedRevision'] != revision) {
          throw const FormatException(
              'Page changed. Read the latest revision before editing.');
        }
        final key = (page.notebook, page.node.id);
        if (name == 'undo_page_edit') {
          final last = _undo[key];
          if (last == null || last.after != revision) {
            throw const FormatException(
                'No MCP edit to undo at this revision.');
          }
          final decoded = jsonDecode(last.before) as List;
          final restored = PageData([
            for (final b in decoded)
              Block.fromJson((b as Map).cast<String, dynamic>()),
          ], data.props);
          root.writeLearningPage(page.notebook, page.node.id, restored);
          _undo.remove(key);
        } else {
          final changed = editBlocks(data.blocks, args['operations'] as List,
              handwriting: () => root.handwritingProfile,
              checkPlacement: (b) =>
                  AppState.validateLearningPlacement(b, data.props));
          _applyEdit(page, data, changed);
        }
        return _text({
          'notebookId': page.notebook,
          'pageId': page.node.id,
          'revision': _revision(page.node, _data(page)),
          'undoAvailable': _undo.containsKey(key),
        });
      case 'list_pages':
        final offset = _integer(args, 'offset', 0, 0, 1000000);
        final limit = _integer(args, 'limit', 20, 1, 30);
        final pages = _pages(notebook).toList();
        final selected = pages.skip(offset).take(limit);
        final previews = args['previews'] != false;
        final results = <Map<String, dynamic>>[];
        for (final page in selected) {
          final node = page.node;
          final data = previews ? _data(page) : null;
          results.add({
            'pageId': node.id,
            'title': _short(node.title, 200),
            'notebookId': page.notebook,
            'sectionId': node.parentId,
            if (data != null) ...{
              'preview': _short(learningPageText(node.title, data.blocks), 220),
              'hasVisuals': _visual(data.blocks),
            }
          });
        }
        return _text({
          'pages': results,
          'total': pages.length,
          'nextOffset': offset + results.length < pages.length
              ? offset + results.length
              : null
        });
      case 'search_pages':
        final query = args['query'];
        if (query is! String || query.trim().isEmpty || query.length > 200) {
          throw const FormatException('query must contain 1..200 characters.');
        }
        final offset = _integer(args, 'offset', 0, 0, 1000000);
        final pages = _pages(notebook).toList();
        final matches = <Map<String, dynamic>>[];
        var scanned = 0;
        for (final page in pages.skip(offset).take(40)) {
          final node = page.node;
          scanned++;
          final text = learningPageText(node.title, _data(page).blocks);
          final at = text.toLowerCase().indexOf(query.trim().toLowerCase());
          if (at < 0) continue;
          final start = math.max(0, at - 80);
          matches.add({
            'pageId': node.id,
            'title': _short(node.title, 200),
            'notebookId': page.notebook,
            'snippet': _short(text.substring(start), 320)
          });
          if (matches.length == 15) break;
        }
        return _text({
          'matches': matches,
          'nextOffset':
              offset + scanned < pages.length ? offset + scanned : null,
          'note':
              'Text search only; handwriting and scanned images need read_page_image.'
        });
      case 'read_page':
      case 'read_page_image':
        final page = _page(notebook, pageId);
        final node = page.node;
        final data = _data(page);
        final revision = _revision(node, data);
        if (name == 'read_page') {
          final offset = _integer(args, 'offset', 0, 0, 100000000);
          final limit = _integer(args, 'maxChars', 6000, 256, 12000);
          final blockId = args['blockId'];
          final blocks = blockId == null
              ? data.blocks
              : data.blocks.where((b) => b.id == blockId).toList();
          if (blocks.isEmpty && blockId != null) {
            throw const FormatException('Block unavailable.');
          }
          // A block has its own revision, so a page revision cannot skip it.
          final textRevision = blockId == null
              ? revision
              : sha256Hex(utf8.encode('$revision:$blockId'));
          if (offset == 0 && args['ifRevision'] == textRevision) {
            return _text({
              'pageId': node.id,
              'revision': revision,
              if (blockId != null) 'textRevision': textRevision,
              'unchanged': true
            });
          }
          final text =
              learningPageText(blockId == null ? node.title : '', blocks);
          if (offset > text.length) {
            throw const FormatException('Offset outside page text.');
          }
          final end = math.min(text.length, offset + limit);
          return _text({
            'pageId': node.id,
            'notebookId': page.notebook,
            'title': _short(node.title, 200),
            'revision': revision,
            if (blockId != null) 'textRevision': textRevision,
            'text': text.substring(offset, end),
            'offset': offset,
            'nextOffset': end < text.length ? end : null,
            'totalChars': text.length,
            'hasVisuals': _visual(blocks),
            'note':
                'Handwriting, pictures and diagrams require read_page_image.'
          });
        }
        final sheet = _integer(args, 'sheet', 0, 0, 499);
        final size = _integer(args, 'maxDimension', 1600, 800, 2400);
        Rect? region;
        if (['x', 'y', 'width', 'height'].any(args.containsKey)) {
          if (!['x', 'y', 'width', 'height'].every(args.containsKey) ||
              args.containsKey('sheet')) {
            throw const FormatException(
                'Provide x, y, width and height together, without sheet.');
          }
          region = _region(args);
        }
        final key =
            '${page.notebook}:${node.id}:$revision:$sheet:$size:$region';
        var png = _images.remove(key);
        if (png != null) _images[key] = png;
        // Snapshot before any await. It includes only this authorized page,
        // never live-embed contents or the original multi-page PDF as a result.
        final snapshot = PdfPageSnapshot.capture(root, node.id,
            data: data,
            sourceNodes: [node],
            sourceBlob: (ref) => root.blobOf(page.notebook, ref),
            linkedTitles: false,
            expandCanvas: true,
            fitPdfToCanvas: true,
            region: region);
        final count = snapshotSheetCount(snapshot);
        if (sheet >= count) {
          throw FormatException('sheet must be 0..${count - 1}.');
        }
        if (png == null) {
          final task = _renderQueue.then((_) async {
            check(page);
            return renderSheet(snapshot, sheet, size);
          });
          _renderQueue = task.then<void>((_) {}, onError: (Object _) {});
          png = await task;
          check(page);
          if (png.length <= 12 << 20) {
            _images[key] = png;
            _imageBytes += png.length;
            while (_imageBytes > 12 << 20 || _images.length > 6) {
              _imageBytes -= _images.remove(_images.keys.first)!.length;
            }
          }
        }
        check(page);
        return {
          'content': [
            {
              'type': 'text',
              'text': jsonEncode({
                'pageId': node.id,
                'notebookId': page.notebook,
                'revision': revision,
                'sheet': sheet,
                'totalSheets': count,
                'nextSheet': sheet + 1 < count ? sheet + 1 : null,
                'contentBounds': {
                  'x': snapshot.contentBounds.left,
                  'y': snapshot.contentBounds.top,
                  'width': snapshot.contentBounds.width,
                  'height': snapshot.contentBounds.height
                },
                'note': 'Page image includes handwriting and annotations. '
                    'For small details request a crop with x/y/width/height in page coordinates. '
                    'Linked pages and video/file contents are not expanded.'
              })
            },
            {
              'type': 'image',
              'mimeType': 'image/png',
              'data': base64Encode(png)
            },
          ]
        };
      case 'list_flashcards':
      case 'read_flashcard_deck':
      case 'create_flashcard_folder':
      case 'create_flashcard_deck':
      case 'edit_flashcards':
        return _text(_flashcards.run(name, args));
      default:
        throw const FormatException('Unknown tool.');
    }
  }

  String _applyEdit(_Page page, PageData data, List<Block> changed,
      {Uint8List? sourcePdf}) {
    final key = (page.notebook, page.node.id);
    final previous = jsonEncode([for (final b in data.blocks) b.toJson()]);
    root.writeLearningPage(
        page.notebook, page.node.id, PageData(changed, data.props),
        sourcePdf: sourcePdf);
    _undo.remove(key);
    final written = _revision(page.node, _data(page));
    if (previous.length <= 1 << 20) {
      _undo[key] = (before: previous, after: written);
      if (_undo.length > 8) _undo.remove(_undo.keys.first);
    }
    return written;
  }

  String? undoSnapshotOnOpen(String nb, String id, PageData data) {
    final last = _undo[(nb, id)];
    if (last == null || !running) return null;
    try {
      final page = _page(nb, id);
      if (last.after == _revision(page.node, data)) {
        return '{"page":${jsonEncode(data.props.toJson())},"blocks":${last.before}}';
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  Future<void> stop() async {
    _generation++;
    running = false;
    final server = _server;
    _server = null;
    _images.clear();
    _imageBytes = 0;
    _undo.clear();
    await server?.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }

  static List<Map<String, dynamic>> get tools => [
        _tool('get_context',
            'List notebooks and identify the current page if accessible.', {}),
        _tool('get_openote_guide', 'Read the Openote editing and study skill.',
            {}),
        _tool('list_sections', 'List accessible sections in a notebook.',
            {'notebookId': _string},
            required: ['notebookId']),
        _tool(
            'create_notebook',
            'Create a notebook, its first section and page. Returns IDs and revision.',
            {'title': _string, 'sectionTitle': _string, 'pageTitle': _string},
            required: ['title', 'pageTitle'],
            writes: true),
        _tool('create_page', 'Create a blank page in an accessible section.',
            {'notebookId': _string, 'sectionId': _string, 'title': _string},
            required: ['notebookId', 'sectionId', 'title'], writes: true),
        _tool('list_blocks',
            'Read block IDs, types, positions and editable fields.', {
          'notebookId': _string,
          'pageId': _string,
          'offset': _int,
          'limit': _int
        }),
        _tool(
            'edit_page',
            'Apply one undoable batch of block edits. See get_openote_guide.',
            {
              'notebookId': _string,
              'pageId': _string,
              'expectedRevision': _string,
              'operations': {
                'type': 'array',
                'minItems': 1,
                'maxItems': 30,
                'items': {'type': 'object'}
              }
            },
            required: [
              'notebookId',
              'pageId',
              'expectedRevision',
              'operations'
            ],
            writes: true,
            destructive: true),
        _tool(
            'import_pdf',
            'Add a PDF as printable pages to an Openote canvas.',
            {
              'notebookId': _string,
              'pageId': _string,
              'expectedRevision': _string,
              'pdfBase64': _string,
              'x': _int,
              'y': _int,
              'width': _int
            },
            required: ['notebookId', 'pageId', 'expectedRevision', 'pdfBase64'],
            writes: true),
        _tool(
            'undo_page_edit',
            'Undo the latest reversible MCP block edit on this page.',
            {
              'notebookId': _string,
              'pageId': _string,
              'expectedRevision': _string
            },
            required: ['notebookId', 'pageId', 'expectedRevision'],
            writes: true),
        _tool(
            'list_flashcards',
            'List flashcard folders and card sets as a tree (notebook > folder > '
                'set, with card_count). No card contents; use read_flashcard_deck.',
            {'notebook_id': _string}),
        _tool('read_flashcard_deck',
            'Read the name, path and cards (id, front, back) of one card set.',
            {'deck_id': _string},
            required: ['deck_id']),
        _tool(
            'create_flashcard_folder',
            'Create a flashcard folder in a notebook, optionally inside another folder.',
            {'notebook_id': _string, 'parent_id': _string, 'name': _string},
            required: ['notebook_id', 'name'],
            writes: true),
        _tool(
            'create_flashcard_deck',
            'Create a card set, optionally with its cards in the same call. '
                'See get_openote_guide.',
            {
              'notebook_id': _string,
              'parent_id': _string,
              'name': _string,
              'cards': _cardList
            },
            required: ['notebook_id', 'name'],
            writes: true),
        _tool(
            'edit_flashcards',
            'Add, update and delete cards of a card set in one all-or-nothing '
                'call. Identical front/back pairs are skipped when adding.',
            {
              'deck_id': _string,
              'add': _cardList,
              'update': {
                'type': 'array',
                'items': {'type': 'object'}
              },
              'delete': {
                'type': 'array',
                'items': {'type': 'string'}
              }
            },
            required: ['deck_id'],
            writes: true,
            destructive: true),
        _tool('list_pages',
            'List accessible pages. Set previews false when looking up IDs.', {
          'notebookId': _string,
          'offset': _int,
          'limit': _int,
          'previews': {'type': 'boolean'}
        }),
        _tool(
            'search_pages',
            'Search shared page titles and typed/PDF text. '
                'Continue with nextOffset; cannot search handwriting.',
            {'notebookId': _string, 'query': _string, 'offset': _int},
            required: ['query']),
        _tool(
            'read_page',
            'Read text, LaTeX, tables and extracted PDF text. '
                'Use blockId for one block and ifRevision with its textRevision. Follow nextOffset.',
            {
              'notebookId': _string,
              'pageId': _string,
              'offset': _int,
              'maxChars': _int,
              'ifRevision': _string,
              'blockId': _string,
            }),
        _tool(
            'read_pdf_region',
            'Read positioned text in one PDF block crop using canvas coordinates. '
                'If needsImage, request the same crop with read_page_image.',
            {
              'notebookId': _string,
              'pageId': _string,
              'blockId': _string,
              'x': _int,
              'y': _int,
              'width': _int,
              'height': _int
            },
            required: [
              'notebookId',
              'pageId',
              'blockId',
              'x',
              'y',
              'width',
              'height'
            ]),
        _tool(
            'read_page_image',
            'Read one image sheet of a shared page, including '
                'handwriting, pictures and PDF annotations. Follow nextSheet. '
                'Defaults to current page, sheet 0. Increase maxDimension if needed. '
                'For detail, supply x, y, width and height together (page coordinates), '
                'without sheet; use contentBounds from the image response.',
            {
              'notebookId': _string,
              'pageId': _string,
              'sheet': _int,
              'maxDimension': _int,
              'x': _int,
              'y': _int,
              'width': _int,
              'height': _int
            }),
      ];
  static const _cardList = {
    'type': 'array',
    'items': {'type': 'object'}
  };
  static const _int = {'type': 'integer'};
  static const _string = {'type': 'string'};
  static Map<String, dynamic> _tool(
          String name, String description, Map<String, dynamic> properties,
          {List<String> required = const [],
          bool writes = false,
          bool destructive = false}) =>
      {
        'name': name,
        'description': description,
        'inputSchema': {
          'type': 'object',
          'properties': properties,
          'required': required,
          'additionalProperties': false
        },
        'annotations': {
          'readOnlyHint': !writes,
          'destructiveHint': destructive,
          'idempotentHint': !writes,
          'openWorldHint': false
        },
      };
}

String _short(String text, int limit) =>
    text.length <= limit ? text : '${text.substring(0, limit)}…';

bool _visual(List<Block> blocks) => blocks.any((b) =>
    [BlockType.ink, BlockType.image, BlockType.graph, BlockType.embed]
        .contains(b.type) ||
    (b.content['text'] is String &&
        (b.content['text'] as String).contains('![')));

/// Deliberately project readable content, never stroke arrays, blobs, unknown
/// metadata or arbitrary local file paths into the language model's context.
String learningPageText(String title, List<Block> blocks) {
  final out = title.isEmpty ? StringBuffer() : StringBuffer('# $title\n\n');
  final sorted = [...blocks]
    ..sort((a, b) => a.y == b.y ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  for (final b in sorted) {
    final c = b.content;
    switch (b.type) {
      case BlockType.text:
        out.writeln(c['text'] ?? '');
      case BlockType.code:
        out.writeln('```\n${c['source'] ?? c['text'] ?? ''}\n```');
      case BlockType.math:
      case BlockType.graph:
      case BlockType.substitute:
        out.writeln('LaTeX: ${c['latex'] ?? ''}');
        if (c['value'] != null) out.writeln('Value: ${c['value']}');
      case BlockType.table:
        out.writeln(tableToMarkdown(c['cells']));
      case BlockType.image:
        out.writeln('[Image/PDF: use read_page_image]');
        if (c['sourceText'] is String) out.writeln(c['sourceText']);
      case BlockType.ink:
        out.writeln('[Handwriting/drawing: use read_page_image]');
      case BlockType.flashcard:
        out.writeln("Question: ${c['front'] ?? ''}");
        out.writeln("Answer: ${c['back'] ?? ''}");
      case BlockType.board:
        final columns = c['columns'];
        if (columns is List) {
          for (final column in columns.whereType<Map>()) {
            out.writeln('## ${column['title'] ?? ''}');
            for (final card in (column['cards'] as List? ?? [])) {
              out.writeln('- $card');
            }
          }
        }
      case BlockType.embed:
        out.writeln('[Linked page: contents are not included]');
      case BlockType.file:
        out.writeln('[Attached file/video: contents are not included]');
      case BlockType.frame:
        if (c['title'] is String) out.writeln(c['title']);
      default:
        out.writeln('[Unsupported block: contents are not included]');
    }
    out.writeln();
  }
  return out.toString();
}

/// Render through the existing vector exporter, with a hard pixel bound.
/// No screenshot, focus change, selection change or page navigation required.
Future<Uint8List> renderLearningSheet(
    PdfPageSnapshot snapshot, int sheet, int maxDimension) async {
  final bytes = await buildSnapshotPdf(snapshot,
      title: snapshot.node(snapshot.pageId)?.title ?? '', sheetIndex: sheet);
  final pdf = await PdfRuntime.open(bytes, 'openote-learning');
  try {
    final page = pdf.pages.single;
    final scale = maxDimension / math.max(page.width, page.height);
    final image = await renderPdfPageToPng(page, scale: scale);
    if (image == null) {
      throw const FormatException('Page image could not be rendered.');
    }
    return image.png;
  } finally {
    await pdf.dispose();
  }
}
