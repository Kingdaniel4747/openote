import 'dart:typed_data';

import 'package:super_clipboard/super_clipboard.dart' show CustomValueFormat;

import '../markdown/md_syntax.dart';
import '../model/models.dart';

/// Identifies an Openote copy without putting the notebook data on the OS clipboard.
const blockClipboardFormat = CustomValueFormat<Uint8List>(
    applicationId: 'io.openote.block-clipboard');

/// What copied blocks put on the system clipboard (C9, C10): their Markdown
/// as plain text, so another Openote box takes them as written, and HTML, so
/// Word and Google Docs take them formatted. Blocks without words (ink,
/// pictures) add nothing; both are empty when nothing had words.
({String plain, String html}) blocksForClipboard(Iterable<Block> blocks) {
  final ordered = blocks.toList()
    ..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
  final plain = <String>[];
  final html = StringBuffer();
  for (final b in ordered) {
    switch (b.type) {
      case BlockType.text:
        final t = (b.content['text'] as String? ?? '').trimRight();
        if (t.isEmpty) continue;
        plain.add(t);
        html.write(_textHtml(t));
      case BlockType.code:
        final t = b.content['source'] as String? ?? '';
        if (t.isEmpty) continue;
        plain.add('```\n$t\n```');
        html.write('<pre><code>${_esc(t)}</code></pre>');
      case BlockType.math:
        final t = b.content['latex'] as String? ?? '';
        if (t.isEmpty) continue;
        plain.add('\$\$$t\$\$');
        html.write('<p>${_esc(t)}</p>');
      case BlockType.table:
        final rows = [
          for (final r in (b.content['cells'] as List? ?? const []))
            [for (final c in r as List) '$c']
        ];
        if (rows.isEmpty) continue;
        plain.add(rows.map((r) => r.join('\t')).join('\n'));
        html.write('<table border="1" style="border-collapse:collapse">');
        for (var i = 0; i < rows.length; i++) {
          final tag = i == 0 ? 'th' : 'td';
          html.write('<tr>');
          for (final c in rows[i]) {
            html.write('<$tag>${_inline(c)}</$tag>');
          }
          html.write('</tr>');
        }
        html.write('</table>');
      default:
        continue;
    }
  }
  return (plain: plain.join('\n\n'), html: html.toString());
}

final _heading = RegExp(r'^(#{1,6}) (.*)$');
final _bullet = RegExp(r'^\s*[-*+] (?:\[[ xX]\] )?(.*)$');
final _numbered = RegExp(r'^\s*\d+[.)] (.*)$');

String _textHtml(String text) {
  final out = StringBuffer();
  String? list; // 'ul' or 'ol' while inside one
  void close() {
    if (list != null) out.write('</$list>');
    list = null;
  }

  for (final line in text.split('\n')) {
    final h = _heading.firstMatch(line);
    final ul = _bullet.firstMatch(line);
    final ol = ul == null ? _numbered.firstMatch(line) : null;
    final item = ul ?? ol;
    if (item != null) {
      final want = ul != null ? 'ul' : 'ol';
      if (list != want) {
        close();
        out.write('<$want>');
        list = want;
      }
      out.write('<li>${_inline(item.group(1)!)}</li>');
      continue;
    }
    close();
    if (h != null) {
      final n = h.group(1)!.length;
      out.write('<h$n>${_inline(h.group(2)!)}</h$n>');
    } else if (line.trim().isNotEmpty) {
      out.write('<p>${_inline(line)}</p>');
    }
  }
  close();
  return out.toString();
}

String _inline(String s) {
  final out = StringBuffer();
  var last = 0;
  for (final m in mdInlineRe.allMatches(s)) {
    out.write(_esc(s.substring(last, m.start)));
    final c = classifyInline(m);
    final inner = _inline(c.inner);
    out.write(switch (c.kind) {
      MdInline.bold => '<b>$inner</b>',
      MdInline.italic => '<i>$inner</i>',
      MdInline.boldItalic => '<b><i>$inner</i></b>',
      MdInline.underline => '<u>$inner</u>',
      MdInline.strike => '<s>$inner</s>',
      MdInline.code => '<code>${_esc(c.inner)}</code>',
      MdInline.highlight => '<mark>$inner</mark>',
      MdInline.subscript => '<sub>$inner</sub>',
      MdInline.superscript => '<sup>$inner</sup>',
      MdInline.highlightColour => '<mark style="background:#${c.target!.substring(0, 6)}">$inner</mark>',
      MdInline.colour => '<span style="color:#${c.target!.substring(0, 6)}">$inner</span>',
      MdInline.extLink => '<a href="${_esc(c.target!)}">${_esc(c.label!)}</a>',
      MdInline.wikiLink => _esc(c.label!),
      _ => _esc(s.substring(m.start, m.end)),
    });
    last = m.end;
  }
  out.write(_esc(s.substring(last)));
  return out.toString();
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
