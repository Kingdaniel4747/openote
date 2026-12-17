/// Browser half of [PlatformOpen]'s hand-off: a link opens in a new tab. A
/// local file or folder does not exist here, so those report failure.
library;

import 'package:web/web.dart' as web;

Future<bool> handOffToSystem(String target) async {
  final uri = Uri.tryParse(target);
  if (uri == null || !uri.hasScheme) return false;
  web.window.open(target, '_blank', 'noopener');
  return true;
}
