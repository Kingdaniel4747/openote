# Status
Stand: 17.12.2026
## Zuletzt gemacht
- 17.12.2026: Browser-Anmeldung als echte HTML-Seite (Logo, Glas-Karte, große Felder, 2FA-Schritt, hell/dunkel): Bitwarden und Rechtsklick-Einfügen funktionieren, erscheint sofort. Server setzt Schutz-Header (CSP, kein Einbetten). Alter Service-Worker wird entfernt.
- 17.12.2026: Einstellungen im Browser aufgeräumt: Speicher und MCP weg, Windows-Sprachpakete weg, Updates zeigt „docker compose pull“. Abmelden im Browser führt direkt zur Anmeldeseite: Beim Start ohne Anmeldung werden übrige Bücher und der Sync-Stand aus dem Browser gelöscht (Konto wechseln geht). Kontoverwaltung nur noch im Browser als Admin, die App verweist dorthin. Jedes Main release baut das Server-Image als `:latest` und `:X.Y.Z`.
- 17.12.2026: Browser: Seiten mit Handschrift waren grau. Drei Ursachen behoben: Strichdateien kamen nicht mit (holt der Sync jetzt mit der Seite), dart:io-zlib fehlt im Browser (dort `archive`), Bit-Operationen im Browser 32-Bit (Varint-Decoder rechnet jetzt arithmetisch). Fehlt eine Strichdatei (z. B. Seiten aus einem älteren Browser-Stand), holt der Browser sie beim Öffnen der Seite nach und zeichnet neu.
- 17.12.2026: Browser-Ansicht schnell gemacht (Daniels Test mit echten Schulbüchern: leere/graue Seiten, Ruckeln). Ursache: Browser lud das ganze Original-PDF und kopierte jede Datei in die Notizbuch-Datei. Jetzt nur Vorschaubilder, vorab die nächsten 3, Dateien nur im Speicher und Browser-Cache. Lokal mit 3×40-MB-Büchern gemessen: größter Hänger 127 ms statt 30 s, Handyformat ohne PDF-Download.
- 17.12.2026: Branch `feat/web-view`: Stufe 3a gebaut, die Browser-Ansicht (Flutter Web, nur lesen). Der Sync-Server liefert Openote unter `/` aus. Anmelden im Browser, Notizbücher lesen, Bilder/PDFs bei Bedarf, bleibt nach Neuladen erhalten, Handy-Layout (Liste oder Seite), App-Icons. Docker-Image baut die Web-App in CI mit. Lokal im Browser gegen den Testserver geprüft (Desktop- und Handyformat). Flutter-Tests 2.749 bestanden, 20 übersprungen; Analyse ohne Fehler/Warnungen; 18 Rust-Tests grün.
- 17.12.2026: Release v0.8.129 (Sync-Server, Handy-Scan ohne App, MCP u. a.).
- 16.12.2026: Sync-Server (Stufe 2) von Daniel im Homelab geprüft: Anmeldung, Sync, Wiederherstellen (Test-Ordner), Backup auf HDD. Image auf ghcr.io veröffentlicht.
- Lokaler MCP-Dienst, Strg+C/V für gemischte Auswahlen, Objekt-Hilfslinien, Schreibleiste: geprüft (Details in docs/features.md).
- 16.12.2026: Paket 1 gebaut (Commit-IDs in docs/paket-1.md), Upstream-Abgleich v1.0.3 abgeschlossen (v0.8.128).

## Nächste Schritte
- Daniel prüft die Browser-Ansicht: nach dem Merge das Image neu veröffentlichen, `https://<domain>` am Handy öffnen, anmelden, lesen, „Zum Startbildschirm“.
- Danach: Stufe 3b (Bearbeiten im Browser), Stufe 4 (Karteikarten) – erst brainstormen.
- Sync-Server: Test mit zweitem Gerät, dann echte Notizen anmelden und Nextcloud für den Ordner abschalten.
- Daniel prüft Paket 1 in der App und trägt „Getestet“ in docs/paket-1.md ein.
- Restliche Geräteprüfungen aus TASKS.md; erste macOS- und Linux-Builds prüfen.
- Auf GitHub 3–5 Issues als „good first issue“ markieren.

## Offene Probleme
- Browser: Kalender, Code ausführen und Videos gibt es dort nicht. Alte PDF-Importe ohne Vorschau zeigen einen Hinweis, bis die Seite einmal in der App geöffnet wurde. Echte Schulbücher am Handy nach der Reparatur noch ungeprüft.
- `media_import_layout_test` („picked images continue the phone scan stack“) schlägt selten in der Gesamtsuite fehl, einzeln grün: wackelig.
- Lokales Flutter 3.50.3, CI baut mit 3.44.8 (Web-Build in CI noch nicht gelaufen).
- macOS-Pakete nur ad-hoc signiert.
