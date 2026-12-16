import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/store/notebook_writer.dart' show sha256Hex;
import 'package:openote/sync/sync_api.dart';

/// Talks to the real Rust server when it has been built
/// (`cargo build` in rust/onote_server); skipped otherwise.
void main() {
  final exe = File(
      '../rust/onote_server/target/debug/onote-server${Platform.isWindows ? '.exe' : ''}');
  Process? server;
  late Directory data;
  late String url;

  setUpAll(() async {
    if (!exe.existsSync()) return;
    data = Directory.systemTemp.createTempSync('onote_server_e2e_');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    url = 'http://127.0.0.1:$port';
    server = await Process.start(exe.path, [], environment: {
      'ONOTE_DATA_DIR': '${data.path}/data',
      'ONOTE_BACKUP_DIR': '${data.path}/backups',
      'PORT': '$port',
      'ONOTE_ADMIN_USER': 'daniel',
      'ONOTE_ADMIN_PASSWORD': 'a long test password',
      'ONOTE_BACKUP_TIME': 'off',
    });
    for (var i = 0; i < 50; i++) {
      try {
        await SyncApi(url).health();
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    fail('server did not start');
  });

  tearDownAll(() {
    server?.kill();
    if (server != null) {
      try {
        data.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('sign in, push, pull, files and conflicts against the real server', () async {
    if (server == null) return markTestSkipped('server not built');
    final api = SyncApi(url);
    await expectLater(api.login('daniel', 'wrong password!!'),
        throwsA(isA<SyncApiException>().having((e) => e.code, 'code', 'bad_login')));
    final login = await api.login('daniel', 'a long test password');
    expect(login.admin, isTrue);

    final first = await api.push([(notebook: 'nb1', kind: 'page', id: 'p1', base: null, data: '{"v":1}')]);
    final h1 = first.single.hash!;
    final feed = await api.changes(0);
    expect(feed.items.single.data, '{"v":1}');

    await api.push([(notebook: 'nb1', kind: 'page', id: 'p1', base: h1, data: '{"v":2}')]);
    final stale = await api.push([(notebook: 'nb1', kind: 'page', id: 'p1', base: h1, data: '{"v":3}')]);
    expect(stale.single.conflict, isTrue);
    expect(stale.single.current!.data, '{"v":2}');
    expect(await api.version('nb1', 'page', 'p1', h1), '{"v":1}');

    final bytes = Uint8List.fromList(utf8.encode('a picture'));
    final hash = sha256Hex(bytes);
    expect(await api.missingBlobs([hash]), [hash]);
    await api.putBlob(hash, bytes);
    expect(await api.missingBlobs([hash]), isEmpty);
    expect(await api.getBlob(hash), bytes);

    await api.logout();
    await expectLater(api.changes(0),
        throwsA(isA<SyncApiException>().having((e) => e.signedOut, 'signedOut', isTrue)));
  });
}
