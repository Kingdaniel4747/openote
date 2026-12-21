// Card import from text: JSON (`cards` with `front`/`back`), delimited text
// (Quizlet export, Anki "Notes in Plain Text", CSV/TSV). Port of Vokora's
// shared/import-text.js and parseImport in shared/learning.js. Errors are
// StudyExceptions with English keys (German in app_strings.dart); nothing is
// dropped silently.
import 'dart:convert';

import '../learning.dart';

class ImportCard {
  ImportCard(this.front, this.back, {this.line});
  String front, back;

  /// Source line (text import only), for error messages.
  final int? line;
}

final _headerFront = RegExp(
    r'^(front|term|word|question|vorderseite|begriff|wort|frage)$',
    caseSensitive: false);
final _headerBack = RegExp(
    r'^(back|definition|answer|translation|meaning|rückseite|übersetzung|bedeutung|antwort)$',
    caseSensitive: false);
const _separators = {
  'tab': '\t',
  'comma': ',',
  'semicolon': ';',
  'pipe': '|',
  'space': ' ',
  'colon': ':',
};

typedef Field = ({String value, bool quoted});

/// Splits [text] into rows of fields. Quoted fields may contain the
/// separator, quotes ("") and line breaks.
List<List<Field>> splitDelimited(String text, String separator) {
  final rows = <List<Field>>[];
  var row = <Field>[];
  final field = StringBuffer();
  var quoted = false, wasQuoted = false;
  void end() {
    row.add((value: field.toString(), quoted: wasQuoted));
    field.clear();
    wasQuoted = false;
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"' && i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else if (c == '"') {
        quoted = false;
      } else {
        field.write(c);
      }
    } else if (c == '"' && field.toString().trim().isEmpty && !wasQuoted) {
      quoted = true;
      wasQuoted = true;
      field.clear();
    } else if (c == separator) {
      end();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      end();
      rows.add(row);
      row = [];
    } else {
      field.write(c);
    }
  }
  if (quoted) {
    throw const StudyException(
        'A quotation mark is not closed. Check the text.');
  }
  end();
  rows.add(row);
  return rows;
}

const _entities = {
  'nbsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
};

String stripHtml(String value) => value
    .replaceAll(RegExp(r'\[sound:[^\]]*\]'), '')
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</(div|p|li)>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAllMapped(RegExp(r'&(#x[0-9a-f]+|#\d+|[a-z]+);', caseSensitive: false),
        (m) {
      final code = m[1]!;
      if (code[0] == '#') {
        final n = code[1].toLowerCase() == 'x'
            ? int.tryParse(code.substring(2), radix: 16)
            : int.tryParse(code.substring(1));
        if (n == null || n < 0 || n > 0x10FFFF) return m[0]!;
        return String.fromCharCode(n);
      }
      return _entities[code.toLowerCase()] ?? m[0]!;
    })
    .replaceAll(RegExp(r'[ \t]+\n'), '\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

final _looksLikeHtml = RegExp(
    r'</?(br|div|p|b|i|u|span|font|li|ul|sup|sub)\b[^>]*>',
    caseSensitive: false);

/// Text with one card per line; Anki `#key:value` headers are honoured.
List<ImportCard> parseDelimited(String text) {
  final lines = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));
  String? separator;
  var html = false, offset = 0;
  final skip = <int>{};
  final header = RegExp(r'^#([a-z ]+):(.*)$', caseSensitive: false);
  while (lines.isNotEmpty && RegExp(r'^#[a-z ]+:', caseSensitive: false).hasMatch(lines.first)) {
    final m = header.firstMatch(lines.removeAt(0))!;
    offset++;
    final name = m[1]!.trim().toLowerCase(), setting = m[2]!.trim();
    if (name == 'separator') {
      separator = _separators[setting.toLowerCase()] ??
          (setting.length == 1 ? setting : null);
    } else if (name == 'html') {
      html = setting.toLowerCase() == 'true';
    } else if (name.endsWith('column') && (int.tryParse(setting) ?? 0) > 0) {
      skip.add(int.parse(setting) - 1);
    }
  }
  final body = lines.join('\n');
  if (separator == null) {
    final filled = lines.where((l) => l.trim().isNotEmpty).toList();
    if (filled.any((l) => l.contains('\t'))) {
      separator = '\t';
    } else {
      for (final candidate in [';', ',']) {
        if (filled.isNotEmpty &&
            filled.every((l) => splitDelimited(l, candidate).first.length > 1)) {
          separator = candidate;
          break;
        }
      }
    }
  }
  if (separator == null) {
    throw const StudyException(
        'No separator found. Put a tab, semicolon or comma between front and back, one card per line.');
  }
  final join = separator == '\t' ? '\n' : '$separator ';
  final cards = <ImportCard>[];
  final rows = splitDelimited(body, separator);
  for (var index = 0; index < rows.length; index++) {
    final fields = <String>[];
    for (var col = 0; col < rows[index].length; col++) {
      if (skip.contains(col)) continue;
      final v = rows[index][col].value;
      fields.add((html || _looksLikeHtml.hasMatch(v) ? stripHtml(v) : v).trim());
    }
    if (!fields.any((f) => f.isNotEmpty)) continue;
    final line = index + 1 + offset;
    if (fields.length < 2) {
      throw StudyException(
          'Line {n}: no separator between front and back.', {'n': line});
    }
    final front = fields.first, rest = fields.skip(1).toList();
    final back = rest.where((f) => f.isNotEmpty).join(join);
    if (cards.isEmpty &&
        _headerFront.hasMatch(front) &&
        _headerBack.hasMatch(rest.first)) {
      continue;
    }
    cards.add(ImportCard(front, back, line: line));
  }
  return cards;
}

List<ImportCard> _parseJsonCards(String source) {
  Object? value;
  try {
    value = jsonDecode(source
        .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*```$'), ''));
  } on FormatException {
    throw const StudyException(
        'This is not valid JSON. Copy the complete code block from the chat.');
  }
  final list = value is Map ? value['cards'] : null;
  if (list is! List || list.isEmpty) {
    throw const StudyException(
        'A “cards” list with at least one card is required.');
  }
  String side(Object? card, String key) =>
      card is Map && card[key] is String ? (card[key] as String).trim() : '';
  return [
    for (final c in list) ImportCard(side(c, 'front'), side(c, 'back')),
  ];
}

/// Parses pasted or loaded text into validated cards.
List<ImportCard> parseImport(String text) {
  final source = text.trim();
  if (source.isEmpty) {
    throw const StudyException('At least one card is required.');
  }
  final cards = RegExp(r'^(```|\{|\[)').hasMatch(source)
      ? _parseJsonCards(source)
      : parseDelimited(source);
  validateCards(cards);
  return cards;
}

/// Same checks Vokora runs after parsing; also used for the edited preview.
void validateCards(List<ImportCard> cards) {
  if (cards.isEmpty) {
    throw const StudyException('At least one card is required.');
  }
  if (cards.length > 5000) {
    throw const StudyException('Please import at most 5,000 cards at once.');
  }
  for (var i = 0; i < cards.length; i++) {
    final c = cards[i];
    final byLine = c.line != null;
    final args = <String, Object>{'n': byLine ? c.line! : i + 1};
    if (c.front.isEmpty || c.back.isEmpty) {
      throw StudyException(
          byLine
              ? 'Line {n}: front and back must both contain text.'
              : 'Card {n}: front and back must both contain text.',
          args);
    }
    if (c.front.length > 2000 || c.back.length > 2000) {
      throw StudyException(
          byLine
              ? 'Line {n}: a side may contain at most 2,000 characters.'
              : 'Card {n}: a side may contain at most 2,000 characters.',
          args);
    }
  }
}
