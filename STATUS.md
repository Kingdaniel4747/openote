# Status
Stand: 21.12.2026
## Zuletzt gemacht
- 21.12.2026: Karteikarten (Stufe 4) fertig und gemergt (PR #20–#24): Sammlung pro Buch, Kartensätze, 4 Lernmodi, fortsetzbare Runden, Flows, Import per Chatbot-JSON, Sammlungs-ZIP, 5 MCP-Werkzeuge, Sync (Server-Art `flashcard`, automatisches Zusammenführen), Browser lernt und bearbeitet Karteikarten. Kein Vokora-Bezug, eigenes Format `openote-flashcards`. Einstellungen neu gegliedert. **Release v0.8.131** angestoßen (Server-Image baut die Tabelle `items` beim ersten Start um).
- 17.12.2026: Browser-Ansicht (Stufe 3a) und Release v0.8.130.
## Nächste Schritte
1. Daniel: Server-Backup, dann Image aktualisieren; Karteikarten-Sync mit Handy prüfen.
2. Karteikarten-Kleinigkeiten: Auswahlleiste am Handy kleiner (~190 px hoch), „1 Kartensätze ausgewählt“ → Einzahl.
3. (zurückgestellt) Stufe 3b: Notizseiten im Browser bearbeiten.
- Daneben: echte Notizen am Sync-Server anmelden und Nextcloud abschalten. Paket 1 und Geräteprüfungen aus TASKS.md.
- Hinweis „Als App installieren“ am Handy: gestrichen (Daniel, 21.12.2026).

## Offene Probleme
- Lokale Build-Reste (pubspec.lock, Plugin-Registranten) liegen im git stash; `flutter run` erzeugt sie neu.
- MCP `create_notebook` ohne `pageTitle` meldet nur „Unsupported argument“.
- Browser: Kalender, Code ausführen und Videos gibt es dort nicht. Alte PDF-Importe ohne Vorschau zeigen einen Hinweis, bis die Seite einmal in der App geöffnet wurde.
- Browser-Konsole: „ImageDescriptor.width is not supported on web“ (`[openote] could not inspect image`), harmlos, noch nicht untersucht.
- `media_import_layout_test` („picked images continue the phone scan stack“) wackelig in der Gesamtsuite.
- Lokales Flutter 3.50.3, CI baut mit 3.44.8. macOS-Pakete nur ad-hoc signiert.
