# Paket 1: Kleinigkeiten + Scanner-Webseite

Freigegeben von Daniel am 16.12.2026. Alles hier wird gebaut. Server, Sync, Karteikarten und MCP kommen erst danach (docs/ideen.md).

## Checkliste
Der bauende Chat trägt **Gebaut** ein (✔ plus Commit). Daniel testet in der App und trägt **Getestet** ein (✔ geht · ✘ geht nicht, mit Notiz). Erst wenn alles ✔ ist, ist Paket 1 fertig.

| Nr | Was | Gebaut | Getestet | Notiz |
|---|---|---|---|---|
| 1 | Wortzahl komplett entfernt | ✔ 3beb7b2 | | |
| 2 | Knopf „Seitenübersicht“ und seine Panels (Gliederung, Tags, Links) entfernt | ✔ f481e86 | | |
| 3 | „Zuletzt“ im Navigator entfernt, nur der Papierkorb bleibt unten | ✔ 3847dc3 | | |
| 4 | Eingeklappter Navigator: Seiten-Kacheln so groß wie eine Seitenzeile | ✔ b6cf86c | | |
| 5 | „+ Neue Seite“ direkt unter der letzten Seite | ✔ f00c964 | | |
| 6 | Eckgriff sitzt außen auf der Ecke | ✔ cb55636 | | |
| 7 | Ovale Seitengriffe mittig auf der Linie und deckend | ✔ 0729a40 | | |
| 8 | Drehknopf in der Leiste weg, Eckgriff skaliert und dreht | ✔ d5b7d5a | | |
| 9 | Schreibmodus-Leiste: alles sichtbar, Beschriftung unten | ✔ ad06462 | | |
| 10 | Schreibmodus-Leiste links (senkrecht): lesbar, nichts gequetscht | ✔ 1d809f9 | | |
| 11 | Kalender-Zähler zeigt keine dauerhafte „1“ mehr | ✔ f76c940 | | |
| 12 | Einfügen ▸ Handy: QR-Code öffnet eine Webseite (Android und iPhone) | ✔ 87f91ea | | |
| 13 | Webseite: Foto aufnehmen, mehrere Bilder/PDFs wählen | ✔ ca71ec4 | | |
| 14 | Webseite: Zuschneiden auf dem Handy (vier Ecken, entzerrt) | ✔ 76b8549 | | |
| 15 | Gesendete Scans landen in Openote wie bisher | ✔ 233e870 | | |
| 16 | Android-Scanner-App komplett entfernt, Release baut ohne APK | ✔ 5fdabc2 | | |

## Was genau (für den bauenden Chat)

**1. Wortzahl weg.** Die Anzeige im Tab „Seite“ und die Funktion selbst: `ui/page_word_count.dart` plus Aufrufe in `ui/command_bar.dart` und `ui/object_row.dart`. Daniel braucht das nicht.

**2. Seitenübersicht weg.** Der Knopf rechts neben der Wortzahl und die Panels, die nur darüber erreichbar sind (`pageOverviewViews` in `state/app_state.dart`: Gliederung, Tags, Links). Vorher prüfen, ob die Panels sonst noch irgendwo aufgerufen werden, und nur löschen, was dann tot ist. Das Tag-Menü im Start-Tab bleibt, Seitenlinks im Text auch.

**3. „Zuletzt“ weg.** Den Eintrag im Navigator-Fuß (`ui/sidebar.dart`, `place(Icons.history, 'Recent', …)`) samt der Funktion (`recentPages` und die Ansicht dazu in `state/app_state.dart`). Achtung: `lastPages` (Notizbuch öffnet auf der zuletzt offenen Seite) ist etwas anderes und bleibt.

**4. Eingeklappter Navigator.** Die Seiten-Kacheln sind gerade größer als nötig. Sie sollen quadratisch sein, genauso hoch wie eine Seitenzeile im offenen Navigator (zum Beispiel „Untitled Page“), mit demselben Seitensymbol. Code: `ui/sidebar.dart` (`navCollapsed`).

**5. „+ Neue Seite“.** Das Plus steht direkt unter der letzten Seite statt ganz unten in der Leiste, genau wie bei den Abschnitten oben (dort sitzt das Plus neben dem letzten Abschnitt).

**6. Eckgriff.** Der Griff unten rechts sitzt außen auf der Ecke des Rahmens. Kein Teil davon darf nach innen in den Kasten ragen. Code: `canvas/block_view.dart`. Gilt für alle Kästen mit Rahmen (Text, Code, Bild, PDF, Tabelle, Datei).

**7. Ovale Griffe.** Die Griffe an den Seiten zum Skalieren sitzen genau mittig auf der Rahmenlinie und sind deckend gefüllt, nicht durchsichtig.

**8. Skalieren und Drehen am selben Eckgriff.** Ziehen entlang der Diagonale skaliert. Beim Bild führt eine Bewegung um die Bildmitte zum Drehen, auch nach einem geraden Zug. Beim Loslassen endet die Geste. Einmal Strg+Z nimmt die gesamte Bewegung zurück.

**9. Kompakte Schreibleiste oben.** Werkzeuge stehen beschriftet in der oberen Zeile, Farben und Stiftdicke darunter.

**10. Schreibleiste links.** Prüfen, ob die schmale Leiste mit einer durchgängigen Fläche und drei Farbspalten passt und die Beschriftungen lesbar sind.

**11. Kalender-Zähler.** Ursache: `_PlannerButton` in `ui/command_bar.dart` zählt *jede* offene Aufgabe, Prüfung und Erinnerung, egal wann. Neu wie im Original:
- Gezählt wird nur, was **heute fällig oder überfällig** ist, plus wartende Erinnerungen.
- Ab 10 steht „9+“ da.
- Rot nur bei Überfälligem.
- Der Tooltip sagt, was gezählt wird.

Der große Kalender-Umbau kommt später.

**12–15. Scanner-Webseite.** Einfügen ▸ Handy (`showScannerPairingDialog`) zeigt weiter einen QR-Code, der jetzt aber einen Link enthält: `http://<aktuelle IP>:<Port>/?t=<Token>`. Diesen Code scannt man mit der normalen Handy-Kamera, und der Browser öffnet die Seite. Es wird nichts installiert, und jedes Mal kommt ein frischer Code, weil sich die IP je nach Netz ändert.
- Ausgeliefert wird die Seite von `api/scanner_receiver.dart`. Sicherheitsregeln dort beibehalten:
  - zufälliger Token
  - Größenlimit
  - läuft nur bei offenem Dialog
  - kein Endpunkt gibt Notizbuchdaten heraus
- Ohne gültigen Token bekommt man auch die Seite nicht.
- Inhalt der Seite: Sie sieht aus wie die bisherige Scanner-App und ist eine einzelne, kleine HTML-Datei ohne externe Abhängigkeiten.
  - Beim Bestätigen eines Kamerafotos öffnet sich der Zuschnitt direkt. **Foto aufnehmen** läuft über `<input type="file" accept="image/*" capture="environment">`
  - **Bilder/PDFs wählen** mit Mehrfachauswahl
  - mehrere Seiten sammeln
  - **Zuschneiden** mit vier Ecken und perspektivischer Entzerrung. Beim Ziehen zeigt die Lupe die aktive Ecke vergrößert.
  - **Senden**
- Am 16.12.2026 getestet: Über http gehen auf Android (Chrome) und iPhone (Safari) Kamera-Foto und Galerie-Upload. Live-Kamera und Service Worker gehen nicht und werden auch nicht gebraucht.
- Die Scans landen in Openote genauso wie heute aus der App (`api/scanner_import.dart`).
- Tests: Seite nur mit Token, Upload mit falschem Token wird abgelehnt, Größenlimit.
- Grenzen in den Dialog schreiben: Handy und Laptop müssen im selben WLAN sein, Schul-WLANs blockieren das oft, dann den Handy-Hotspot nutzen. Beim ersten Mal fragt die Windows-Firewall.

**16. Android-App löschen.** Erst wenn 12–15 laufen. Dazu gehört:
- der Ordner `scanner/`
- der APK-Job und die APK-Teile in `.github/workflows/release.yml` und `.github/scripts/` (samt deren Tests)
- `app/test/release_assets_test.dart` und `phone_scanner_test.dart`, soweit sie die App betreffen
- die Doku: README, ARCHITECTURE, CONTRIBUTING, PRODUCT, TASKS und die Issue-Vorlage
- die Regel „Windows-App und Android-Scanner bleiben gemeinsam“ in `AGENTS.md`
- in `docs/entscheidungen.md` „Android nur Scanner“ durch eine neue Zeile ersetzen

Vorher mit `git grep -i scanner` alles finden. Den Empfänger und den Import im Desktop behalten, die Webseite braucht sie.

## Nachtest der Ausrichtung

Kästen lassen sich frei verschieben. Zieh zwei Kästen nahe an eine gemeinsame Kante und gib ihnen über den Seitengriff dieselbe Breite oder Höhe. Die passende Hilfslinie erscheint beim Ziehen und der Kasten bleibt nach dem Loslassen an der eingerasteten Position. Das Schreibraster lässt sich weiterhin als Papierhintergrund wählen.

## Regeln für den bauenden Chat
- Erst `AGENTS.md`, `STATUS.md` und diese Datei lesen, DESIGN.md bei UI.
- Punkt für Punkt bauen, nach jedem Punkt die Zeile „Gebaut“ ausfüllen.
- Am Ende `flutter analyze` und `flutter test`, dann STATUS.md, docs/features.md und docs/entscheidungen.md aktualisieren.
- Nur committen, **nicht pushen und kein Release**, bis Daniel getestet hat.
- Bestehende Regressionstests nicht löschen, um Fehler zu verstecken. Tests von entfernten Funktionen dürfen mitgelöscht werden.
