import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'http_transport.dart';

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
  SyncApi(String url, {this.token})
      : base = Uri.parse(url.trim().replaceFirst(RegExp(r'/+$'), ''));

  final Uri base;
  String? token;
  final _http = HttpTransport();

  static const timeout = Duration(seconds: 60);

  void close() => _http.close();

  Uri _uri(String path, [Map<String, String>? query]) =>
      base.replace(path: '${base.path}$path', queryParameters: query);

  Future<Uint8List> _send(String method, String path,
      {Object? json, Uint8List? bytes, Map<String, String>? query}) async {
    final headers = <String, String>{
      if (token != null) 'authorization': 'Bearer $token',
      if (json != null) 'content-type': 'application/json',
      if (bytes != null) 'content-type': 'application/octet-stream',
    };
    final body = json != null ? Uint8List.fromList(utf8.encode(jsonEncode(json))) : bytes;
    final res = await _http
        .request(method, _uri(path, query), headers, body)
        .timeout(timeout);
    if (res.status >= 400) {
      var code = 'http_${res.status}', message = 'Server error ${res.status}.';
      try {
        final body = jsonDecode(utf8.decode(res.body)) as Map;
        code = body['error'] as String? ?? code;
        message = body['message'] as String? ?? message;
      } catch (_) {}
      throw SyncApiException(res.status, code, message);
    }
    return res.body;
  }

  Future<Map<String, dynamic>> _json(String method, String path,
      {Object? json, Map<String, String>? query}) async {
    final text = utf8.decode(await _send(method, path, json: json, query: query));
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
    await _send('PUT', '/api/v1/blobs/$hash', bytes: bytes);
  }

  /// Null when the server does not have this file.
  Future<Uint8List?> getBlob(String hash) async {
    try {
      return await _send('GET', '/api/v1/blobs/$hash');
    } on SyncApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }
}
