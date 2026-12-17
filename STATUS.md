# Status
Stand: 17.12.2026
## Zuletzt gemacht
- 17.12.2026: Browser-Anmeldung als echte HTML-Seite (Logo, Glas-Karte, große Felder, 2FA-Schritt, hell/dunkel): Bitwarden und Rechtsklick-Einfügen funktionieren, erscheint sofort. Server setzt Schutz-Header (CSP, kein Einbetten). Alter Service-Worker wird entfernt.
- 17.12.2026: Einstellungen im Browser aufgeräumt: Speicher und MCP weg, Windows-Sprachpakete weg, Updates zeigt „docker compose pull“. Abmelden im Browser führt direkt zur Anmeldeseite: Beim Start ohne Anmeldung werden übrige Bücher und der Sync-Stand aus dem Browser gelöscht (Konto wechseln geht). Kontoverwaltung nur noch im Browser als Admin, die App verweist dorthin. Jedes Main release baut das Server-Image als `:latest` und `:X.Y.Z`.
- 17.12.2026: Browser: Seiten mit Handschrift waren grau. Drei Ursachen behoben: Strichdateien kamen nicht mit (holt der Sync jetzt mit der Seite), dart:io-zlib fehlt im Browser (dort `archive`), Bit-Operationen im Browser 32-Bit (Varint-Decoder rechnet jetzt arithmetisch). Fehlt eine Strichdatei (z. B. Seiten aus einem älteren Browser-Stand), holt der Browser sie beim Öffnen der Seite nach und zeichnet neu.
- 17.12.2026: Browser-Ansicht schnell gemacht (Daniels Test mit echten Schulbüchern: leere/graue Seiten, Ruckeln). Ursache: Browser lud das ganze Original-PDF und kopierte jede Datei in die Notizbuch-Datei. Jetzt nur Vorschaubilder, vorab die nächsten 3, Dateien nur im Speicher und Browser-Cache. Lokal mit 3×40-MB-Büchern gemessen: größter Hänger 127 ms statt 30 s, Handyformat ohne PDF-Download.
- 17.12.2026: Branch `feat/web-view`: Stufe 3a gebaut, die Browser-Ansicht (Flutter Web, nur lesen). Der Sync-Server liefert Openote unter `/` aus. Anmelden im Browser, Notizbücher lesen, Bilder/PDFs bei Bedarf, bleibt nach Neuladen erhalten, Handy-Layout (Liste oder Seite), App-Icons. Docker-Image baut die Web-App in CI mit. Lokal im Browser gegen den Testserver geprüft (Desktop- und Handyformat). Flutter-Tests 2.749 bestanden, 20 übersprungen; Analyse ohne Fehler/Warnungen; 18 Rust-Tests grün.
- 17.12.2026: Release v0.8.129 (Sync-Server, Handy-Scan ohne App, MCP u. a.).
## Nächste Schritte
- Daniel testet Image `:latest` von `feat/web-view` (PR #12, offen, CI grün): Anmeldeseite mit Bitwarden/Rechtsklick-Einfügen, 2FA, Abmelden → Anmeldeseite, Konto wechseln, Handschrift, Schulbücher am Handy, „Zum Startbildschirm“.
- Danach auf Daniels Ja: PR #12 mergen, Image von `master` neu veröffentlichen.
- Danach: Stufe 3b (Bearbeiten im Browser) oder Stufe 4 (Karteikarten), erst brainstormen.
- Sync-Server: zweites Gerät, dann echte Notizen anmelden und Nextcloud abschalten.
- Daniel prüft Paket 1 in der App (docs/paket-1.md), restliche Geräteprüfungen aus TASKS.md.

## Offene Probleme
- Browser: Kalender, Code ausführen und Videos gibt es dort nicht. Alte PDF-Importe ohne Vorschau zeigen einen Hinweis, bis die Seite einmal in der App geöffnet wurde.
- Browser lädt CanvasKit und Ersatzschriften von Googles CDN (gstatic); CSP erlaubt das. Ganz ohne Fremd-Server ginge mit `--no-web-resources-cdn` (nicht gebaut).
- Bitwarden-Erkennung nur am Code geprüft, nicht mit echtem Bitwarden.
- `media_import_layout_test` („picked images continue the phone scan stack“) wackelig in der Gesamtsuite.
- Lokales Flutter 3.50.3, CI baut mit 3.44.8. macOS-Pakete nur ad-hoc signiert.
