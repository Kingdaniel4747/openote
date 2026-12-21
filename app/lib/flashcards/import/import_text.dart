// Card import from our own JSON format (`cards` with `front`/`back`, optionally
// in a Markdown code fence): chatbot-prompt result or deck export. Other
// formats are converted by an AI. Errors are StudyExceptions with English keys
// (German in app_strings.dart); nothing is dropped silently.
import 'dart:convert';

import '../learning.dart';

class ImportCard {
  ImportCard(this.front, this.back);
  String front, back;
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

/// Parses pasted or loaded JSON into validated cards.
List<ImportCard> parseImport(String text) {
  final source = text.trim();
  if (source.isEmpty) {
    throw const StudyException('At least one card is required.');
  }
  final cards = _parseJsonCards(source);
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
    final args = <String, Object>{'n': i + 1};
    if (c.front.isEmpty || c.back.isEmpty) {
      throw StudyException(
          'Card {n}: front and back must both contain text.', args);
    }
    if (c.front.length > 2000 || c.back.length > 2000) {
      throw StudyException(
          'Card {n}: a side may contain at most 2,000 characters.', args);
    }
  }
}
