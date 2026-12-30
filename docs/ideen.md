# Ideen

Nur was noch nicht gebaut ist. Vor dem Bauen mit Daniel brainstormen und sein Go abwarten. Gebautes steht in docs/features.md.

## Grundsätze (Daniel, 16.12.2026)
- Openote bleibt eine Desktop-App; keine Handy-App.
- Scannen läuft immer über QR-Code und die Webseite vom Laptop, nie über den Server.
- Der Server ist freiwillig. Ohne ihn läuft alles offline.

## Browser: Notizseiten bearbeiten (Stufe 3b, zurückgestellt)
Nach den Karteikarten neu entscheiden (21.12.2026).
- Am Rechner fast das ganze Openote, zum Beispiel unter Linux ohne Installation. Was im Browser nicht geht (Bildschirmausschnitt, MCP, lokale Dateien), wird ausgegraut. Vorbild: Web-Demo von upstream mit `core/capabilities.dart`.
- Am Handy bleiben Notizseiten zum Lesen; dazu PDFs herunterladen.
- Offen: Kalender online ansehen oder ganz weglassen. Ungeprüft: wie lange iOS Offline-Daten behält.

## Sync
- Videos, Erinnerungen und Einstellungen mitsynchronisieren.
- Passkey als zweiter Faktor (heute TOTP).

## MCP
- Lernsitzungen fortsetzen: Die KI notiert auf der Lernseite, was sitzt, was offen ist und was als Nächstes kommt.
- PDF-Lücken und -Tabellen in Handschrift ausfüllen, sonst daneben schreiben. Stand der heutigen Umsetzung vorher prüfen.

## Karteikarten
- Handschrift oder Bild auf Karten (nur Modus Karteikarten).
- Vokabel-Block in einer Seite.

## Backup ohne Server (Stufe 6, zuletzt)
Für Klassenkameraden: automatisch als ZIP in einen Ordner wie OneDrive (kostenlos nur 5 GB, Daniel liegt bei fast 4 GB) oder über GitHub.

## Windows für Arm64
Nativer Installer für Laptops mit Arm-Prozessor samt passendem Updater. Fertig, aber nie gebaut: nur lokal auf Daniels PC im Branch `feat/pdf-export-folien` (Commit 0b6431f). Erst „Build Windows package“ testen: Ein fehlschlagender Arm-Job blockiert das ganze Release.

## Design leicht überarbeiten
Daniel möchte das Aussehen bald etwas auffrischen (30.12.2026). Im Grundprinzip bleibt alles gleich, nur Kleinigkeiten wie Rundungen und Verschiebungen. Ausgangspunkt ist DESIGN.md.

## Kalender-Umbau
Daniel gefällt der Kalender nicht ganz, das Original fand er etwas besser. Der Zähler ist schon repariert.

## Gestrichen
- Hinweis „Als App installieren“ am Handy (Daniel, 21.12.2026).

## Messwerte für spätere Entscheidungen
**Handy-Browser über http im WLAN (16.12.2026, Android 10 mit Chrome 159, iPhone mit Safari 27.2):** Kamerafoto und Mehrfachauswahl aus der Galerie gehen auf beiden. Live-Kamera, Offline-Speicher und Service Worker brauchen https. Automatische Kantenerkennung gibt es im Browser nicht.

**MCP an einem Arbeitsblatt (16.12.2026, Median aus 8 Läufen, Tokens geschätzt):**

| | Alt, ganzes Seitenbild | Alt, Bildausschnitt | Neu |
|---|---|---|---|
| Aufrufe | 8 + Notizbuch per Hand | 8 + Notizbuch per Hand | 6 |
| Dauer in Openote | 404 ms | 345 ms | 254 ms |
| Daten ans Modell | ~4 500 Tokens | ~2 600 Tokens | ~1 600 Tokens |
