# Status
Stand: 30.12.2026 · Letztes Release: **v0.8.132** (22.12.2026; Windows, macOS, Linux und Server-Image)

## Zuletzt gemacht
- 30.12.2026: `flutter run` nimmt immer `Dokumente\Openote Test`, der Schalter ist weg.
- 30.12.2026: DESIGN.md beschreibt jetzt den heutigen Stil. Am Aussehen ist nichts geändert.
- 22.12.2026: macOS-Build läuft auf `macos-15-intel`, weil GitHub keine Apple-Silicon-Runner frei hatte (PR #30).
- 22.12.2026: Toten Code entfernt (PR #29).
- 22.12.2026: PDF-Export an Foliengrenzen, dazu 2 und 4 pro Blatt (PR #27).
- 22.12.2026: Alle Projekt-Dokumente aufgeräumt; Release-Anleitung neu in docs/release.md.
- 21.12.2026: Karteikarten (Stufe 4) fertig, mit Flows, Import, MCP, Sync und Browser (PR #20–#24). Einstellungen neu gegliedert.
- 17.12.2026: Browser-Ansicht zum Lesen (Stufe 3a), v0.8.130.

## Nächste Schritte
1. Daniel: Server-Backup machen, dann das Image aktualisieren (die Tabelle `items` wird beim ersten Start umgebaut). Karteikarten-Sync mit dem Handy prüfen.
2. Karteikarten-Kleinigkeiten: Auswahlleiste am Handy kleiner (~190 px hoch), „1 Kartensätze ausgewählt“ → Einzahl.
3. Daniel: echte Notizen am Sync-Server anmelden, danach Nextcloud für den Ordner abschalten.
4. Daniel: Geräteprüfungen aus TASKS.md.
5. Zurückgestellt: Notizseiten im Browser bearbeiten (Stufe 3b, docs/ideen.md).

## Offene Probleme
- Vier Tests in `planner_panel_test` scheitern an manchen Monatsenden (so am 30.12.2026): Sie tippen auf die erste „30“ im Kalender, und das war der 30. November. Nur der Test ist falsch.
- MCP: `create_notebook` ohne `pageTitle` meldet nur „Unsupported argument“.
- Browser: Kalender, Code ausführen und Videos fehlen dort. Alte PDF-Importe ohne Vorschau zeigen einen Hinweis, bis die Seite einmal in der App offen war.
- Browser-Konsole: „ImageDescriptor.width is not supported on web“, harmlos, nicht untersucht.
- Test `media_import_layout_test` („picked images continue the phone scan stack“) ist in der Gesamtsuite wackelig. `school_input_test` scheiterte am 22.12.2026 im Sammellauf an einer gesperrten Temp-Datei, einzeln läuft er durch.
- Lokal Flutter 3.50.3, CI 3.44.8. `flutter run` ändert dadurch `pubspec.lock` und Plugin-Registranten.
