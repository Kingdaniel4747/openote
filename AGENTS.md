# Openote

Freie OneNote-Alternative für Stift und Touch. Flutter-App (`app/`), Rust-Kern (`rust/onote_core/`), Sync-Server (`rust/onote_server/`), Website (`website/`).

Globale Regeln und Skill-Kompass: Dokumente\brain\AGENTS.md · Projektkarte: Dokumente\brain\projects\Openote.md

## Was wann lesen
Zuerst STATUS.md, danach nur, was die Aufgabe braucht. Bei Widerspruch gilt der Code; die Doku dann mitkorrigieren.

| Aufgabe | Datei |
|---|---|
| Stand, nächste Schritte, offene Probleme | STATUS.md |
| Code finden oder ändern | ARCHITECTURE.md, nur den passenden Abschnitt |
| Gibt es die Funktion schon, wo liegt sie? | docs/features.md |
| Verhalten der Bedienung ändern, Funktion hinzufügen oder entfernen | PRODUCT.md |
| Etwas grundsätzlich anders lösen | docs/entscheidungen.md |
| UI bauen | DESIGN.md, `app/lib/theme/` |
| Windows-Build scheitert; PDF, Stift, Import, Tests oder CI ändern | LEARNINGS.md |
| Release, Paket-Build, Website | docs/release.md |
| Release-Notizen, Geräteprüfungen | TASKS.md |
| Neue Idee, nächste Ausbaustufe | docs/ideen.md |
| Upstream (icmric/openote) vergleichen | docs/upstream-abgleich.md |
| Handschrift-Bytes lesen | docs/handschrift-format.md |
| Server aufsetzen oder bedienen | rust/onote_server/README.md |

## Befehle
In `app/`: `flutter run` · `flutter analyze` · `flutter test test/<datei>_test.dart`
In `rust/onote_core/` und `rust/onote_server/`: `cargo test`
Im Hauptordner (Release-Skripte): `node --test .github/scripts/*.test.mjs`

## Regeln
- **Daten:** Bestehende Notizformate, unbekannte Blöcke, Sicherungen und die QR-Übertragung funktionieren nach jeder Änderung weiter. `Dokumente\Openote` enthält Daniels echte Schulbücher: beim Entwickeln und Testen nie öffnen, verändern oder löschen, dafür gibt es `Dokumente\Openote Test`. Zum Testen deshalb nie `--release`. Will Daniel mit seinen Notizen lernen, darf die KI sie über MCP lesen und ergänzen.
- **Umfang:** Kleine, gezielte Änderungen. Vorhandene lokale Änderungen bleiben erhalten.
- **Pakete:** Fixes als lokale Kopie unter `app/third_party/`. SDK und Pub-Cache bleiben unverändert, Paketupdates nur einzeln und begründet.
- **Tests:** Regressionstests bleiben. Schlägt einer fehl, den Fehler beheben. Tests entfernter Funktionen dürfen mit weg. Reine Doku-Änderungen brauchen keine Testsuite.
- **Geräteprüfung:** macht Daniel. Neue Prüfpunkte in TASKS.md eintragen.
- **Git:** Fertige Aufgabe → eigener Branch, Push, PR. Merge nur auf Daniels Ja, Release nur auf seinen ausdrücklichen Auftrag.
- **Privates:** Schlüssel, persönliche Notizen und lokale Testdaten gehören nicht ins Repo.
