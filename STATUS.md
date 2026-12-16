# Status
Stand: 16.12.2026
## Zuletzt gemacht
- 16.12.2026: Upstream-Abgleich mit v1.0.3 **abgeschlossen** und als v0.8.128 veröffentlicht. Entscheidungen und „Fest bei uns“ in docs/upstream-abgleich.md, Ablauf für den nächsten Abgleich ebenda.
- 16.12.2026: Aufgeräumt: 16 tote Funktionen ohne Aufrufer entfernt (u. a. alter Markdown-Import-Weg, Sync-Log-Leser, ungenutzte Panel-Schalter).
- 16.12.2026: Paket 1 festgelegt (docs/paket-1.md, mit Checkliste), Langfristplan in docs/ideen.md. Handy-Browser getestet: Kamera-Upload über http geht auf Android und iPhone, deshalb fällt die Android-App weg.
- 16.12.2026: Formelleiste kommt beim Erstellen/Anklicken einer Formel sofort, auch im Schreibmodus. Splitscreen behält die linke Leiste beim Wechsel der Hälfte.
- 16.12.2026: Verschiebeleiste und Start-Tab wie upstream (eigener Code), auch für Tabellen und Datei-Karten.
- 15.12.2026: Upstream-Pakete A–E (Speichern, Navigator, Editor, Stift/PDF, Mathe) übernommen; Details in docs/upstream-abgleich.md.
- 12.12.2026: Release v0.8.127.

## Nächste Schritte
- **Neuer Chat: docs/paket-1.md bauen** (16 Punkte: Aufräumen, Navigator, Kastenrahmen, Schreibmodus, Kalender-Zähler, Scanner-Webseite statt Android-App). Daniel testet anhand der Checkliste dort.
- Danach: Server/Sync, Web, Karteikarten, MCP (docs/ideen.md)
- Restliche Geräteprüfungen aus TASKS.md („Als Nächstes“); Touch-Korrekturen vom 11.12. von Daniel am 12.12. geprüft, laufen
- Auf GitHub 3–5 Issues als „good first issue“ markieren
- Ersten macOS- und Linux-Build prüfen

## Offene Probleme
- `media_import_layout_test` („picked images continue the phone scan stack“) schlug 1× in der Gesamtsuite fehl, einzeln und im zweiten Lauf grün: vermutlich wackelig
- Lokal Flutter 3.50.1, CI baut mit 3.44.8. Analyse A21 ohne Warnungen/Fehler. Neben material.dart meldet Flutter drei bestehende Hinweise zu GlobalMaterialLocalizations in learning_access_test.dart.
- macOS-Pakete nur ad-hoc signiert
