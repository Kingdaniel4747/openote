import 'package:flutter/material.dart';

String tr(BuildContext context, String text) =>
    Localizations.localeOf(context).languageCode == 'de'
        ? (german[text] ?? text)
        : text;

/// Only application labels use this widget. Notebook titles/content stay Text.
class AppText extends StatelessWidget {
  const AppText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
  });
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  @override
  Widget build(BuildContext context) => Text(
        tr(context, text),
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
      );
}

const german = <String, String>{
  'Move to…': 'Verschieben nach …',
  'Moving…': 'Wird verschoben …',
  'Could not move item.': 'Das Element konnte nicht verschoben werden.',
  'Create another notebook to move this group.':
      'Erstelle ein weiteres Notizbuch, um diese Gruppe zu verschieben.',
  'Create another notebook to move this section.':
      'Erstelle ein weiteres Notizbuch, um diese Sektion zu verschieben.',
  'No other sections in this notebook.':
      'Keine andere Sektion in diesem Notizbuch vorhanden.',
  'Delete all handwriting & start over': 'Alles löschen und neu anfangen',
  'Delete all handwriting samples?': 'Alle Schriftproben löschen?',
  'All learned characters and variants on this device will be deleted. Handwriting already inserted into your pages is kept. Setup will start again from the beginning.':
      'Alle eingelernten Zeichen und Varianten auf diesem Gerät werden gelöscht. Bereits auf deinen Seiten eingefügte Handschrift bleibt erhalten. Die Einrichtung beginnt wieder von vorne.',
  'Delete everything & restart': 'Alles löschen und neu anfangen',
  'All characters': 'Alle Zeichen',
  'Tap a character to compare and edit its variants.':
      'Tippe auf ein Zeichen, um seine Varianten zu vergleichen und zu bearbeiten.',
  'Trace the size, keep your own letter shape. The pen button also erases.':
      'Die Vorlage zeigt die Größe. Schreibe deine eigene Form. Die Stifttaste radiert ebenfalls.',
  'Variants': 'Varianten',
  'Variant': 'Variante',
  'New variant': 'Neue Variante',
  'Saved': 'Gespeichert',
  'Save variant': 'Variante speichern',
  'Next': 'Weiter',
  'Finish': 'Fertig',
  'Continue setup': 'Einrichtung fortsetzen',
  'My handwriting · Beta': 'Meine Handschrift · Beta',
  'My handwriting': 'Meine Handschrift',
  'Beta · saved on this device': 'Beta · auf diesem Gerät gespeichert',
  'Set up your handwriting': 'Deine Schrift einrichten',
  'Handwriting setup': 'Handschrift einrichten',
  'Conversion becomes available after all characters are saved.':
      'Nach dem letzten Zeichen wird die Textumwandlung freigeschaltet.',
  'Write this character': 'Schreibe dieses Zeichen',
  'Write another variant': 'Weitere Variante schreiben',
  'Lowercase letters': 'Kleinbuchstaben',
  'Uppercase letters': 'Großbuchstaben',
  'Numbers': 'Zahlen',
  'Punctuation': 'Satz- und Sonderzeichen',
  'Additional character': 'Zusätzliches Zeichen',
  'Write again': 'Noch mal',
  'Saved variants': 'Gespeicherte Varianten',
  'Pen or mouse to write. Finger to scroll.':
      'Stift oder Maus schreiben. Finger scrollt.',
  'Confirm & continue': 'Bestätigen & weiter',
  'Finish setup': 'Einrichtung abschließen',
  'Back to text': 'Zum Text',
  'Your handwriting is ready': 'Deine Handschrift ist bereit',
  'Edit handwriting': 'Schrift bearbeiten',
  'Type here. Your handwriting appears below.':
      'Hier tippen. Deine Handschrift erscheint darunter.',
  'Your text, in your handwriting': 'Dein Text in deiner Handschrift',
  'Preview': 'Vorschau',
  'Size & spacing': 'Größe & Abstände',
  'Inserted as editable pen strokes. Erase, move or write between them.':
      'Wird als Stiftstriche eingefügt. Danach kannst du radieren, verschieben und dazwischenschreiben.',
  'Character': 'Zeichen',
  'variants': 'Varianten',
  'Undo stroke': 'Strich zurücknehmen',
  'Text to write': 'Text zum Umwandeln',
  'Record these missing characters first. Tap a character to learn it:':
      'Diese Zeichen fehlen noch. Tippe auf ein Zeichen, um es einzulernen:',
  'Letter height': 'Schrifthöhe',
  'Line width': 'Zeilenbreite',
  'Word spacing': 'Wortabstand',
  'Line spacing': 'Zeilenabstand',
  'Open an unlocked page to insert handwriting.':
      'Öffne eine entsperrte Seite, um Handschrift einzufügen.',
  'Insert pen strokes': 'Stiftstriche einfügen',
  'Only this page': 'Nur diese Seite',
  'Follows page changes': 'Folgt dem Seitenwechsel',
  'Pages without a passcode': 'Seiten ohne Passcode',
  'Locked window': 'Gesperrtes Seitenfenster',
  'Unlock window': 'Seitenfenster entsperren',
  'Turn off': 'Ausschalten',
  'Whole notebook': 'Ganzes Buch',
  'MCP connection': 'MCP-Verbindung',
  'Connect an MCP client on this device.':
      'Verbinde einen MCP-Client auf diesem Gerät.',
  'MCP is running on this device.': 'MCP läuft auf diesem Gerät.',
  'MCP is starting…': 'MCP wird gestartet…',
  'Your connected client can read and edit unprotected pages. Passcode-protected content stays private.':
      'Dein verbundener Client kann ungeschützte Seiten lesen und bearbeiten. Inhalte mit Passcode bleiben privat.',
  'Copy MCP configuration': 'MCP-Konfiguration kopieren',
  'MCP configuration copied.': 'MCP-Konfiguration kopiert.',
  'MCP could not start. The local port may already be in use.':
      'MCP konnte nicht starten. Der lokale Port wird möglicherweise bereits verwendet.',
  'Rotate': 'Drehen',
  'Arrange selected images and PDFs': 'Ausgewählte Bilder und PDFs anordnen',
  'Arrange': 'Anordnen',
  'Select at least two images or PDFs':
      'Mindestens zwei Bilder oder PDFs auswählen',
  'blank': 'Leer',
  'grid': 'Kariert',
  'dotted': 'Punktiert',
  'ruled': 'Liniert',
  'Arrange vertically': 'Untereinander anordnen',
  'Arrange horizontally': 'Nebeneinander anordnen',
  'View': 'Ansicht',
  'System default': 'Systemstandard',
  'More colours': 'Weitere Farben',
  'Use colour': 'Farbe verwenden',
  'Brightness': 'Helligkeit',
  'Export…': 'Exportieren …',
  'Paragraph style': 'Absatzstil',
  'Normal text': 'Normaler Text',
  'Choose colour': 'Farbe auswählen',
  'Bold': 'Fett',
  'Italic': 'Kursiv',
  'Underline': 'Unterstreichen',
  'Font': 'Schriftart',
  'Click into a text box first': 'Erst in einen Textkasten klicken',
  'Tag this line': 'Diese Zeile markieren',
  'Heading 1': 'Überschrift 1',
  'Quote': 'Zitat',
  'Text size (points)': 'Textgröße (Punkt)',
  'Text colour': 'Textfarbe',
  'Default': 'Standard',
  'To Do': 'Aufgabe',
  'Important': 'Wichtig',
  'Question': 'Frage',
  'Remember': 'Merken',
  'Definition': 'Definition',
  'Idea': 'Idee',
  'Critical': 'Kritisch',
  'Contact': 'Kontakt',
  'Tag': 'Tag',
  'Heading 2': 'Überschrift 2',
  'Heading 3': 'Überschrift 3',
  'Subscript': 'Tiefgestellt',
  'Superscript': 'Hochgestellt',
  'Clear formatting': 'Formatierung löschen',
  'Horizontal line': 'Horizontale Linie',
  'Evaluate': 'Auswerten',
  'Evaluate at a value…': 'Mit eingesetzten Werten auswerten …',
  'Degrees': 'Grad',
  'Radians': 'Bogenmaß',
  'Interface size': 'Größe der Oberfläche',
  'Showing {size}: this window is too small for more.':
      'Anzeige mit {size}. Für mehr ist dieses Fenster zu klein.',
  'Settings': 'Einstellungen',
  'Settings category': 'Einstellungsbereich',
  'Report a bug': 'Fehler melden',
  'You have the latest version.': 'Du verwendest die aktuelle Version.',
  'Storage': 'Speicher',
  'Sections': 'Abschnitte',
  'Automatic': 'Automatisch',
  'Always': 'Immer',
  'Never': 'Nie',
  'Use a finger to draw when no pen is in use.':
      'Zeichne mit dem Finger, solange du keinen Stift verwendest.',
  'Draw with one finger, even when a pen is nearby.':
      'Zeichne mit einem Finger, auch wenn ein Stift in der Nähe ist.',
  'Use a finger to move the page; draw only with your pen.':
      'Verschiebe die Seite mit dem Finger. Zeichne nur mit dem Stift.',
  'Underline possible spelling mistakes. Your text stays unchanged.':
      'Unterstreicht mögliche Rechtschreibfehler. Dein Text bleibt unverändert.',
  'Turn on spell check to check handwriting too.':
      'Schalte die Rechtschreibprüfung ein, um auch Handschrift zu prüfen.',
  'Choose the language and look of your workspace.':
      'Wähle Sprache und Aussehen deiner Arbeitsumgebung.',
  'Set up your pen, touch and writing assistance.':
      'Passe Stift, Touch und Schreibhilfen an deine Arbeitsweise an.',
  'Choose where sections appear and how the page moves.':
      'Lege fest, wo deine Abschnitte stehen und wie sich die Seite bewegt.',
  'Choose how long deleted notes can be restored.':
      'Lege fest, wie lange du gelöschte Notizen wiederherstellen kannst.',
  'Keep Openote up to date or get help.':
      'Halte Openote aktuell oder finde Hilfe.',
  'Language': 'Sprache',
  'System follows the light or dark appearance in Windows.':
      '„System“ übernimmt das helle oder dunkle Design von Windows.',
  'Pen and touch': 'Stift und Touch',
  'Your pen stays selected between strokes. Two fingers move and zoom the page.':
      'Dein Stift bleibt zwischen den Strichen ausgewählt. Mit zwei Fingern verschiebst und zoomst du die Seite.',
  'Writing assistance': 'Schreibhilfen',
  'Underline possible spelling mistakes in typed text.':
      'Unterstreicht mögliche Rechtschreibfehler in getipptem Text.',
  'Suggest spelling checks for handwriting. Recognition can make mistakes.':
      'Markiert mögliche Fehler in deiner Handschrift. Die Erkennung kann sich irren.',
  'Windows language support': 'Sprachunterstützung in Windows',
  'Section position': 'Position der Abschnitte',
  'Above the page': 'Über der Seite',
  'Beside the page': 'Neben der Seite',
  'Keep sections above the page or beside the page list.':
      'Zeige Abschnitte über der Seite oder neben der Seitenliste.',
  'Page movement': 'Seite bewegen',
  'Slower': 'Langsamer',
  'Faster': 'Schneller',
  'Keep deleted notes for': 'Gelöschte Notizen aufbewahren',
  'Deleted notebooks, sections and pages can be restored until this time expires.':
      'Bis dahin kannst du gelöschte Notizbücher, Abschnitte und Seiten wiederherstellen.',
  '7 days': '7 Tage',
  '14 days': '14 Tage',
  '30 days': '30 Tage',
  '60 days': '60 Tage',
  '90 days': '90 Tage',
  '1 year': '1 Jahr',
  'Updates': 'Updates',
  'Checking for updates…': 'Suche nach Updates…',
  'Help and feedback': 'Hilfe und Feedback',
  'Changes are saved automatically on this device.':
      'Änderungen werden automatisch auf diesem Gerät gespeichert.',
  'Make Openote feel right for you. Changes are saved automatically.':
      'Richte Openote so ein, wie es zu dir passt. Änderungen werden automatisch gespeichert.',
  'Hold a section or page for a moment to open its menu. Drag to change the order.':
      'Halte einen Abschnitt oder eine Seite kurz gedrückt, um das Menü zu öffnen. Ziehe zum Verschieben.',
  'Your selected pen stays active between strokes. Use two fingers to move and zoom the page.':
      'Dein gewählter Stift bleibt beim Schreiben aktiv. Mit zwei Fingern kannst du die Seite verschieben und zoomen.',
  'Settings…': 'Einstellungen…',
  'Appearance': 'Darstellung',
  'Theme': 'Design',
  'System': 'System',
  'Light': 'Hell',
  'Dark': 'Dunkel',
  'On': 'Ein',
  'Off': 'Aus',
  'Interface language': 'Sprache der Oberfläche',
  'Writing language': 'Schreibsprache',
  'Start maximized': 'Maximiert starten',
  'Maximize / restore (F11)': 'Maximieren / wiederherstellen (F11)',
  'Maximized mode keeps the Windows taskbar available.':
      'Im maximierten Modus bleibt die Windows-Taskleiste erreichbar.',
  'Writing and drawing': 'Schreiben und Zeichnen',
  'Navigation': 'Navigation',
  'Pan sensitivity': 'Empfindlichkeit beim Verschieben',
  'Controls page movement with touch, touchpad and mouse wheel. Zoom speed stays the same.':
      'Regelt das Verschieben der Seite mit Touchscreen, Touchpad und Mausrad. Die Zoomgeschwindigkeit bleibt gleich.',
  'Writing mode': 'Schreibmodus',
  'Draw with finger': 'Mit dem Finger zeichnen',
  'Pen and touch test': 'Stift- und Touch-Test',
  'Open test': 'Test öffnen',
  'See what your pen, finger and buttons report.':
      'Zeigt, was Stift, Finger und Tasten melden.',
  'Touch, write or press a button in the box. Nothing is saved.':
      'Berühre die Fläche, schreib darauf oder drück eine Taste. Es wird nichts gespeichert.',
  'Device': 'Gerät',
  'Buttons': 'Tasten',
  'Pressure': 'Druck',
  'On a page': 'Auf einer Seite',
  'Pen': 'Stift',
  'Pen (back end)': 'Stift (Radierende)',
  'Finger': 'Finger',
  'Mouse': 'Maus',
  'Trackpad': 'Touchpad',
  'No button': 'Keine Taste',
  'Side button pressed': 'Seitenknopf gedrückt',
  'Middle button': 'Mittlere Taste',
  'Right button': 'Rechte Taste',
  'Left button': 'Linke Taste',
  'Hovering': 'Schwebt',
  'Hovering, will erase': 'Schwebt, radiert beim Aufsetzen',
  'Writes': 'Schreibt',
  'Erases': 'Radiert',
  'Draws (one finger)': 'Zeichnet (ein Finger)',
  'Moves the page': 'Verschiebt die Seite',
  'Opens the menu': 'Öffnet das Menü',
  'Nothing': 'Nichts',
  'Spell check': 'Rechtschreibung prüfen',
  'Check handwriting': 'Handschrift prüfen',
  'Check language support': 'Sprachunterstützung prüfen',
  'Pen near the page switches to inking': 'Stiftkontakt aktiviert Schreiben',
  'Connections': 'Verbindungen',
  'Keyboard': 'Tastatur',
  'Keyboard shortcuts': 'Tastenkürzel',
  'About': 'Über Openote',
  'Check for updates': 'Nach Updates suchen',
  "What's new": 'Was ist neu?',
  'Close': 'Schließen',
  'Open…': 'Öffnen…',
  'Cancel': 'Abbrechen',
  'Save': 'Speichern',
  'Home': 'Start',
  'Insert': 'Einfügen',
  'Draw': 'Zeichnen',
  'Done': 'Fertig',
  'Study': 'Lernen',
  'Planner': 'Planer',
  'Add entry': 'Eintrag hinzufügen',
  'Without a date': 'Ohne Datum',
  'Add homework': 'Hausaufgabe hinzufügen',
  'Add to-do': 'To-do hinzufügen',
  'Add exam': 'Prüfung hinzufügen',
  'Homework': 'Hausaufgabe',
  'Current month': 'Aktueller Monat',
  'New homework': 'Neue Hausaufgabe',
  'Edit entry': 'Eintrag bearbeiten',
  'Task': 'Aufgabe',
  'Notes (optional)': 'Notizen (optional)',
  'Entry type': 'Art des Eintrags',
  'Color': 'Farbe',
  'Link page': 'Seite verknüpfen',
  'Linked page': 'Verknüpfte Seite',
  'Open linked page': 'Verknüpfte Seite öffnen',
  'Entries for this day': 'Einträge für diesen Tag',
  'Nothing planned for this day.': 'Für diesen Tag ist nichts geplant.',
  'Show all': 'Alle anzeigen',
  'For example: Maths, page 42, exercises 3–5':
      'Zum Beispiel: Mathe, Seite 42, Aufgaben 3–5',
  'purple': 'Violett',
  'blue': 'Blau',
  'green': 'Grün',
  'orange': 'Orange',
  'red': 'Rot',
  'To-do': 'To-do',
  'Exam': 'Prüfung',
  'Page outline': 'Seitenübersicht',
  'Links & backlinks': 'Links und Rückverweise',
  'Export page…': 'Seite exportieren…',
  'More': 'Mehr',
  'Screen clip': 'Bildschirmausschnitt',
  'Scan from phone': 'Vom Handy scannen',
  'Add to toolbar': 'Zur Leiste hinzufügen',
  'Move left': 'Nach links verschieben',
  'Move right': 'Nach rechts verschieben',
  'Remove from toolbar': 'Aus Leiste entfernen',
  'Ignore': 'Ignorieren',
  'No spelling suggestion': 'Kein Rechtschreibvorschlag',
  'Pen colour': 'Stiftfarbe',
  'Highlighter colour': 'Textmarkerfarbe',
  'Highlight': 'Markieren',
  'Equation': 'Gleichung',
  'Select / move  (V)': 'Auswählen / verschieben  (V)',
  'Text  (T)': 'Text  (T)',
  'Pen  (P)': 'Stift  (P)',
  'Ballpoint — constant width': 'Kugelschreiber — gleichmäßige Breite',
  'Shape recognition — draw and hold': 'Formerkennung — zeichnen und halten',
  'Highlighter  (H)': 'Textmarker  (H)',
  'Eraser  (E)': 'Radierer  (E)',
  'Lasso-select ink': 'Handschrift mit Lasso auswählen',
  'Area': 'Bereich',
  'Whole stroke': 'Ganzer Strich',
  'Stroke': 'Strich',
  'Undo  (Ctrl+Z)': 'Rückgängig  (Strg+Z)',
  'Redo  (Ctrl+Y)': 'Wiederholen  (Strg+Y)',
  'Copy': 'Kopieren',
  'Cut': 'Ausschneiden',
  'Paste': 'Einfügen',
  'Delete': 'Löschen',
  'Edit': 'Bearbeiten',
  'Due today or overdue: tasks and exams, plus waiting reminders':
      'Heute fällige oder überfällige Aufgaben und Klausuren sowie wartende Erinnerungen',
  'Select': 'Auswahl',
  'Lasso': 'Lasso',
  'Shapes': 'Formen',
  'Scan this code with your phone camera. Both devices must be on the same Wi-Fi. If your school network blocks the connection, use your phone hotspot. Windows Firewall may ask on the first connection.':
      'Scanne den Code mit der Handy-Kamera. Beide Geräte müssen im selben WLAN sein. Wenn das Schul-WLAN die Verbindung blockiert, nutze den Handy-Hotspot. Die Windows-Firewall kann beim ersten Mal nachfragen.',
  'Pen width': 'Stiftdicke',
  'Eraser size': 'Radierergröße',
  'Sample': 'Pipette',
  'Mix': 'Mischen',
  'Ruler': 'Lineal',
  'Leave writing mode': 'Schreibmodus verlassen',
  'Select / move': 'Auswählen / verschieben',
  'Deselect': 'Auswahl aufheben',
  'Lock in place': 'Position sperren',
  'Unlock': 'Entsperren',
  'Lock every page of this PDF': 'Alle Seiten dieser PDF sperren',
  'Unlock every page of this PDF': 'Alle Seiten dieser PDF entsperren',
  'Save original': 'Original speichern',
  'Background colour…': 'Hintergrundfarbe…',
  'Remove background': 'Hintergrund entfernen',
  'Open the PDF…': 'PDF öffnen…',
  'Bring to front': 'Nach vorne',
  'Send to back': 'Nach hinten',
  'Page background': 'Seitenhintergrund',
  'Background': 'Hintergrund',
  'Pages': 'Seiten',
  'Canvas': 'Leinwand',
  'Show sections above the page': 'Abschnitte über der Seite anzeigen',
  'Blank': 'Leer',
  'Grid': 'Kariert',
  'Dotted': 'Gepunktet',
  'Ruled': 'Liniert',
  'Minimize': 'Minimieren',
  'Maximize / restore': 'Maximieren / wiederherstellen',
  'Close Openote': 'Openote schließen',
  'Opening Openote…': 'Openote wird geladen…',
  'Saving and closing…': 'Wird gespeichert und geschlossen…',
  'Please wait. Your notes are being saved.':
      'Bitte warten. Deine Notizen werden gespeichert.',
  'Retry': 'Erneut versuchen',
  'Opening PDF…': 'PDF wird geöffnet…',
  'PDF page unavailable. Re-import the PDF.':
      'PDF-Seite nicht verfügbar. PDF erneut importieren.',
  'No preview yet. Open this page once in the Openote app.':
      'Noch keine Vorschau. Öffne diese Seite einmal in der Openote-App.',
  'PDF loading failed or timed out. Please retry.':
      'PDF konnte nicht geladen werden. Bitte erneut versuchen.',
  'PDF editor (pages only)': 'PDF-Bearbeitung (nur Seiten)',
  'PDF printout': 'PDF-Ausdruck',
  'PDF card': 'PDF-Anhang',
  'PDF pages only': 'Nur PDF-Seiten',
  'Only write on PDF pages': 'Nur auf PDF-Seiten schreiben',
  'New notebook': 'Neues Notizbuch',
  'New section': 'Neuer Abschnitt',
  'New page': 'Neue Seite',
  'Notebooks': 'Notizbücher',
  'Notebook': 'Notizbuch',
  'Section': 'Abschnitt',
  'Page': 'Seite',
  'Rename': 'Umbenennen',
  'Move': 'Verschieben',
  'Move…': 'Verschieben…',
  'Recycle bin': 'Papierkorb',
  'Recent': 'Zuletzt',
  'Duplicate': 'Duplizieren',
  'Text': 'Text',
  'Address': 'Adresse',
  'Insert row above': 'Zeile oberhalb einfügen',
  'Insert row below': 'Zeile unterhalb einfügen',
  'Insert column left': 'Spalte links einfügen',
  'Insert column right': 'Spalte rechts einfügen',
  'Delete row': 'Zeile löschen',
  'Delete column': 'Spalte löschen',
  'Group': 'Gruppieren',
  'Run this code?': 'Diesen Code ausführen?',
  'Run': 'Ausführen',
  'It runs on this device, shut off from your files and the internet.':
      'Er läuft auf diesem Gerät, abgeschottet von deinen Dateien und dem Internet.',
  'Save picture as…': 'Bild speichern unter…',
  'Ungroup': 'Gruppierung aufheben',
  'Search': 'Suchen',
  'Search notebooks': 'Notizbücher suchen',
  'notebooks': 'Notizbücher',
  'Selected': 'Ausgewählt',
  'sections': 'Abschnitte',
  'section': 'Abschnitt',
  'pages': 'Seiten',
  'page': 'Seite',
  'Current notebook': 'Aktuelles Notizbuch',
  'Open notebook': 'Notizbuch öffnen',
  'Notebook options': 'Notizbuchoptionen',
  'Open folder': 'Ordner öffnen',
  'Pictures & files': 'Bilder & Dateien',
  'Could not open the folder.': 'Der Ordner konnte nicht geöffnet werden.',
  'Backup': 'Sicherung',
  'Create a portable ZIP backup': 'Portable ZIP-Sicherung erstellen',
  'Back up all notebooks': 'Alle Notizbücher sichern',
  'Or choose one notebook': 'Oder ein Notizbuch auswählen',
  'Choose location…': 'Speicherort wählen…',
  'Choose what to save. You’ll choose the ZIP file location next.':
      'Wähle den Inhalt der Sicherung. Anschließend wählst du den Speicherort der ZIP-Datei.',
  'Clear search': 'Suche leeren',
  'No notebooks found.': 'Keine Notizbücher gefunden.',
  'Find': 'Suchen',
  'Table': 'Tabelle',
  'Image': 'Bild',
  'File': 'Datei',
  'Link': 'Link',
  'Bold  (Ctrl+B)': 'Fett  (Strg+B)',
  'Italic  (Ctrl+I)': 'Kursiv  (Strg+I)',
  'Underline  (Ctrl+U)': 'Unterstrichen  (Strg+U)',
  'Strikethrough': 'Durchgestrichen',
  'Bullet list': 'Aufzählung',
  'Numbered list': 'Nummerierte Liste',
  'Checkbox': 'Kontrollkästchen',
  'Text font…': 'Schriftart…',
  'Apply text colour': 'Textfarbe anwenden',
  'On — AI helpers on this computer can use your notes.':
      'Ein – lokale KI-Assistenten können deine Notizen verwenden.',
  'Off — connect Claude or other AI helpers.':
      'Aus – Claude oder andere KI-Assistenten verbinden.',
  'Everything has a key — the full list.  (Ctrl+/)':
      'Alle Tastenkürzel anzeigen.  (Strg+/)',
  'Local Windows language packs are required. No notes are uploaded.':
      'Lokale Windows-Sprachpakete werden benötigt. Es werden keine Notizen hochgeladen.',
  'Recognition may misread handwriting; marks are suggestions, not corrections.':
      'Handschrift kann falsch erkannt werden. Markierungen sind Hinweise, keine automatischen Korrekturen.',
  'Language support is ready.': 'Sprachunterstützung ist bereit.',
  'Install the selected handwriting language in Windows Settings.':
      'Installiere die gewählte Handschriftsprache in den Windows-Einstellungen.',
  'Local writing services are unavailable. Check Windows language packs.':
      'Lokale Schreibdienste fehlen. Bitte Windows-Sprachpakete prüfen.',
  'Handwriting checking currently requires Windows.':
      'Die Handschriftprüfung benötigt derzeit Windows.',
  'New': 'Neu',
  'Import': 'Importieren',
  'Repair': 'Reparieren',
  'Restore': 'Wiederherstellen',
  'Delete permanently?': 'Endgültig löschen?',
  'Delete forever': 'Endgültig löschen',
  'In page content': 'Im Seiteninhalt',
  'No pages yet': 'Noch keine Seiten',
  'Nothing deleted.': 'Nichts gelöscht.',
  'Colour': 'Farbe',
  'Move section to…': 'Abschnitt verschieben nach…',
  '(No group — top level)': '(Keine Gruppe – oberste Ebene)',
  'New section group': 'Neue Abschnittsgruppe',
  'New group': 'Neue Gruppe',
  'Search or jump to…': 'Suchen oder wechseln zu…',
  'Find on page': 'Auf dieser Seite suchen',
  'Find on page  (Ctrl+F)': 'Auf dieser Seite suchen  (Strg+F)',
  'Export': 'Exportieren',
  'PDF — picture of the page': 'PDF – Abbild der Seite',
  'For Obsidian Canvas (.canvas)': 'Für Obsidian Canvas (.canvas)',
  'Just the drawing (.inkml)': 'Nur die Zeichnung (.inkml)',
  'Save the whole notebook as folders and files…':
      'Gesamtes Notizbuch als Ordner und Dateien speichern…',
  'Saving the notebook…': 'Notizbuch wird gespeichert…',
  'Could not finish saving. Openote has stayed open. Check the save warning and try again.':
      'Speichern konnte nicht abgeschlossen werden. Openote bleibt geöffnet. Prüfe die Speicherwarnung und versuche es erneut.',
  'Saving failed': 'Speichern fehlgeschlagen',
  // Sync server (lib/sync/, ui/sync_settings_panel.dart)
  'Sync server':
      'Sync-Server',
  'Sync and back up your notebooks with your own server.':
      'Synchronisiere und sichere deine Notizbücher mit deinem eigenen Server.',
  'Sync is starting…':
      'Sync startet…',
  'Not signed in.':
      'Nicht angemeldet.',
  'Test folder (development only)':
      'Test-Ordner (nur Entwicklung)',
  'Active: notes and sync use Documents\\Openote Test.':
      'Aktiv: Notizen und Sync nutzen Dokumente\\Openote Test.',
  'Use Documents\\Openote Test instead of your notes.':
      'Dokumente\\Openote Test statt deiner Notizen verwenden.',
  'Restart Openote to switch folders.':
      'Starte Openote neu, um den Ordner zu wechseln.',
  'There are no notebooks on this server yet. Sign in with the Openote app first and sync your notes.':
      'Auf diesem Server gibt es noch keine Notizbücher. Melde dich zuerst in der Openote-App an und synchronisiere deine Notizen.',
  'Running code is only available in the desktop app.':
      'Code ausführen geht nur in der Desktop-App.',
  'Uploading files':
      'Dateien werden hochgeladen',
  'Use an https:// address, so your password is sent encrypted.':
      'Nutze eine https://-Adresse, damit dein Passwort verschlüsselt übertragen wird.',
  'Syncing…':
      'Synchronisiere…',
  'Offline. Changes are synced when the server is reachable again.':
      'Offline. Änderungen werden synchronisiert, sobald der Server wieder erreichbar ist.',
  'Sync failed.':
      'Sync fehlgeschlagen.',
  'Sync failed':
      'Sync fehlgeschlagen',
  'Signed in.':
      'Angemeldet.',
  'Everything synced':
      'Alles synchronisiert',
  'Optional: keep your notebooks on your own Openote server. It replaces a file-sync folder and backs everything up. Openote works fully without it.':
      'Optional: Bewahre deine Notizbücher auf deinem eigenen Openote-Server auf. Er ersetzt einen Sync-Ordner (z. B. Nextcloud) und sichert alles. Openote funktioniert auch komplett ohne.',
  'Server address':
      'Serveradresse',
  'User name':
      'Benutzername',
  'Password':
      'Passwort',
  'Code from your authenticator app':
      'Code aus deiner Authenticator-App',
  'Signing in…':
      'Anmelden…',
  'Sign in':
      'Anmelden',
  'Signed in as':
      'Angemeldet als',
  'Sync now':
      'Jetzt synchronisieren',
  'Sign out':
      'Abmelden',
  'Syncs after a pause in writing, at start and when closing. Signing out keeps all notes on this device.':
      'Synchronisiert nach einer Schreibpause, beim Start und beim Schließen. Beim Abmelden bleiben alle Notizen auf diesem Gerät.',
  'Two-factor sign-in':
      'Zwei-Faktor-Anmeldung',
  'On. Signing in on a new device asks for a code from your authenticator app.':
      'An. Beim Anmelden auf einem neuen Gerät wird ein Code aus deiner Authenticator-App abgefragt.',
  'Off. Turn it on so a stolen password alone is not enough.':
      'Aus. Schalte sie ein, damit ein gestohlenes Passwort allein nicht reicht.',
  'Turn on':
      'Einschalten',
  'Scan the code with an authenticator app, then enter the six-digit code it shows.':
      'Scanne den Code mit einer Authenticator-App und gib dann den sechsstelligen Code ein, den sie anzeigt.',
  'Confirm':
      'Bestätigen',
  'Syncs at start and after changes on your other devices. Signing out removes the notes from this browser; they stay on the server.':
      'Synchronisiert beim Start und nach Änderungen auf deinen anderen Geräten. Abmelden entfernt die Notizen aus diesem Browser, auf dem Server bleiben sie.',
  'Manage users in the browser: open':
      'Benutzer verwaltest du im Browser: öffne',
  'and sign in as admin.':
      'und melde dich als Admin an.',
  'The browser view is updated with the server: run docker compose pull, then docker compose up -d.':
      'Die Browser-Ansicht wird mit dem Server aktualisiert: docker compose pull, danach docker compose up -d.',
  'Your notebooks are on their way from the server. The browser view only reads: changes are made in the Openote app.':
      'Deine Notizbücher kommen vom Server. Im Browser kannst du nur lesen, Änderungen machst du in der Openote-App.',
  'Users on this server':
      'Nutzer auf diesem Server',
  'Remove user and their synced notes':
      'Nutzer und seine synchronisierten Notizen entfernen',
  'New user name':
      'Neuer Benutzername',
  'Password (at least 12 characters)':
      'Passwort (mindestens 12 Zeichen)',
  'Add user':
      'Nutzer hinzufügen',
  'Remove':
      'Entfernen',
  'Their account and all notes synced to the server are deleted. Notes on their own devices stay.':
      'Das Konto und alle auf den Server synchronisierten Notizen werden gelöscht. Notizen auf den eigenen Geräten bleiben.',
  'Offline: changes stay here until the server is reachable':
      'Offline: Änderungen bleiben hier, bis der Server erreichbar ist',
  'Could not reach the server. Check the address and your connection.':
      'Server nicht erreichbar. Prüfe die Adresse und deine Verbindung.',
  'Signed out by the server. Please sign in again.':
      'Vom Server abgemeldet. Bitte melde dich neu an.',
  // Flashcards (texts from Vokora)
  'Flashcards': 'Karteikarten',
  'Collection': 'Sammlung',
  'Search collection': 'Sammlung durchsuchen',
  'Close search': 'Suche schließen',
  'Create': 'Erstellen',
  'Deck': 'Kartensatz',
  'Folder': 'Ordner',
  'New deck': 'Neuer Kartensatz',
  'New folder': 'Neuer Ordner',
  'Name': 'Name',
  'Actions': 'Aktionen',
  'Actions for {name}': 'Aktionen für {name}',
  'Folder path': 'Ordnerpfad',
  'Your collection': 'Deine Sammlung',
  'In this folder': 'In diesem Ordner',
  '{n} folders': '{n} Ordner',
  '{n} deck': '{n} Kartensatz',
  '{n} decks': '{n} Kartensätze',
  '{n} cards': '{n} Karten',
  'No results': 'Keine Treffer',
  'No decks yet': 'Noch keine Kartensätze',
  'Create deck': 'Kartensatz erstellen',
  'Delete folder?': 'Ordner löschen?',
  'Delete deck?': 'Kartensatz löschen?',
  'Target folder': 'Zielordner',
  'Search folders …': 'Ordner suchen …',
  'Search target folder': 'Zielordner suchen',
  'Move here': 'Hierher verschieben',
  'No folders found.': 'Keine Ordner gefunden.',
  'Renamed.': 'Umbenannt.',
  'Deleted.': 'Gelöscht.',
  'Moved.': 'Verschoben.',
  'Folder created.': 'Ordner erstellt.',
  'Deck created.': 'Kartensatz erstellt.',
  'To collection': 'Zur Sammlung',
  'Back': 'Zurück',
  'Folder not found': 'Ordner nicht gefunden',
  'Deck not found': 'Kartensatz nicht gefunden',
  '“{name}”, all subfolders and {n} contained decks will be deleted.': '„{name}“, alle Unterordner und {n} enthaltene Kartensätze werden gelöscht.',
  '“{name}” and {n} cards will be deleted.': '„{name}“ und {n} Karten werden gelöscht.',
};
