# Status
Stand: 17.12.2026
## Zuletzt gemacht
- 17.12.2026: Release v0.8.129 (Sync-Server, Handy-Scan ohne App, MCP u. a.). Release-Test erlaubt jetzt `server.yml` bei Push/PR (PR #10).
- Branch `feat/sync-server` (von master): Stufe 2 gebaut. Rust-Server `rust/onote_server/` (Konten, 2FA, Sperre, seitenweiser Sync, Dateien, tägliches Backup auf zweites Volume, Wiederherstellen) mit Docker-Aufbau wie Vokora. App: Einstellungen ▸ Sync-Server, Sync-Wolke, Dreiwege-Zusammenführung. 17 Rust-Tests, 18 neue Flutter-Tests inkl. Ende-zu-Ende gegen den echten Server grün. 16.12.2026 von Daniel im Homelab geprüft: Image selbst gebaut, Anmeldung, Sync, Wiederherstellen aus dem Server (Test-Ordner) und Backup auf HDD funktionieren.
- Die lokale Codex-MCP-Verbindung im laufenden Windows-Flutter-Build verifiziert. Codex hat eine isolierte Testseite erstellt, beschrieben und wieder ausgelesen. Ein echtes PDF mit Wertetabelle wurde auf derselben Seite per MCP importiert. Die vier MyHandwrite-Antworten, der Lösungsweg, die Formel und der Graph wurden im gerenderten Seitenausschnitt geprüft.
- Lokaler MCP-Dienst startet mit Openote. Verbindung über die Einstellungen. Notizbuchübergreifendes Lesen und Bearbeiten mit Passcode-Schutz, gruppiertem Undo, PDF-Drucken und MyHandwrite. Flutter-Tests mit 2.722 bestandenen und 20 übersprungenen Tests. Analyse ohne Fehler oder Warnungen. Zusätzlich in einer separaten Windows-Flutter-Instanz mit Wegwerfnotizen geprüft: notizbuchübergreifende Bearbeitung, Strg+Z, direkter und geerbter Passcode nach lokalem Entsperren sowie nativer PDFium-Ausschnitt mit MyHandwrite und Formel.
- Strg+C und Strg+V für gemischte Kastenauswahlen zwischen Seiten geprüft, einschließlich einer neuen Seite mit fokussiertem Titel. Flutter-Tests mit 2.718 bestandenen und 20 übersprungenen Tests. Analyse ohne Fehler oder Warnungen (203 Hinweise).
- Feinschliff nach Daniels Test. Seitenkacheln mit Abstand, Seitengriffe auf Strichmitte, ein Eckgriff für Skalieren und Drehen. Schreibleiste oben gekürzt und links mit drei Farbspalten.
- Objekt-Raster durch dauerhaft aktive Kanten- und Größenhilfen ersetzt. Kamerafotos öffnen direkt den Zuschnitt mit Lupe. Browser-Ende-zu-Ende-Test und beide Schreibleisten-Screenshots geprüft.
- 16.12.2026: Paket 1 lokal gebaut. Alle 16 Punkte haben ihre Commit-ID in docs/paket-1.md. Darin stehen auch die Geräteprüfungen für Daniel.
- 16.12.2026: QR-Scanner im Chromium-Handyformat geprüft. Touch-Zuschnitt, Foto und zwei PDFs wurden im temporären Notizbuch gespeichert. Android-App und APK-Job entfernt, Release-Workflow für Desktop geprüft.
- 16.12.2026: Upstream-Abgleich mit v1.0.3 **abgeschlossen** und als v0.8.128 veröffentlicht. Entscheidungen und „Fest bei uns“ in docs/upstream-abgleich.md, Ablauf für den nächsten Abgleich ebenda.
- 16.12.2026: Aufgeräumt: 16 tote Funktionen ohne Aufrufer entfernt (u. a. alter Markdown-Import-Weg, Sync-Log-Leser, ungenutzte Panel-Schalter).
- 16.12.2026: Formelleiste kommt beim Erstellen/Anklicken einer Formel sofort, auch im Schreibmodus. Splitscreen behält die linke Leiste beim Wechsel der Hälfte.
- 16.12.2026: Verschiebeleiste und Start-Tab wie upstream (eigener Code), auch für Tabellen und Datei-Karten.
- 15.12.2026: Upstream-Pakete A–E (Speichern, Navigator, Editor, Stift/PDF, Mathe) übernommen; Details in docs/upstream-abgleich.md.
- 12.12.2026: Release v0.8.127.

## Nächste Schritte
- Sync-Server: noch offen ist der Test mit einem zweiten Gerät; danach echte Notizen anmelden und Nextcloud für den Ordner abschalten. Nächstes Vorhaben: Stufe 3 (Browser), erst brainstormen.
- Daniel prüft Paket 1 in der App und trägt „Getestet“ in docs/paket-1.md ein. Den neuen Zuschnitt auf dem Handy und die übrigen Nachbesserungen prüfen.
- Danach: Stufe 3 (Web/Handy-Ansicht) und übrige Vorhaben aus docs/ideen.md.
- Restliche Geräteprüfungen aus TASKS.md („Als Nächstes“); Touch-Korrekturen vom 11.12. von Daniel am 12.12. geprüft, laufen
- Auf GitHub 3–5 Issues als „good first issue“ markieren
- Ersten macOS- und Linux-Build prüfen

## Offene Probleme
- `media_import_layout_test` („picked images continue the phone scan stack“) schlug 1× in der Gesamtsuite fehl, einzeln und im zweiten Lauf grün: vermutlich wackelig
- Lokales Flutter 3.50.1, CI baut mit Flutter 3.44.8.
- macOS-Pakete nur ad-hoc signiert
