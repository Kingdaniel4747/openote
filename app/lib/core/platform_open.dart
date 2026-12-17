import 'dart:io';

import 'system_open_native.dart' if (dart.library.js_interop) 'system_open_web.dart';


/// Hand a URL or a file to the operating system's default handler.
///
/// Deliberately dependency-free (no `url_launcher`): each desktop platform has
/// a one-line way to do this, and none of them needs a shell.
///
/// **That last part is the security property.** The targets that reach here
/// include URLs taken from *note text*, and note text is untrusted — an
/// imported OneNote page or a shared notebook can contain anything a stranger
/// wrote. So the rule is: the target is always passed as **one parameter to a
/// program**, never as a fragment of a command line that something else will
/// re-parse.
///
/// Used by external links in note text (TEXT-1) and by "open" on a file
/// attachment (MEDIA-2).
abstract final class PlatformOpen {
  /// Schemes we are willing to hand to the OS from *note content*.
  ///
  /// An allow-list, not a deny-list, for the reason above. In particular
  /// `file:` is excluded: a link in a note must not be able to launch a local
  /// executable.
  static const _allowedSchemes = {'http', 'https', 'mailto'};

  /// True when [raw] is a link we will open. Anything else is rendered as plain
  /// text rather than silently doing nothing.
  static bool isOpenableUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
        uri.hasScheme &&
        _allowedSchemes.contains(uri.scheme.toLowerCase());
  }

  /// Open an external URL. Returns false if the scheme isn't allowed or the
  /// platform call failed — callers surface that rather than failing silently.
  static Future<bool> url(String raw) async {
    final trimmed = raw.trim();
    if (!isOpenableUrl(trimmed)) return false;
    return _handOff(trimmed);
  }

  /// Extensions that run code rather than open in a viewer.
  ///
  /// Not an attempt at antivirus — it is the list a person would want to be
  /// asked about. Openote's own threat model says a shared or imported notebook
  /// "can contain anything a stranger wrote", and group notebooks over a shared
  /// folder are a shipped feature, so an attachment named `invoice.pdf.exe` is
  /// a thing a real notebook can carry. `safeFilename` scrubs path characters
  /// but deliberately keeps the extension, because the extension is what makes
  /// the file open in the right application.
  ///
  /// Double extensions are covered because only the LAST one decides what
  /// Windows runs.
  static const _executableExtensions = {
    '.exe', '.com', '.scr', '.pif', '.bat', '.cmd', '.msi', '.msp', '.cpl',
    '.jar', '.vbs', '.vbe', '.js', '.jse', '.wsf', '.wsh', '.ps1', '.psm1',
    '.reg', '.lnk', '.url', '.hta', '.sh', '.bash', '.zsh', '.command',
    '.app', '.dmg', '.pkg', '.deb', '.rpm', '.appimage', '.run', '.bin',
  };

  /// True when opening [name] would run something rather than show something.
  /// Callers ask the user first (style guide §7h).
  static bool isExecutableName(String name) {
    final n = name.trim().toLowerCase();
    final dot = n.lastIndexOf('.');
    return dot > 0 && _executableExtensions.contains(n.substring(dot));
  }

  /// Open a local file with whatever application owns its type.
  static Future<bool> file(String path) async {
    if (!File(path).existsSync()) return false;
    return _handOff(path);
  }

  static Future<bool> directory(String path) async {
    if (!await Directory(path).exists()) return false;
    return _handOff(path);
  }

  static Future<bool> _handOff(String target) => handOffToSystem(target);
}
