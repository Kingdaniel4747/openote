import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class HttpTransport {
  Future<({int status, Uint8List body})> request(String method, Uri uri,
      Map<String, String> headers, Uint8List? body) async {
    final h = web.Headers();
    // A file is named by its content hash, so a cached copy is never stale:
    // the browser view reloads pictures from disk instead of the network.
    final file = method == 'GET' && uri.path.contains('/api/v1/blobs/');
    headers.forEach((k, v) => h.set(k, v));
    final res = await web.window
        .fetch(
            uri.toString().toJS,
            web.RequestInit(
                method: method, headers: h,
                body: body?.toJS,
                cache: file ? 'default' : 'no-store'))
        .toDart;
    final bytes = (await res.arrayBuffer().toDart).toDart.asUint8List();
    return (status: res.status, body: bytes);
  }

  void close() {}
}
