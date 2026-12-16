import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A refusal from the server with its machine-readable code
/// (`bad_login`, `code_required`, `locked`, `signed_out`, …).
class SyncApiException implements Exception {
  SyncApiException(this.status, this.code, this.message);
  final int status;
  final String code;
  final String message;
  bool get signedOut => code == 'signed_out';
  @override
  String toString() => message;
}

typedef RemoteItem = ({
  int rev,
  String notebook,
  String kind,
  String id,
  String hash,
  String? data,
});

/// An account as the admin sees it.
typedef ServerUser = ({String name, bool admin, bool totp});

typedef PushItem = ({
  String notebook,
  String kind,
  String id,
  String? base,
  String? data,
});

/// Result per pushed item: `hash` set when stored, `conflict` when the server
/// moved on (its current version is then in `current`).
typedef PushResult = ({String? hash, bool conflict, RemoteItem? current, String? error});

/// The sync server's HTTP API (see rust/onote_server/src/api.rs).
class SyncApi {
  SyncApi(String url, {this.token, HttpClient? client})
      : base = Uri.parse(url.trim().replaceFirst(RegExp(r'/+$'), '')),
        _client = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 10));

  final Uri base;
  String? token;
  final HttpClient _client;

  static const timeout = Duration(seconds: 60);

  void close() => _client.close(force: true);

  Uri _uri(String path, [Map<String, String>? query]) =>
      base.replace(path: '${base.path}$path', queryParameters: query);

  Future<HttpClientResponse> _send(String method, String path,
      {Object? json, Uint8List? bytes, Map<String, String>? query}) async {
    final req = await _client.openUrl(method, _uri(path, query)).timeout(timeout);
    if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    if (json != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(json)));
    } else if (bytes != null) {
      req.headers.contentType = ContentType.binary;
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close().timeout(timeout);
    if (res.statusCode >= 400) {
      final text = await utf8.decodeStream(res).timeout(timeout);
      var code = 'http_${res.statusCode}', message = 'Server error ${res.statusCode}.';
      try {
        final body = jsonDecode(text) as Map;
        code = body['error'] as String? ?? code;
        message = body['message'] as String? ?? message;
      } catch (_) {}
      throw SyncApiException(res.statusCode, code, message);
    }
    return res;
  }

  Future<Map<String, dynamic>> _json(String method, String path,
      {Object? json, Map<String, String>? query}) async {
    final res = await _send(method, path, json: json, query: query);
    final text = await utf8.decodeStream(res).timeout(timeout);
    return text.isEmpty ? {} : jsonDecode(text) as Map<String, dynamic>;
  }

  Future<void> health() async {
    final body = await _json('GET', '/api/health');
    if (body['api'] != 1) {
      throw SyncApiException(0, 'incompatible', 'This server does not speak the Openote sync protocol.');
    }
  }

  /// Signs in and keeps the token. Returns whether this account is admin.
  Future<({String token, String user, bool admin, bool totp})> login(
      String user, String password, {String? code}) async {
    final body = await _json('POST', '/api/v1/login',
        json: {'user': user, 'password': password, if (code != null) 'code': code});
    token = body['token'] as String;
    return (
      token: token!,
      user: body['user'] as String,
      admin: body['admin'] == true,
      totp: body['totp'] == true,
    );
  }

  Future<void> logout() async {
    try {
      await _json('POST', '/api/v1/logout');
    } finally {
      token = null;
    }
  }

  Future<Map<String, dynamic>> me() => _json('GET', '/api/v1/me');

  Future<({String secret, String uri})> beginTotp() async {
    final body = await _json('POST', '/api/v1/totp/setup');
    return (secret: body['secret'] as String, uri: body['uri'] as String);
  }

  Future<void> enableTotp(String code) => _json('POST', '/api/v1/totp/enable', json: {'code': code});

  Future<void> disableTotp(String password) =>
      _json('POST', '/api/v1/totp/disable', json: {'password': password});

  Future<List<ServerUser>> users() async {
    final body = await _json('GET', '/api/v1/admin/users');
    return [
      for (final u in body['users'] as List)
        (name: u['name'] as String, admin: u['admin'] == true, totp: u['totp'] == true)
    ];
  }

  Future<void> addUser(String name, String password) =>
      _json('POST', '/api/v1/admin/users', json: {'name': name, 'password': password});

  Future<void> deleteUser(String name) =>
      _json('DELETE', '/api/v1/admin/users/${Uri.encodeComponent(name)}');

  Future<({List<RemoteItem> items, int rev, bool more})> changes(int since) async {
    final body = await _json('GET', '/api/v1/changes', query: {'since': '$since', 'limit': '200'});
    return (
      items: [for (final i in body['items'] as List) _item(i as Map)],
      rev: (body['rev'] as num).toInt(),
      more: body['more'] == true,
    );
  }

  static RemoteItem _item(Map i) => (
        rev: (i['rev'] as num?)?.toInt() ?? 0,
        notebook: i['notebook'] as String,
        kind: i['kind'] as String,
        id: i['id'] as String,
        hash: i['hash'] as String,
        data: i['data'] as String?,
      );

  /// An earlier version (merge ancestor), or null if the server no longer has it.
  Future<String?> version(String notebook, String kind, String id, String hash) async {
    try {
      final body = await _json('GET', '/api/v1/version',
          query: {'notebook': notebook, 'kind': kind, 'id': id, 'hash': hash});
      return body['data'] as String?;
    } on SyncApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<List<PushResult>> push(List<PushItem> items) async {
    final body = await _json('POST', '/api/v1/push', json: {
      'items': [
        for (final i in items)
          {'notebook': i.notebook, 'kind': i.kind, 'id': i.id, 'base': i.base, 'data': i.data}
      ]
    });
    return [
      for (final r in body['results'] as List)
        switch ((r as Map)['status']) {
          'ok' => (hash: r['hash'] as String, conflict: false, current: null, error: null),
          'conflict' => (
              hash: null,
              conflict: true,
              current: r['current'] == null ? null : _item(r['current'] as Map),
              error: null
            ),
          _ => (hash: null, conflict: false, current: null, error: r['error'] as String? ?? 'Rejected.'),
        }
    ];
  }

  Future<List<String>> missingBlobs(List<String> hashes) async {
    final body = await _json('POST', '/api/v1/blobs/missing', json: {'hashes': hashes});
    return [for (final h in body['missing'] as List) h as String];
  }

  Future<void> putBlob(String hash, Uint8List bytes) async {
    final res = await _send('PUT', '/api/v1/blobs/$hash', bytes: bytes);
    await res.drain<void>();
  }

  /// Null when the server does not have this file.
  Future<Uint8List?> getBlob(String hash) async {
    try {
      final res = await _send('GET', '/api/v1/blobs/$hash');
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on SyncApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }
}
