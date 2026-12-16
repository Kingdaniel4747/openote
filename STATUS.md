# Status
Stand: 16.12.2026
## Zuletzt gemacht
- 16.12.2026: Upstream-Abgleich (A–F) nach master übernommen und als Release v0.8.128 veröffentlicht (alle Plattformen grün; macOS-Job brauchte einen Neustart, weil GitHub keinen Runner zuteilte). Release-Notizen in TASKS.md.
- 16.12.2026: Formelleiste kommt jetzt beim Erstellen/Anklicken einer Formel sofort (auch im Schreibmodus, dort unten über der Seite). Splitscreen: linke Leiste (Abschnitte oben, Breiten, Einklappen, eingeklappte Seiten/Gruppen) bleibt beim Wechsel der Hälfte gleich.
- 16.12.2026: Verschiebeleiste wie upstream (ein Umriss, Drehen/Duplizieren/Löschen rechts), jetzt auch für Tabellen und Datei-Karten; Start-Tab im Aussehen und Aufbau von upstream (Felder für Format/Schrift/Größe, Symbolknöpfe, Farb-Split, Tag-Menü).
- 16.12.2026: Upstream-Oberfläche mit adaptiven Werkzeugleisten, neuer Formelleiste, Kastenrahmen und den freigegebenen Punkten F1–F14 abgeglichen.
- 15.12.2026: Paket E1–E5 (Mathe von upstream): Auswerten mit mehreren Variablen, vorbefüllte Operatoren, Umklammern, Formeln für Screenreader, Graph-Fixes. A15 abgelehnt. 2717 Tests grün.
- 15.12.2026: Paket D12–D16 (D14 war da): Stift- und Touch-Test, Finger-Verschieben bei Zoom korrigiert, Handschrift-Format dokumentiert. Bereich D fertig. 2651 Tests grün.
- 15.12.2026: Paket D8–D11 (D13 war strenger da): Markieren in jeder Farbe, gesperrte PDF-Folien als Hintergrund + ganze PDF sperren, Auswahlrechteck nimmt nur Überdecktes. 2643 Tests grün.
- 15.12.2026: Paket D3–D7 (D6 war da): Leertaste+Ziehen verschiebt, Lasso fängt Kästen und schweißt Handschrift nicht mehr zusammen, Strg+Umschalt+C tauscht letzte zwei Farben. 2632 Tests grün.
- 15.12.2026: Paket C7/C16/C17 (C18, D1 waren da): Seite rollt beim Tippen mit, Formeln nicht mehr bei jedem Tastendruck neu berechnet, Code-Box Farben/letzte Sprache/Nachfrage. 2629 Tests grün.
- 15.12.2026: Paket C11–C15: Bild im Text ganz löschen + speichern unter, SVG als Bild, Gruppieren (Strg+G), Strg+Y in Textfeldern; flutter_svg direkt eingetragen (war schon im Lock). 2624 Tests grün.
- 15.12.2026: Paket C4/C5/C8/C9/C10: Tabellen (Klick in Zelle, Tab = neue Zeile, Zellmenü, Spalten ziehen), Strg+V unter letztem Kasten, Kopieren legt Markdown + HTML ab (export/clipboard_export.dart). 2617 Tests grün.
- 15.12.2026: Paket B10/B11/C1/C2/C3/C6: Duplizieren, Papier wird übernommen, Strg+B für das Nächste, Fett-Wort löschen ohne Reste, Links nur als Wörter + Strg+K (ui/link_dialog.dart). 2607 Tests grün.
- 15.12.2026: B7 war schon da, B8 abgelehnt. B9: Seite aus dem Navigator auf die offene Seite ziehen = Seitenlink an der Drop-Stelle (page_canvas.dart). 2597 Tests grün.
- 15.12.2026: Strg+Z/Strg+Y für den Navigator: letzte gelöschte oder neu angelegte Seite/Abschnitt/Gruppe zurücknehmen und wiederholen; Lösch-Meldung („Moved X to the recycle bin“, Taste und Menü) hat „Undo“ (`_navUndo`/`_navRedo` in app_state.dart)
- 15.12.2026: Entf löscht einen Abschnitt/eine Gruppe nur noch, wenn er/sie zuletzt angeklickt wurde (vorher reichte früherer Klick)
- 15.12.2026: Kopierte Bilder/PDFs/Dateien in ein anderes Notizbuch eingefügt bringen ihre Daten mit (vorher leer)
- 15.12.2026: OneNote-Import speichert Bilder mit echtem Format (vorher alles PNG → Export schrieb JPEGs als .png)
- 15.12.2026: Eingeklappte Seiten/Gruppen bleiben nach Neustart eingeklappt (Workspace-Einstellungen `collapsedPages`/`collapsedGroups`). Abgleich mit Upstream läuft Punkt für Punkt: docs/upstream-abgleich.md
- 15.12.2026: Sicherheitslücke geschlossen: SQL-Box kann per `ATTACH`/`VACUUM INTO` keine Dateien mehr anlegen (SQLite-Limit, sonst kein Lauf; `code/code_runner.dart`, Test in `code_runner_test.dart`). Idee aus Upstream icmric/openote 1.0.3. Branch `fix/sql-box-no-attach`
- 12.12.2026: Release v0.8.127 veröffentlicht (alle Plattformen grün). Windows-Workflow installiert jetzt unzip vor dem Flutter-Setup

## Nächste Schritte
- Restliche Geräteprüfungen aus TASKS.md („Als Nächstes“); Touch-Korrekturen vom 11.12. von Daniel am 12.12. geprüft, laufen
- Auf GitHub 3–5 Issues als „good first issue“ markieren
- Ersten macOS- und Linux-Build prüfen

## Offene Probleme
- `media_import_layout_test` („picked images continue the phone scan stack“) schlug 1× in der Gesamtsuite fehl, einzeln und im zweiten Lauf grün: vermutlich wackelig
- Lokal Flutter 3.50.1, CI baut mit 3.44.8. Analyse A21 ohne Warnungen/Fehler. Neben material.dart meldet Flutter drei bestehende Hinweise zu GlobalMaterialLocalizations in learning_access_test.dart.
- macOS-Pakete nur ad-hoc signiert
