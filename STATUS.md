# Status
Stand: 21.12.2026
## Zuletzt gemacht
- 21.12.2026: Karteikarten-Design-Runde und Vokora-Bezug entfernt: Format `openote-flashcards` (ZIP und Kartensatz-JSON), keine Vokora-Importe. Einstellungen (inkl. Sync, MCP) in Gruppen mit einheitlicher Schrift, Karteikarten-Knöpfe höher (`RoomyButtons`), Start/Sammlung luftiger, Kartensatz-/Zahnrad-Einstellungen im selben Stil. Branch feat/karteikarten-design (aufbauend auf feat/karteikarten-sync).
- 21.12.2026: Karteikarten-Sync: Server-Art `flashcard`, automatisches Zusammenführen (`mergeFlashcardJson`), Browser bearbeitet und sendet Karteikarten (nur diese). Branch feat/karteikarten-sync (aufbauend auf feat/karteikarten-flows).
- 21.12.2026: Karteikarten-Flows: Quellen aus allen Büchern, eigenständige Kartenkopie mit Auswahlgedächtnis, Zeitplan (Erneuerung lokal, Gerätezeit), Neu mischen mit Warnung, Runden in drei Modi, „Deine Flows“ auf dem Start-Tab; keine MCP-Werkzeuge, im Browser nur ansehen und lernen. Branch feat/karteikarten-flows (aufbauend auf feat/karteikarten-mcp).
- 21.12.2026: Karteikarten-MCP: fünf Werkzeuge (list_flashcards, read_flashcard_deck, create_flashcard_folder, create_flashcard_deck, edit_flashcards) mit Tests, Anleitungsabschnitt, offene Kartensatz-Seite zeigt Änderungen live. Branch feat/karteikarten-mcp (aufbauend auf PR #20).
- 21.12.2026: Karteikarten: Seitenwerkzeuge bei offenen Karteikarten ausgeblendet; Import nur eigener Formate (JSON, Sammlungs-ZIP; Anki/Quizlet/CSV bewusst gestrichen) mit Vorschau und Export (Kartensatz-JSON, Sammlungs-ZIP, ZIP-Import). Branch feat/karteikarten-grundlage (PR #20).
- 21.12.2026: Handschrift-Knopf in der schlanken Leiste bei offenen Karteikarten ausgeblendet.
- 21.12.2026: Karteikarten: Kartensatz-Seite (Kartenliste, Einstellungen, persönliche Standards) und Lernmodi (Karteikarten, Schreiben, Multiple Choice, Vokabeltest), fortsetzbare Runden mit Start-Tab, mehrere Sätze gemeinsam lernen. Branch feat/karteikarten-grundlage, noch nicht gemergt.
- 21.12.2026: Karteikarten-Sammlung gebaut: Speicher-Tabelle im Buch, Knopf im Navigator, Seite mit Ordnern und Kartensätzen (Anlegen, Umbenennen, Verschieben, Löschen, Suche). Kartensatz zeigt vorerst nur Titel und Anzahl.
- 21.12.2026: Entscheidungen zu Karteikarten (Vokora 1:1, docs/ideen.md Stufe 4) festgehalten, Lernlogik nach Dart (`app/lib/flashcards/learning.dart`, mit Tests). Branch feat/karteikarten-grundlage, noch nicht gemergt.
- 17.12.2026 (Abend): Browser-Ansicht 100 % lokal (PR #14, #15): Zeichenmotor und alle 728 Ersatzschriften im Image, CSP nur `'self'`. Anmeldeseite „dunkel & schlicht“ statt KI-Look (PR #16). Alles gemergt. **Release v0.8.130** (Windows, macOS, Linux, Server-Image `:0.8.130` und `:latest`).
- 17.12.2026: Browser-Ansicht (Stufe 3a, PR #12) gebaut, schnell gemacht (nur Vorschaubilder, kein Original-PDF), Handschrift im Browser repariert, Anmeldung als HTML-Seite (Passwortmanager, 2FA), Einstellungen aufgeräumt, Kontoverwaltung nur im Browser. Von Daniel auf seinem Server getestet.
- 17.12.2026: Release v0.8.129 (Sync-Server, Handy-Scan ohne App, MCP u. a.). Jedes Main release baut das Server-Image als `:latest` und `:X.Y.Z`.
## Nächste Schritte
Reihenfolge laut Daniel (17.12.2026 abends):
1. PRs #20–#24 mergen, dann Release (Server-Image).
2. (zurückgestellt 21.12.2026) Stufe 3b: Bearbeiten im Browser, nach den Karteikarten neu entscheiden (Konflikte, offline Bearbeitetes, Werkzeuge).
3. Hinweis „Als App installieren“ am Handy: noch offen, Daniel fragen, ob er ihn noch will.
- Daneben: Sync-Server mit zweitem Gerät, dann echte Notizen anmelden und Nextcloud abschalten. Paket 1 und Geräteprüfungen aus TASKS.md.

## Offene Probleme
- Karteikarten-Sync braucht ein neues Server-Image (Release).
- Lokale Build-Reste (pubspec.lock, Plugin-Registranten, analysis_options web/**) liegen im git stash, Daniel entscheidet.
- Browser: Kalender, Code ausführen und Videos gibt es dort nicht. Alte PDF-Importe ohne Vorschau zeigen einen Hinweis, bis die Seite einmal in der App geöffnet wurde.
- Browser-Konsole: „ImageDescriptor.width is not supported on web“ (`[openote] could not inspect image`), harmlos, noch nicht untersucht.
- `media_import_layout_test` („picked images continue the phone scan stack“) wackelig in der Gesamtsuite.
- Lokales Flutter 3.50.3, CI baut mit 3.44.8. macOS-Pakete nur ad-hoc signiert.
