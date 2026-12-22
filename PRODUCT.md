# Produkt

Openote ist eine lokale Schreib- und Notizapp für Schule und Studium. Windows mit Stift und Touch (Galaxy Book 360) hat Vorrang; macOS und Linux laufen mit. Neue Funktionen und größere Umbauten nur auf Daniels konkreten Wunsch.

Hier steht, **wie sich Openote verhalten soll**. Welche Funktionen es gibt und wo ihr Code liegt: docs/features.md. Warum: docs/entscheidungen.md.

## Muss immer funktionieren
- Notizbücher, Sektionen und Seiten speichern zuverlässig lokal, ohne Konto und ohne Server.
- Freie Seitenfläche mit Text, Handschrift, Formeln, Tabellen, Bildern, PDFs, Videos, Dateien und Aufgabenboards.
- PDF importieren, beschriften, lesen (mit Textauswahl) und exportieren.
- Maus, Tastatur, Touch und Stift verhalten sich einheitlich; Undo/Redo überall.
- Planer für Hausaufgaben, Aufgaben, Erinnerungen, Prüfungen und Lesekalender.
- Vollständige Sicherung und Wiederherstellung.
- Handy-Scan per QR-Code, OneNote-Import (mit Rust-Kern), lokaler MCP-Dienst, Karteikarten.
- Alte Notizbücher, Dateiverweise und unbekannte Blöcke bleiben lesbar und erhalten.

## Bedienregeln

### Navigator
- Sektionen und Seiten werden direkt an ihrer Position verschoben, mit Maus oder Finger, Seiten auch eingeklappt. Nachbarn weichen animiert aus, lange Listen scrollen am Rand. Kein schwebendes Element, kein Einfügestrich.
- Eine Seite 0,5 s über einer anderen halten zeigt die Vorschau als Unterseite. Loslassen übernimmt, Wegziehen verwirft. Unterseiten bleiben beim Umordnen bei ihrer Hauptseite.
- 0,6 s ruhig halten öffnet das Kontextmenü, auch eingeklappt. Bewegung vorher startet das Verschieben.
- Nach dem Löschen der offenen Seite folgt die nächste derselben Sektion, am Ende die vorherige. Eine leere Sektion bleibt aktiv.
- „Verschieben nach …“ nimmt Sektionen samt Seiten und Seiten samt Unterseiten mit, auch in ein anderes Buch. Inhalte, Medien und Passcodes bleiben.
- Sektionsmenü: Farbpunkte, Umbenennen, Duplizieren, Gruppe, Verschieben, Sperren, Löschen. Die Reihenfolge ist immer manuell.
- Obere Sektionstabs sind 130 × 36 Pixel groß.

### Stift und Auswahl
- Ein ausdrücklich gewählter Stift, Textmarker oder Radierer bleibt nach dem Abheben aktiv. Nur vorübergehendes Schreiben aus dem Auswahlmodus kehrt zur Auswahl zurück.
- Stillhalten nach einer Linie oder Form macht sie perfekt. Radieren mit dem Stift geht über die Stifttaste oder das Werkzeug. Der Finger zeichnet in „Automatisch“ nie.
- Farbe (mit Mischer und Pipette) und Dicke in „Zeichnen“ ändern die mit dem Lasso gewählten Striche, die anderen nicht.

### Meine Handschrift (Beta)
- Die Einrichtung führt durch alle 84 Pflichtzeichen (Buchstaben, Zahlen, Satzzeichen): schreiben, bestätigen, automatisch weiter. Sie setzt beim ersten fehlenden Zeichen fort. Umwandeln ist bis dahin gesperrt.
- Je Zeichen höchstens fünf Varianten. Nach dem Speichern folgt der nächste leere Entwurf; bei fünf bleibt die gespeicherte ausgewählt. Nichts wird verdrängt, leere Varianten verschwinden, es gibt höchstens eine Kachel „Neue Variante“.
- Weitere Sonderzeichen lassen sich direkt aus dem Text einlernen.
- Das Schreibfeld ist 160 Pixel breit, der Cursor darin unsichtbar, darunter nur ein Kreis-Pfeil zum Leeren. Die Stifttaste radiert. Verlorene Stiftmeldungen dürfen das Feld nie blockieren.
- Einlernen und Ausgabe sind druckunabhängig, Einlernen mit fester Dicke 2,5. Die Dicke der Ausgabe bleibt nachträglich änderbar.
- Regler für Größe, Zeilenbreite, Wort- und Zeilenabstand: Standard 28/600/1/1 steht mittig. Feste Papierbreiten begrenzen die Ausgabe.
- Eingefügt wird unter vorhandenem Inhalt, als normale Striche mit Undo.
- Der Neustart-Knopf löscht nach Bestätigung alle Schriftproben. Eingefügte Handschrift auf Seiten bleibt.
- Einzelzeichen, keine verbundene Schreibschrift, kein Lernen aus Notizen.

### Kalender
- Ein Klick auf einen Tag öffnet rechts direkt eine neue Hausaufgabe, ohne Datums- oder Uhrzeitdialog. Nur der Text ist Pflicht; Notizen, Art, Farbe und Seitenlink sind optional. Enter speichert.
- Speichern, Abbrechen und „Alle anzeigen“ bleiben immer sichtbar. Der Knopf neben dem X führt zum aktuellen Monat.
- Entwürfe bleiben beim Tageswechsel erhalten. Alte Einträge mit Uhrzeit oder ohne Datum bleiben lesbar und bearbeitbar.
- Prüfungen werden nur hier gepflegt.

### Einstellungen und Bücher
- Themenleiste links, bei schmalem Fenster eine Auswahl. Ganze Schalterzeilen sind bedienbar, Änderungen gelten sofort. Die Handschriftprüfung zeigt, dass sie die Rechtschreibprüfung braucht.
- Bücher als Raster mit mehrzeiligen Titeln, markiertem aktuellem Buch und sichtbarer Suche.
- „Backup“ sichert ein Buch oder alle Bücher. Die Auswahl bleibt beim Filtern erhalten; danach wird der Speicherort der ZIP gewählt.

### Import und Export
- Neue Bilder, PDFs und Scans landen mit 36 Pixel Abstand unter dem Inhalt, 280–760 Pixel breit. Erkennbare Reihen wachsen rechts, Spalten unten. Vorhandenes wird nie umgestellt; feste Papierseiten behalten ihre Grenzen.
- Jeder ausgelöste Dateiexport fragt nach dem Ziel: eine Quelle per Speichern-Dialog, mehrere per Ordnerauswahl.
- „Save original“ speichert dieselbe PDF-Quelle nur einmal, auch bei mehreren markierten Blättern.
- Export liegt im Rechtsklickmenü der Seite: Markdown, Vektor-PDF (auch 2 oder 4 pro Blatt), Bild-PDF, JSON Canvas, InkML. Ganze Bücher als offene Ordnerstruktur.
- Fortschritt zeigt Prozent, erledigt, verbleibend und Fehler. Ist die Gesamtzahl unbekannt, steht „Preparing…“ statt einer erfundenen Zahl.

## Bewusst entfernt (nicht wieder einbauen)
- Move up/down, Favoriten, automatische Sortierung, Prüfungsdialog im Sektionsmenü
- Druckfunktion, Sektions-PDF-Export, eigener Eintrag „Share as PDF“, Exportknopf oben
- Wortzahl, Seitenübersicht (Gliederung, Tags, Links), „Zuletzt“ im Navigator
- draw.io-Editor, Einfügen von Seitenfenstern
- Anki-Start und -Export, das alte Study-Panel mit Wiederholungsplanung (Karteikarten sind seit 21.12.2026 neu gebaut)
- KI-Knopf in der Kopfzeile (MCP steht in den Einstellungen), Android-Scanner-App

Alte Lernkartenblöcke, Inline-Karten und Seitenfenster bleiben nutzbar, draw.io-Dateien bleiben Anhänge, alte Prüfungsdaten bleiben erhalten.

## Grenzen
- Der Sync-Server ist freiwillig und selbst gehostet. Im Browser sind Notizseiten nur lesbar, Karteikarten auch bearbeitbar.
- Kein eingebautes KI-Modell. MCP verbindet einen externen Client.
- Passcodes sperren in der App, sie verschlüsseln die Datei nicht.

## Öffentliche Darstellung
- Website und README sind Englisch und zeigen die echte Oberfläche mit Beispieldaten, keine Mockups.
- Kernaussage: kostenlose Open-Source-Alternative zu OneNote für handschriftliches Arbeiten unter Windows mit Stift und Touch.
- Nur Belegbares versprechen: keine vollständige OneNote-Kompatibilität, kein universeller Plattform-Support, kein Alleinstellungsanspruch, keine Suchplatzierungen oder KI-Empfehlungen. Beim OneNote-Import raten, die Originale zu behalten.
