# Features

Was es gibt und wo der Code liegt. Pfade ab `app/lib/`, außer sie beginnen mit `app/`, `rust/` oder `.github/`. Neues Feature: 1–3 Zeilen im passenden Abschnitt.

## Notizbücher und Navigator
- **Grundlage:** Notizbücher, Abschnitte, Gruppen, Seiten und Unterseiten mit lokalem Speichern (`store/`, `model/`).
- **Verwaltung:** Suche, Farben, Größe je Buch (Seiten / Bilder & Dateien), Speicherort, „Ordner öffnen“, Backup und Import (`ui/notebook_manager.dart`, `Repository.notebookStorage`).
- **Navigator:** eingeklappt mit quadratischen Seitenkacheln, „Neue Seite“ unter der Liste, Papierkorb im Fuß; merkt eingeklappte Seiten und Gruppen (`ui/sidebar.dart`, Einstellungen `collapsedPages`/`collapsedGroups`).
- **Gruppieren:** Abschnitt 0,5 s über einem anderen halten oder „In Gruppe verschieben“ ▸ „Neue Gruppe“ (`AppState.groupSections`, `moveSectionToNewGroup`).
- **Verschieben** von Seiten, Abschnitten und Gruppen in ein anderes Buch, mit Strg+Z/Y (`ui/node_move_dialog.dart`, `Repository.moveNodesToNotebook`, `_moveUndo`).
- **Duplizieren** im Rechtsklickmenü, Seite mit Unterseiten oder Abschnitt mit Seiten; nicht bei eigenem Passcode (`AppState.duplicateNode`).
- **Rückgängig** für Löschen und Anlegen von Seiten, Abschnitten, Gruppen; „Undo“ in der Lösch-Meldung (`_navUndo` in `state/app_state.dart`).
- **Rechtsklick auf leere Fläche:** neuer Abschnitt, neue Gruppe oder neue Seite (`_blankMenu` in `ui/sidebar.dart`).
- **Seite auf die offene Seite ziehen** legt einen Seitenlink an (`insertPageLink(at:)`, `canvas/page_canvas.dart`).
- **Neue Seite** übernimmt Linien, Raster und Breite der vorigen (`AppState.addPage`).
- **Passcodes:** „Bei jedem Öffnen“ entsperrt bis zum Seitenwechsel. Jedes Seitenfenster fragt separat, in einer Vorschau bleibt es gesperrt (`canvas/portal_view.dart`, `state/page_protection.dart`).

## Seite und Objekte
- **Freie Seite** mit Text, Handschrift, Formeln, Tabellen und Medien (`canvas/`, `editor/`).
- **Verschieben** frei, mit Hilfslinien an Kanten, Breiten und Höhen (`canvas/align_guides.dart`).
- **Rahmen:** Seitengriffe skalieren; der Eckgriff skaliert und dreht Bilder (`canvas/block_view.dart`).
- **Auswahlrechteck** nimmt, was mindestens zur Hälfte drin liegt (`marqueeCatches` in `canvas/page_canvas.dart`).
- **Gruppieren:** Strg+G / Strg+Umschalt+G oder Rechtsklick; steht in `content['group']` (`AppState.groupSelected`).
- **Kopieren:** Strg+C/V überträgt Kästen als Openote-Objekte auf andere Seiten, für andere Programme liegen Markdown und HTML bereit (`export/clipboard_export.dart`, `ui/app_shell.dart`). Einfügen landet unter dem zuletzt bearbeiteten Kasten (`pastePointUnderLastEdited`).
- **Gesperrte Bilder und PDF-Folien** sind Hintergrund; Rechtsklick sperrt oder entsperrt die ganze PDF (`AppState.setPdfLocked`).
- **Leertaste halten und ziehen** verschiebt die Seite (`spacePanHeld`). Beim Tippen rollt sie mit (`reveal` in `canvas/canvas_controller.dart`).

## Text
- **Strg+B/I/U ohne Wort** gilt für den nächsten Buchstaben, der Knopf leuchtet (`pendingMarks`, `editor/live_markdown_engine.dart`).
- **Links** zeigen nur ihre Wörter, Strg+K setzt, ändert oder entfernt sie (`ui/link_dialog.dart`).
- **Farben:** Strg+Umschalt+C wechselt die letzten zwei Textfarben (`toggleTextColor`). Markieren in beliebiger Farbe als `{{=RRGGBB text}}` (`toggleHighlight`, `markdown/md_render.dart`).
- **Tabellen:** Klick in die Zelle tippt dort, Tab in der letzten Zelle fügt eine Zeile an, Rechtsklick für Zeilen und Spalten, Ränder ziehbar (`editor/table_block_view.dart`).
- **Bild im Text:** Rücktaste oder Entf daneben löscht es ganz, Rechtsklick ▸ „Bild speichern unter…“ (`imageAwareDelete`).
- **Code-Box:** farbige Syntax, merkt die letzte Sprache, fragt vor dem ersten Ausführen (`editor/code_block_view.dart`, `code/`).
- **Strg+Y** wiederholt in jedem Textfeld (`redoInFocusedField` in `ui/app_shell.dart`).
- **Rechtschreibprüfung** für Text und Handschrift (`spell/`).

## Stift und Handschrift
- **Werkzeuge:** Stift, Kugelschreiber, Textmarker, Radierer; kompakte Schreibleiste oben oder links (`ui/command_bar.dart`, `ui/app_shell.dart`).
- **Lasso** wählt Handschrift, Kästen, Bilder und Graphen (`_gatherLassoedStrokes` in `canvas/page_canvas.dart`).
- **Eigene Handschrift (Beta):** Text als eigene Schrift einfügen (`ink/handwriting_profile.dart`, `ui/handwriting_dialog.dart`).
- **Handballenschutz** für Windows (`canvas/writing_touch_guard.dart`, `canvas/windows_touch_input.dart`).
- **Stift- und Touch-Test:** Einstellungen ▸ Stift und Touch ▸ „Test öffnen“ (`ui/pen_test_dialog.dart`).
- **Dateiformat** offen beschrieben: docs/handschrift-format.md.

## Mathe
- **Formeln und Graphen** mit Formelleiste und direktem Auswerten, auch im Schreibmodus (`math/`, `ui/math_bar.dart`).
- **Auswerten mit mehreren Variablen:** `v=u+a*t` fragt u, a und t ab (`math/substitute.dart`).
- **Eingabehilfen:** vorbefüllte Summe und Integral, markierter Teil + Klammer umschließt, Screenreader liest vor, Fehler in Lesersprache (`math/math_problem.dart`).

## Import und Export
- **PDF** importieren, beschriften, exportieren; dazu Markdown, JSON Canvas, InkML und ganze Bücher. Ein gemeinsames Exportfenster (`export/`, `ui/page_export_menu.dart`).
- **PDF-Export von Folien:** jede importierte PDF-Folie auf eigenem Blatt; dazu „2 pro Blatt“ (A4 hoch) und „4 pro Blatt“ (A4 quer) (`export/pdf_vector_export.dart`).
- **OneNote** lokal aus `.one` und `.onepkg`, mit verschachtelten Nummerierungen und Bildern in Tabellen (`rust/onote_core/src/onenote.rs`, `export/onenote_import.dart`).
- **CSV und XLSX** werden zu Tabellen, **SVG** zu einem Bild (`export/csv_import.dart`, `export/xlsx_import.dart`, `svgToPng` in `canvas/media_drop.dart`).
- **Handy-Scanner** per QR-Link für Android und iPhone: Foto mit Zuschnitt und Ecklupe, mehrere Bilder und PDFs (`app/assets/scanner.html`, `api/scanner_receiver.dart`, `api/scanner_import.dart`).

## Planer
- **Kalender** mit Aufgaben, Prüfungen und Erinnerungen. Der Zähler zeigt heute Fälliges, Überfälliges und wartende Erinnerungen (`planner/`, `state/planner_state.dart`, `ui/planner_panel.dart`).

## Karteikarten
- **Sammlung:** Ordner und Kartensätze pro Buch, Knopf im Navigator, ganze Seite mit Start, Sammlung, Suche und Erstellen. Ribbon und Seitenleisten verschwinden solange (`flashcards/flashcard_store.dart`, `flashcards/flashcards_page.dart`).
- **Kartensatz:** Karten eintragen, bearbeiten, umordnen, suchen; Einstellungen je Satz, persönliche Standards über das Zahnrad (`flashcards/ui/deck_view.dart`, `flashcards/ui/study_settings.dart`).
- **Lernen:** Karteikarten, Schreiben, Multiple Choice, Vokabeltest; mehrere Sätze gemeinsam, Runden fortsetzbar (`flashcards/learning.dart`, `flashcards/ui/study_view.dart`, `flashcards/study_source.dart`).
- **Flows:** Kartenauswahl aus mehreren Büchern, auf Wunsch täglich, wöchentlich oder monatlich neu gemischt (`flashcards/flow_*.dart`, `flashcards/ui/flow_editor.dart`).
- **Import/Export:** eigenes JSON (auch aus einem Chatbot-Prompt) mit Vorschau und Duplikatprüfung, ganze Sammlung als ZIP (`flashcards/import/`, `flashcards/ui/import_dialog.dart`, `flashcards/ui/transfer_actions.dart`).
- **MCP und Sync:** siehe unten.

## MCP
- **Lokaler Dienst** startet mit Openote: ungeschützte Seiten lesen und bearbeiten, PDFs und eigene Handschrift einfügen, Notizbuch mit Startseite anlegen, Änderungen gebündelt zurücknehmen (`api/mcp_server.dart`, `api/learning_access.dart`, `api/page_edit.dart`).
- **Sparsames Lesen:** Seitenlisten, einzelne Blöcke, PDF-Text mit Positionen im Ausschnitt (`api/pdf_region_text.dart`).
- **Karteikarten:** Sammlung lesen, Ordner und Sätze anlegen, Karten ergänzen, ändern, löschen (`api/flashcard_tools.dart`).

## Sync-Server und Browser
- **Server** (Docker, freiwillig): Konten mit 2FA und Sperre, seitenweiser Sync, tägliche Backups auf ein zweites Volume (`rust/onote_server/`, Anleitung im README dort).
- **In der App:** Einstellungen ▸ Sync-Server und Sync-Wolke neben Suche und Kalender (`sync/`, `ui/sync_settings_panel.dart`, `ui/sync_cloud_button.dart`). Karteikarten laufen mit.
- **Browser-Ansicht** unter der Server-Adresse, auch am Handy und offline: Notizen lesen, Karteikarten lernen und bearbeiten, Konten verwalten (`app/web/`, `core/browser_files_web.dart`, `rust/onote_server/src/web.rs`).
- **Test-Ordner:** nur bei `flutter run`, Schalter in Einstellungen ▸ Sync-Server; nutzt nach Neustart `Dokumente\Openote Test`, getrennt von echten Notizen (`core/test_workspace.dart`).

## Oberfläche
- **Darstellung:** Hell, Dunkel, „Midnight“, Oberflächengröße, Sprache nach System, Deutsch oder Englisch (`ui/settings_dialog.dart`, `theme/`, `l10n/`).
- **Splitscreen:** Die linke Navigatorleiste behält ihren Zustand (`AppState.adoptNavigatorView`).
- **Gemeinsame Bausteine:** `SettingsGroup`/`SettingsLabel` und `RoomyButtons`/`showRoomyDialog` mit 44-px-Knöpfen für Einstellungen und Karteikarten (`ui/settings_group.dart`, `ui/roomy_buttons.dart`).
