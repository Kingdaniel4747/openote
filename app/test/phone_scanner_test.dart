import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:openote/api/scanner_import.dart';
import 'package:openote/api/scanner_receiver.dart';
import 'package:openote/model/models.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  for (final horizontal in [false, true]) {
    test(
        'concurrent phone scans append to the existing PDF row (horizontal: $horizontal)',
        () async {
      if (!initSqliteForTests()) return markTestSkipped('sqlite unavailable');
      final temporary =
          Directory.systemTemp.createTempSync('onote_scan_batch_');
      final repo = await Repository.openAt(temporary);
      final notebook = await repo.createNotebook('Scans');
      final app = AppState(repo)..notebookId = notebook.id;
      app.reloadNodes();
      final page = app.nodes.firstWhere((n) => n.kind == NodeKind.page);
      final originals = [
        for (var i = 0; i < 2; i++)
          Block(
            type: BlockType.image,
            x: horizontal ? 44 + i * 336.0 : 44,
            y: horizontal ? 100 : 100 + i * 436.0,
            w: 300,
            h: 400,
            content: {'pdf': 'original', 'page': i},
          )
      ];
      app.importPage(notebook.id, page.id, originals, PageProps());
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
      try {
        // The target is off-screen: each import must read the previous result,
        // not overwrite a stale copy captured by another in-flight scan.
        final inserted = await Future.wait([
          for (var i = 0; i < 3; i++)
            importPhoneScan(app,
                notebookId: notebook.id,
                pageId: page.id,
                bytes: png,
                mime: 'image/png')
        ]);
        final stored = app.readPageOf(notebook.id, page.id).blocks;
        expect(stored, hasLength(5));
        final sequence = [originals.last, ...inserted];
        for (var i = 1; i < sequence.length; i++) {
          final previous = app.blockVisualBounds(sequence[i - 1]);
          final next = app.blockVisualBounds(sequence[i]);
          if (horizontal) {
            expect(next.left, greaterThanOrEqualTo(previous.right + 36));
            expect(next.top, 100);
          } else {
            expect(next.top, greaterThanOrEqualTo(previous.bottom + 36));
          }
          expect(stored.map((b) => b.id), contains(sequence[i].id));
        }
      } finally {
        app.dispose();
        temporary.deleteSync(recursive: true);
      }
    });
  }
  test('the QR URL serves the scanner page only with its token', () async {
    final scannerPage = File('assets/scanner.html').readAsStringSync();
    final receiver = ScannerReceiver(
        scannerPage: scannerPage, onScan: (bytes, mime, name) async {});
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    addTearDown(receiver.stop);
    await receiver.start();

    final uri = receiver.pairingUri(host: InternetAddress.loopbackIPv4.host);
    expect(uri.scheme, 'http');
    expect(uri.path, '/');
    expect(uri.queryParameters, {'t': receiver.token});
    for (final query in ['', 't=wrong', 't=wrong&t=${receiver.token}']) {
      final denied = await (await client.getUrl(uri.replace(query: query))).close();
      expect(denied.statusCode, HttpStatus.unauthorized);
      expect(await denied.transform(utf8.decoder).join(), isNot(contains(scannerPage)));
    }
    final allowed = await (await client.getUrl(uri)).close();
    expect(allowed.statusCode, HttpStatus.ok);
    expect(allowed.headers.contentType?.mimeType, 'text/html');
    expect(allowed.headers.value('Cache-Control'), 'no-store');
    expect(await allowed.transform(utf8.decoder).join(), scannerPage);
  });

  test('receiver accepts only its paired token and forwards image bytes',
      () async {
    Uint8List? received;
    var imported = 0;
    final completed = Completer<void>();
    final receiver = ScannerReceiver(
      scannerPage: File('assets/scanner.html').readAsStringSync(),
      onScan: (bytes, mime, filename) async {
        expect(mime, 'image/jpeg');
        expect(filename, 'page-1.jpg');
        imported++;
        received = bytes;
      },
      onComplete: completed.complete,
    );
    await receiver.start();
    addTearDown(receiver.stop);

    Future<int> send(String token, {String path = '/v1/scan',
        String? uploadId}) async {
      final client = HttpClient();
      try {
        final request = await client.post(
          InternetAddress.loopbackIPv4.host,
          receiver.port!,
          path,
        );
        request.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
          ..contentType = ContentType('image', 'jpeg')
          ..set('x-openote-filename', 'page-1.jpg');
        if (uploadId != null) request.headers.set('x-openote-upload-id', uploadId);
        if (path == '/v1/scan') request.add(const [1, 2, 3, 4]);
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    expect(await send('wrong'), HttpStatus.unauthorized);
    expect(received, isNull);
    expect(await send(receiver.token, uploadId: '0123456789abcdef01234567'),
        HttpStatus.created);
    expect(await send(receiver.token, uploadId: '0123456789abcdef01234567'),
        HttpStatus.created);
    expect(imported, 1);
    expect(received, Uint8List.fromList(const [1, 2, 3, 4]));
    expect(await send(receiver.token, path: '/v1/complete'), HttpStatus.ok);
    await completed.future.timeout(const Duration(seconds: 1));
  });

  test('receiver rejects large declared and streaming uploads', () async {
    final receiver = ScannerReceiver(
      scannerPage: '',
      onScan: (bytes, mime, filename) async => fail('Oversized upload accepted'),
    );
    await receiver.start();
    addTearDown(receiver.stop);

    Future<String> send({required bool chunked}) async {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, receiver.port!);
      try {
        final response = socket.cast<List<int>>().transform(ascii.decoder).join();
        socket.write('POST /v1/scan HTTP/1.1\r\n'
            'Host: localhost\r\n'
            'Authorization: Bearer ${receiver.token}\r\n'
            'Content-Type: image/png\r\n'
            'Connection: close\r\n');
        if (chunked) {
          socket.write('Transfer-Encoding: chunked\r\n\r\n');
          final chunk = Uint8List(1024 * 1024);
          for (var i = 0; i < ScannerReceiver.maxScanBytes ~/ chunk.length; i++) {
            socket.write('100000\r\n');
            socket.add(chunk);
            socket.write('\r\n');
            await socket.flush();
          }
          socket.write('1\r\nx\r\n0\r\n\r\n');
          await socket.flush();
        } else {
          socket.write('Content-Length: ${ScannerReceiver.maxScanBytes + 1}\r\n\r\n');
          await socket.flush();
        }
        return await response.timeout(const Duration(seconds: 5));
      } finally {
        socket.destroy();
      }
    }

    expect(await send(chunked: false), startsWith('HTTP/1.1 413'));
    expect(await send(chunked: true), startsWith('HTTP/1.1 413'));
  });

  test('a received scan is stored inside the selected notebook page', () async {
    if (!initSqliteForTests()) return markTestSkipped('sqlite unavailable');
    final temporary = Directory.systemTemp.createTempSync('onote_phone_scan_');
    final repository = await Repository.openAt(temporary);
    final notebook = await repository.createNotebook('School');
    final app = AppState(repository)
      ..notebookId = notebook.id
      ..spellCheckEnabled = false;
    app.reloadNodes();
    final page = app.nodes.firstWhere((node) => node.kind == NodeKind.page);

    try {
      final inserted = await importPhoneScan(
        app,
        notebookId: notebook.id,
        pageId: page.id,
        bytes: Uint8List.fromList(const [10, 20, 30]),
        mime: 'image/jpeg',
      );
      final stored = app.readPageOf(notebook.id, page.id);
      expect(stored.blocks.map((block) => block.id), contains(inserted.id));
      expect(inserted.type, BlockType.image);
      expect(inserted.content['source'], 'phone-scan');
      final hash = (inserted.content['blob'] as String).substring(7);
      expect(repository.getBlob(notebook.id, hash), const [10, 20, 30]);
    } finally {
      app.dispose();
      try {
        temporary.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('a phone PDF does not change a different open page', () async {
    if (!initSqliteForTests()) return markTestSkipped('sqlite unavailable');
    final temporary = Directory.systemTemp.createTempSync('onote_scan_pdf_target_');
    final repo = await Repository.openAt(temporary);
    final notebook = await repo.createNotebook('School');
    final app = AppState(repo)..notebookId = notebook.id;
    addTearDown(() {
      app.dispose();
      repo.dispose();
      temporary.deleteSync(recursive: true);
    });
    app.reloadNodes();
    final paired = app.nodes.firstWhere((node) => node.kind == NodeKind.page);
    await app.selectPage(paired.id);
    await app.addPage();
    final current = app.pageId;
    expect(current, isNot(paired.id));
    app.pageProps.layout = 'pdf';

    await expectLater(
      importScannerUpload(app, notebookId: notebook.id, pageId: paired.id,
          bytes: Uint8List(0), mime: 'application/pdf', filename: 'sheet.pdf'),
      throwsStateError,
    );
    expect(app.pageId, current);
    expect(app.pageProps.pdfOnly, isTrue);
    expect(app.blocks, isEmpty);
    expect(app.readPageOf(notebook.id, paired.id).blocks, isEmpty);
  });

  test('phone pages form one aligned stack with equal gaps', () async {
    if (!initSqliteForTests()) return markTestSkipped('sqlite unavailable');
    final temporary = Directory.systemTemp.createTempSync('onote_scan_stack_');
    final repository = await Repository.openAt(temporary);
    final notebook = await repository.createNotebook('Stack');
    final app = AppState(repository)
      ..notebookId = notebook.id
      ..spellCheckEnabled = false;
    app.reloadNodes();
    final page = app.nodes.firstWhere((node) => node.kind == NodeKind.page);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );

    try {
      final first = await importPhoneScan(
        app,
        notebookId: notebook.id,
        pageId: page.id,
        bytes: png,
        mime: 'image/png',
      );
      final second = await importPhoneScan(
        app,
        notebookId: notebook.id,
        pageId: page.id,
        bytes: png,
        mime: 'image/png',
      );
      expect(first.h, isNotNull);
      expect(second.x, first.x);
      expect(second.w, first.w);
      expect(second.y, closeTo(first.y + first.h! + 36, .01));
    } finally {
      app.dispose();
      try {
        temporary.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
