# Entscheidungen

Was gilt und warum, nach Thema. Überholtes wird ersetzt, nicht angehängt. Neue Zeile: Entscheidung + Grund (Datum). Kürzel wie A18 oder C6 stammen aus docs/upstream-abgleich.md.

## Grundsätze
- Windows hat Vorrang, für Stift und Touch auf dem Galaxy Book 360.
- Neue Funktionen und größere Umbauten nur auf konkreten Wunsch. Wünsche erst in docs/ideen.md sammeln und brainstormen, dann bauen (Daniel, 16.12.2026).
- Bewusst entfernte Funktionen bleiben weg (Liste in PRODUCT.md).
- Kein eingebautes KI-Modell. Konto und Server nur freiwillig über den eigenen Sync-Server; ohne ihn läuft alles offline (16.12.2026).
- Keine Handy-App: Das Handy scannt über eine Webseite vom Laptop und liest über die Browser-Ansicht (Daniel, 16.12.2026).
- Website und README auf Englisch. Openote wird aktiv beworben; Beiträge laufen über CONTRIBUTING.md, Issue-Vorlagen und Discussions (11.12.2026).

## Notizbücher und Import
- `flutter run` öffnet immer `Dokumente\Openote Test`. Der frühere Schalter ist weg, weil ohne ihn die echten Notizen offen gewesen wären (Daniel, 30.12.2026).
- OneNote-Import nur lokal über .one und .onepkg, weil keine Microsoft-Anmeldung gewünscht ist (A18/A20, 15.12.2026).
- Bei Passcodes im Notizbuch zeigen Seitenfenster keine Papierkorbseiten: Ihr geerbter Schutz ist dort nicht mehr feststellbar (A21, 15.12.2026).
- Seite auf Seite ziehen erzeugt nur einen Link; das Einfügen von Seitenfenstern wurde am 12.09.2026 entfernt (B9, 15.12.2026).
- Der Kalender-Zähler zählt offene Aufgaben und Prüfungen ab Fälligkeit sowie wartende Erinnerungen (16.12.2026).

## Text und Objekte
- Tabellen und Bilder bleiben eigene Kästen, nicht Teil eines Absatzes (C4/C12, Daniel 15.12.2026).
- Links verbergen im Editor ihre Adresse; geändert wird mit Strg+K. Der alte Test „Link zeigt Quelltext“ wurde dafür umgedreht (C6, 15.12.2026).
- SVG wird beim Einfügen zu PNG (1600 px): Ansichten, Exporte und Kopieren funktionieren ohne Umbau (C12, 15.12.2026).
- Gruppen stehen als `content['group']` am Block statt als eigener Block: Alte Versionen tragen das unverändert mit (C13, 15.12.2026).
- Farbige Markierung ist `{{=RRGGBB text}}`, `==x==` bleibt Gelb: Alte Notizen bleiben unverändert. Markdown-Export schreibt `==x==` (D8, 15.12.2026).
- Code-Box fragt einmal pro Box und Sitzung vor dem Ausführen: Der Code läuft ohnehin abgeschottet (C17, 15.12.2026).
- SQL-Box läuft ohne angehängte Datenbanken. Lässt sich das Limit nicht bestätigen, läuft sie gar nicht: Geteilte Notizbücher könnten sonst Dateien schreiben (15.12.2026).
- Objekte frei verschieben, Ausrichtung an anderen Kästen ist immer an. Das Raster ist nur Papierhintergrund.
- Die Zwischenablage markiert Openote-Kopien mit einer ID: Kopierte Kästen haben Vorrang vor altem Inhalt, später extern kopierte Bilder bleiben einfügbar.

## Stift, Lasso, PDF-Folien
- Stillhalten nach Linie oder Form macht sie perfekt, ohne Strich passiert nichts. Der Stift radiert nur per Seitenknopf. Der Finger zeichnet in „Automatisch“ nie (D2/D13, Daniel 15.12.2026).
- Das Lasso teilt eine angeschnittene Zeichnung, weil die Auswahl nur ganze Blöcke kennt. Ganz gefangene bleiben unverändert (D5, 15.12.2026).
- Nur gesperrte Folien verhalten sich wie Hintergrund. Ungesperrte lassen sich ziehen, weil PDFs ungesperrt importiert werden (D9/D10, 15.12.2026).
- PDF-Export schneidet auf freien Seiten an Foliengrenzen. Als Folie zählt ein PDF ab halber Seitenbreite, damit ein kleines PDF in einer Notiz die Seite nicht zerteilt (22.12.2026).

## Mathe
- Mathe-Dateien 1:1 von upstream übernommen; ihre `L.of`-Aufrufe laufen über einen Adapter auf `tr()` (E1–E5, 15.12.2026).
- Graph zoomt mit Umschalt+Mausrad; Rad und Strg+Rad gehören der Seite (15.12.2026).

## Oberfläche
- Kompakte Symbolknöpfe wie upstream; Export bleibt im Seitenmenü (16.12.2026).
- Start-Tab nur nachgebaut, nicht kopiert, mit unseren Funktionen und `FixedToolbar`. Kein Fälligkeitsdatum für Tags (Daniel, 16.12.2026).
- Formelleiste ist eine Zusatzzeile unter der Werkzeugleiste. Im Schreibmodus schwebt sie unten, damit nichts springt (Daniel, 16.12.2026).
- Die Verschiebeleiste behält Duplizieren und Löschen. Skalieren und Drehen beginnen am selben Eckgriff (16.12.2026).
- Einstellungen und Karteikarten: gemeinsames Gruppen-Muster mit drei Schriftstufen und 44 px hohen Knöpfen, nur dort. Daniel fand es vorher zu gepresst (21.12.2026).

## Handy-Scanner
- Kurzlebiger QR-Link im lokalen Netz statt Scanner-App: Kamera und Dateiauswahl im Browser funktionieren auf Android und iPhone. Die Seite ist ein Asset der Desktop-App (16.12.2026).
- Ein Kamerafoto geht direkt in den Zuschnitt mit Ecklupe; der Mehrfach-Picker öffnet die Dateiliste.

## MCP
- Startet lokal mit Openote und liest Notizbuchdaten erst auf Anfrage. Verbindung in den Einstellungen. Der Wechsel zu Schreibrechten hat alte Nur-Lese-Zugangsdaten erneuert (16.12.2026).
- Passcodes gelten auch für MCP: Eine lokal entsperrte oder geerbt geschützte Seite bleibt gesperrt (Daniel, 16.12.2026).
- Bearbeitet wird anhand einer Inhaltsrevision; Seite und neue Blobs werden zusammen gespeichert. Paket-Undo gilt nur, solange die Seite danach unverändert ist (16.12.2026).
- Neues Notizbuch liefert sofort IDs und Revision, PDF-Text kommt mit Positionen aus dem gewählten Ausschnitt. Bildausschnitte bleiben für Scans (16.12.2026).

## Sync-Server
- Rust (axum + SQLite) statt Dart, auf Daniels Wunsch (16.12.2026).
- Der Server führt nichts zusammen, er tauscht nur Elemente mit passendem Ausgangsstand. Zusammengeführt wird dreiwegig in der App (`sync/sync_merge.dart`). `mergeMirrors` aus dem Rust-Kern kennt keine Löschungen und wird nicht benutzt (16.12.2026).
- Ändern zwei Geräte denselben Block, bleibt der neuere, der ältere steht als Kopie daneben. Bearbeiten schlägt Löschen. Ein gelöschtes Buch landet auf anderen Geräten im Papierkorb, nie endgültig weg (16.12.2026).
- Sync-Zustand und Token liegen im App-Datenordner, damit kein Datei-Sync-Programm sie sieht (16.12.2026).
- Videos, Erinnerungen und App-Einstellungen werden vorerst nicht synchronisiert (16.12.2026).
- Anmeldung nur über https (http nur für localhost). Die Sperre gilt je Name und Absender, damit Fremde den Admin nicht aussperren (16.12.2026).
- Konten verwaltet der Admin nur in der Browser-Ansicht oder per Befehl im Container; die App verweist dorthin (Daniel, 17.12.2026).
- Nicht bauen: „Zuletzt synchronisiert“ (steht in den Einstellungen), Browserspeicher anzeigen oder leeren (macht das Abmelden) (Daniel, 17.12.2026).

## Browser-Ansicht
- Flutter Web statt eigener Web-Seite: eine Codebasis, gleiches Aussehen (Daniel, 17.12.2026).
- `IOOverrides` leitet Dateizugriffe in ein Speicher-Dateisystem mit Sicherung in IndexedDB; SQLite läuft als WebAssembly. Der Speichercode bleibt unverändert (17.12.2026).
- Der Browser sendet nur Karteikarten, nie Bücher oder Seiten: Ein unvollständiger Browserspeicher darf auf dem Server nichts löschen (17.12.2026, Karteikarten seit 21.12.2026).
- Bei PDFs nur Vorschaubilder, nie das Original: Ein Schulbuch-PDF fror die Seite 30 s ein. Handschrift kommt mit der Seite, Bilder erst beim Anzeigen (17.12.2026).
- Alles kommt vom eigenen Server, nichts von Google: Zeichenmotor und Ersatzschriften (~37 MB) liegen im Image, CSP nur `'self'`. Größe egal (Daniel, 17.12.2026).
- Anmeldung als HTML-Seite statt Flutter: Passwortmanager erkennen sie, und sie steht sofort. Stil „dunkel & schlicht“, Violett nur im Logo und Fokusrahmen (Daniel, 17.12.2026).
- Kein Flutter-Service-Worker: Er lieferte alte App-Dateien aus; `boot.js` entfernt ihn (17.12.2026).
- Ohne Anmeldung startet der Browser leer: Übrige Bücher und Sync-Stand werden gelöscht, sie sind nur eine Kopie. Nicht die ganze IndexedDB löschen, das hängt bei einem zweiten Tab (17.12.2026).

## Karteikarten
- Ganze Seite in Openote, Abläufe ursprünglich nach Vokora. Nur eigene Formate (`openote-flashcards`), keine Vokora-Kompatibilität (Daniel, 21.12.2026).
- Import nur aus eigenem JSON und Sammlungs-ZIP. Anki, Quizlet und CSV wandelt eine KI um; das spart Code und Abhängigkeiten (Daniel, 21.12.2026).
- Eigene Tabelle im Buch-Container statt `nodes`: `nodes.kind` erlaubt keine Kartensätze, und die Seitenliste bleibt für Notizen.
- Runden liegen in derselben Tabelle (`kind = session`, `parent_id` = Quelle, bei mehreren Quellen NULL im Buch des ersten Elements): kein Schemawechsel, Löschen läuft über den Teilbaum (21.12.2026).
- Kartensätze speichern nur Abweichungen von den persönlichen Standards, damit geänderte Standards weiter wirken.
- Flows erneuern sich lokal nach Gerätezeit: kein Server und kein neues Paket nötig (21.12.2026).
- Sync-Konflikte werden automatisch zusammengeführt wie bei Seiten: kein Dialog, nichts geht verloren (Daniel, 21.12.2026).

## Release und CI
- Main release verpackt Windows, macOS und Linux und veröffentlicht das Server-Image mit derselben Version, damit Server und Apps zusammenpassen (Daniel, 17.12.2026).
- Nur `server.yml` darf bei Push und PR laufen (Tests); der Release-Test prüft das (17.12.2026).
