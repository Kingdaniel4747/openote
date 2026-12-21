// The prompt a user copies into an external chat together with a photo of
// book pages. Verbatim from Vokora's src/api.js (IMPORT_PROMPT_EN / _DE); the
// English text is the key in app_strings.dart, the German one its translation.
const importPromptEn =
    'Carefully read the vocabulary in the attached image. Create one card per entry. Keep every meaning complete and do not invent additions. Output only a copyable JSON code block in this format:\n'
    '{"cards":[{"front":"term in the language you are learning","back":"complete translation"}]}\n'
    'Both sides are complete texts. Commas and multiple words belong to the text. Escape quotation marks and line breaks according to JSON rules. If an entry is illegible, use the visible marker [ILLEGIBLE] in that place instead of guessing. No additional fields or explanations.';

const importPromptDe =
    'Lies die Vokabeln auf dem beigefügten Bild sorgfältig ab. Erstelle eine Karte je Eintrag. Übernimm alle Bedeutungen vollständig und erfinde keine Ergänzungen. Gib ausschließlich einen kopierbaren JSON-Codeblock in diesem Format aus:\n'
    '{"cards":[{"front":"französischer Begriff","back":"vollständige deutsche Übersetzung"}]}\n'
    'Beide Seiten sind vollständige Texte. Kommas und mehrere Wörter gehören zum Text. Escape Anführungszeichen und Zeilenumbrüche nach JSON-Regeln. Wenn ein Eintrag unleserlich ist, verwende an dieser Stelle den sichtbaren Marker [UNLESERLICH], statt etwas zu erraten. Keine zusätzlichen Felder oder Erklärungen.';
