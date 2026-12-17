import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class HttpTransport {
  Future<({int status, Uint8List body})> request(String method, Uri uri,
      Map<String, String> headers, Uint8List? body) async {
    final h = web.Headers();
    headers.forEach((k, v) => h.set(k, v));
    final res = await web.window
        .fetch(
            uri.toString().toJS,
            web.RequestInit(
                method: method, headers: h, body: body?.toJS, cache: 'no-store'))
        .toDart;
    final bytes = (await res.arrayBuffer().toDart).toDart.asUint8List();
    return (status: res.status, body: bytes);
  }

  void close() {}
}
