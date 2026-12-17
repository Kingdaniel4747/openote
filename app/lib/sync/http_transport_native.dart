import 'dart:io';
import 'dart:typed_data';

class HttpTransport {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);

  Future<({int status, Uint8List body})> request(String method, Uri uri,
      Map<String, String> headers, Uint8List? body) async {
    final req = await _client.openUrl(method, uri);
    headers.forEach(req.headers.set);
    if (body != null) {
      req.contentLength = body.length;
      req.add(body);
    }
    final res = await req.close();
    final out = BytesBuilder(copy: false);
    await for (final chunk in res) {
      out.add(chunk);
    }
    return (status: res.statusCode, body: out.takeBytes());
  }

  void close() => _client.close(force: true);
}
