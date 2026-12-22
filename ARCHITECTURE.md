# Architektur

Einstiegspunkte, Datenflüsse und Regeln, die man dem Code nicht sofort ansieht. Nur den Abschnitt lesen, den die Aufgabe berührt. Stolperstellen: LEARNINGS.md. Builds und Release: docs/release.md.

**Abschnitte:** Überblick · Speicherung · Text und Mathe · Stift und Radierer · Touch und Handballenschutz · Eigene Handschrift · Navigator und Menüs · Planer · Import und Export · PDF-Anzeige · Start und Ende · Karteikarten · Handy-Scanner · MCP · Sync-Server · Browser-Ansicht · Native Teile

Pfade ab `app/lib/`, außer sie beginnen mit `app/`, `rust/` oder `packaging/`. Tests liegen in `app/test/`.

## Überblick

| Bereich | Einstieg |
|---|---|
| Start, Workspace, Lebenszyklus | `main.dart` |
| Zustand, Speichern, Undo | `state/app_state.dart` |
| Oberfläche, Navigation, Menüs | `ui/` (Rahmen: `ui/app_shell.dart`) |
| Seitenfläche, Kamera, Eingaben | `canvas/` |
| Text- und Objekteditoren | `editor/`, `markdown/` |
| Formeln und Graphen | `math/` |
| Handschrift-Daten | `ink/` |
| PDF und Video | `media/` |
| Import und Export | `export/` |
| Datenmodell und Persistenz | `model/`, `store/` |
| Planer | `planner/`, `state/planner_state.dart`, `state/study_state.dart` (nur Prüfungsdaten) |
| Karteikarten | `flashcards/` |
| Scanner und MCP | `api/` |
| Sync | `sync/` |
| Plattform-Unterschiede, Rust-Anbindung | `core/`, `platform/` |
| Farben, Schrift, Abstände | `theme/` (einzige Quelle) |
| Übersetzungen | `l10n/` |

Außerhalb der App: `rust/onote_core/` (nativer Kern), `rust/onote_server/` (Sync-Server), `packaging/` (Installer), `website/`, `.github/`.

## Speicherung

Maßgeblich: `store/repository.dart`, `store/database.dart`, `store/notebook_writer.dart`, `store/media_store.dart`.

- `Repository` verwaltet `workspace.json`, Notizbücher und Papierkorb. Jedes Buch ist ein `.onotebook`-Ordner mit `.onote`-SQLite-Container; seine Medien liegen daneben.
- `page_mirror` enthält den maßgeblichen Seiteninhalt als JSON (`onote-page/1`: pageId, Seiteneigenschaften, Blöcke). Unbekannte Blockinhalte verlustfrei erhalten. Struktur, Blob-/Referenzindizes und Papierkorb bleiben konsistent.
- **Abgleich:** beim Start und beim Öffnen der Notizbuchverwaltung, flach und ohne Medien zu dekodieren. Fehlt `workspace.json`, wird die Liste aus Containern und Ordnern (auch `Recycle Bin`) rekonstruiert. Gelöschte Bücher bleiben gelöscht; bei unbekanntem Löschdatum beginnt eine neue Frist.
- **Identität:** Jeder Container kennt seine Notizbuch-ID. Umbenennungen im Explorer werden darüber dem Buch zugeordnet und auf die übrigen Namen übertragen. Lose Container bekommen einen eigenen Ordner, wiederhergestellte Kopien eine eigene Identität.
- **Namen:** Anzeigename, Ordner und Container heißen gleich. Bei Kollision wird nummeriert (`Informatik 2`); Papierkorb und vorhandene Ordner zählen mit.
- **Backups** enthalten konsistente Containerkopien samt Papierkorb, passende Medien und alte externe Blobs. Offene SQLite-Dateien nie direkt kopieren. Alte Originale werden dabei nicht aufgeräumt.
- App-Passcodes verschlüsseln die Datei nicht.

## Text und Mathe

Text wird als Markdown gespeichert, Mathematik als LaTeX. Der eigene Editor (`editor/live_markdown_engine.dart`) verwaltet Darstellung und Quelltextposition getrennt: Jede Änderung muss Caret, Auswahl und Inline-Objekte zusammenhalten.

## Stift und Radierer

- `canvas/page_canvas.dart` erfasst Striche; kurze Tupfer bleiben als Punkte. `canvas/ink_painter.dart` zeichnet und erkennt auch Änderungen mitten in der Liste.
- `canvas/ink_eraser.dart` schneidet Striche gegen die gesamte überstrichene Fläche und interpoliert Druck, Neigung und Zeit. Undo und Speichern schließen am Gestenende ab.
- Der Strichcache prüft Zeitstempel **und** Identität der Rohliste, damit Undo neu zeichnet. Radieren und Lasso-Änderungen (`brush.color`, `brush.size`) machen alte Ink-Blob-Referenzen vor dem Speichern ungültig.
- Stifttaste und Hover: `canvas/windows_pen_buttons.dart` und der Windows-Runner.
- Bytes und Block-Verweis: `ink/ink_codec.dart`, `ink/ink_storage.dart`, beschrieben in docs/handschrift-format.md.
- Referenz für Schnittintervalle: [Xournal++](https://github.com/xournalpp/xournalpp/tree/master/src/core/control/tools).

Tests: `ink_eraser`, `ink_storage`, `ink_codec`, `windows_pen_buttons`, `drawing_regressions` (jeweils `_test.dart`).

## Touch und Handballenschutz

- `runner/touch_input.cpp` (in `app/windows/`) und `canvas/windows_touch_input.dart` lesen Windows-Confidence und Kontaktfläche und rechnen DPI vor dem Hit-Test um. Der Runner verbraucht nur übernommene Touch-Folgen; Stift, Maus und ältere Runner behalten den Engine-Pfad.
- Verlorene Confidence bricht genau diesen Kontakt ab und sperrt ihn bis zum Abheben. Fokus- oder Capture-Verlust beendet die Folge ohne Klick. Bestätigte Finger dürfen auch während eines Stiftstrichs schieben und zoomen.
- `canvas/writing_touch_guard.dart` verfolgt Stiftkontakte je physischem Gerät. Neuer Kontakt oder Hover bereinigt verlorene Endmeldungen nur desselben Geräts.
- `registerControlTarget` erlaubt frische Fingertipps nach dem Abheben auf sichtbare Dialogknöpfe, nie auf das Schreibfeld. Beim Dialogabbau abmelden.

Tests: `windows_touch_input`, `writing_touch_guard`; nativ `app/test/native/touch_input_test.cpp` (MSVC C++20, `/MD`, Flutter-Wrapper und Engine-Libs).

## Eigene Handschrift

Bedienregeln stehen in PRODUCT.md.

- `ink/handwriting_profile.dart` speichert Zeichenvarianten als Strichpfade und setzt Text mit Umbruch in seitenabsolute `Stroke`s um. `isComplete` sperrt auch die Erzeugung selbst.
- Das Profil liegt lokal in der Workspace-Einstellung `handwritingProfileBeta`, unabhängig von Notizbüchern. Zurücksetzen ändert keine Seite.
- `ui/handwriting_dialog.dart` führt durch die Einrichtung; der nächste Schritt ergibt sich aus den gespeicherten Vorlagen. `ui/handwriting_pad.dart` kapselt Entwurf, Strich-/Radierer-Undo und Darstellung.
- Das gespeicherte Koordinatensystem ist 220×160 mit `letterHeight`, das sichtbare Feld 160 Pixel breit. Eine andere Anzeigegröße ändert weder Proben noch Ausgabe.
- Aufnahme mit `ballpoint`, `sampleSize = 2.5` und konstantem Druck 0,5. `fixedSample` vereinheitlicht alte Vorlagen nur in der Darstellung.
- Das Schreibfeld beobachtet globale End-/Hover-/Removed-Meldungen und den Fokus. Aufgezeichnetes bleibt im Entwurf, ausdrückliches Cancel stellt den Vorzustand her. Observer und Pointer-Route beim Abbau entfernen.
- Regler: Höhe 7–60, Breite 100–900, Wortabstand 0,25–2, Zeilenabstand 0,5–2. Beide Hälften skalieren getrennt, damit der Standard mittig steht. Feste Papierbreite begrenzt immer.
- `AppState.insertHandwriting` fügt gewöhnliche Ink-Blöcke ein.

Tests: `handwriting_profile`, `handwriting_beta`, `handwriting_pad`, `writing_touch_guard`.

## Navigator und Menüs

- `ui/inline_section_strip.dart`: gemeinsame Verschiebelogik für Sektionstabs und Listen (Griffpunkt, Animation, Randscrollen, Unterseitenvorschau nach 500 ms). Eingebunden in `ui/sidebar.dart` und `ui/app_shell.dart`; die eingeklappte Leiste nutzt dieselbe `_PageList`.
- `AppState.reorderNode`, `reorderPageTree` und `makeSubpageOf` speichern Reihenfolge und Seitenbäume.
- `ui/node_context_menu.dart`: Kontextmenü; `NavigatorHoldMenu` vereinheitlicht den Langdruck (600 ms).
- `ui/insert_catalog.dart`: gemeinsamer Einfügen-Katalog für Ribbon und Canvas-Menü.
- **Verschieben zwischen Büchern:** `ui/node_move_dialog.dart` wählt das Ziel. `AppState.moveNodeTo` sichert offene Editoren und wartet auf Medienimporte. `Repository.moveNodesToNotebook` schreibt erst das vollständige Ziel (Seiten-JSON, Blobs, Medien, Passcodes) und entfernt dann die Quelle. Planerlinks folgen; gelöschte Seiten bleiben im Ziel wiederherstellbar.

Tests: `node_move`, `page_context_menu`, `sidebar_page_reorder`, `sidebar_section_reorder`, `section_tabs_navigation`.

## Planer

- `ui/planner_panel.dart` hält Entwürfe je Tag und Eintrag sowie die feste Aktionsleiste; `ui/planner_entry_editor.dart` bearbeitet direkt unter dem Monatsraster (`ui/month_grid.dart`).
- `Reminder.color` ist ein optionaler Farbschlüssel. Neue Einträge sind ganztägig; Bearbeiten erhält alte Uhrzeiten sowie Notizbuch- und Seiten-IDs.

## Import und Export

| Aufgabe | Einstieg |
|---|---|
| Fortschritt und Dialog-Lebensdauer | `ui/transfer_progress.dart` |
| Dateiauswahl | `ui/insert_catalog.dart` |
| PDF-Quelle, Vorschauen, Platzierungsmodi | `export/pdf_import.dart` |
| Handy-Dateien auf der gekoppelten Seite | `api/scanner_import.dart` |
| Drop und Zwischenablage | `canvas/media_drop.dart`, `canvas/page_canvas.dart`, `ui/app_shell.dart` |
| Originale zusammenfassen und speichern | `core/original_download.dart`, `ui/selection_toolbar.dart` |
| Seitenexport | `ui/page_export_menu.dart`; Formate in `export/` |
| Notizbuch-Import, Backup | `ui/notebook_manager.dart`, `state/app_state.dart` |

- **Platzierung:** `AppState.mediaImportPlacement` ist die einzige Stelle für Bilder, PDFs und Scans. Sie rechnet mit sichtbaren Blockgrenzen samt Rotation, sonst mit `naturalW`/`naturalH` oder einem Seitenverhältnis. Für Seiten außerhalb des Bildschirms zählen deren eigene Daten. Der erste Import beginnt 44 Pixel unter dem Titelbereich; leere Textfelder zählen nicht.
- **Reihenfolge:** `AppState.runMediaImport` serialisiert PDF- und Handy-Importe vom Lesen bis zum Speichern. PDF-Blätter berechnen ihre Position einzeln neu.
- **PDF-Blatt:** Bildblock mit `content['pdf']` als Original und optionalem `blob` als Vorschau. `uniqueOriginals` dedupliziert nach der Originalreferenz.
- **Schreiben:** Zielauswahl zuerst, dann temporäre Datei im Zielordner, dann Umbenennen. Mehrere Originale heißen `OpenNote N.<ext>`.
- **Fortschritt:** `runTransfer` besitzt seine eigene Dialogroute und schließt nie einen fremden Dialog. Video-Import lässt sich abbrechen, OneNote-Pakete laufen als Hintergrundkarte.

Tests: `original_export`, `transfer_progress`, `pdf_placement`, `phone_scanner`, `media_import_layout`, `media_arrangement`, `file_block_view`.

## PDF-Anzeige

`media/pdf_pages.dart` und `editor/image_block_view.dart`.

- Original-PDF und Seitenvorschau sind dauerhaft. Die Auflösung folgt Zoom und Pixeldichte; scharfe Ausschnitte liegen nur im Arbeitsspeicher.
- Überholte Aufträge werden vor dem Öffnen verworfen. Bild und Position wechseln im selben Frame. Nach 30 Sekunden endet ein Auftrag mit „Erneut versuchen“.
- Das zuletzt genutzte große PDF darf das Cache-Budget überschreiten; Inaktivität gibt es frei.
- Der Import bereitet alle Vorschauen vor dem Abschluss vor.

## Start und Ende

- `core/single_instance.dart` hält je Workspace eine Dateisperre bis zum Prozessende. Ein Neustart versucht sie erneut, öffnet aber nie ungesperrt.
- **Schließen:** neue PDF-Aufträge sperren, laufende abbrechen, speichern, SQLite schließen, dann beendet `core/process_exit.dart` den Windows-Prozess direkt, auch bei blockiertem PDF-Worker. Updates gehen denselben Weg.
- **Setup:** Ein Mutex, gebunden an den Installer-Prozess, verwirft manuelle Starts. Danach startet Setup mit `--after-update`.
- **Fenster:** `runner/window_state.h` zeigt automatisch immer maximiert. Größe ändert nur ausdrückliche Bedienung (Fensterknopf, F11). MCP ändert den Fensterzustand nie.

## Karteikarten

- Alles liegt in der Tabelle `flashcard_items` im Buch-Container, nicht in `nodes`. Sie wird bei jedem Öffnen mit `CREATE TABLE IF NOT EXISTS` angelegt; alte Bücher brauchen keine Formatänderung. Löschen setzt nur `deleted_at`.
- Arten (`kind`): Ordner, Kartensatz, `session` (Runde, Quelle als `parent_id`) und `flow` (ohne Eltern, im Buch der ersten Quelle; `json` enthält Quellen, Kartenkopie, Zeitplan, Auswahlgedächtnis). Listen und Suche blenden `session` und `flow` aus.
- Zugriff nur über `flashcards/flashcard_store.dart` und `flashcards/flow_store.dart`. Lernlogik ohne UI: `flashcards/learning.dart`.

## Handy-Scanner

`api/scanner_receiver.dart` liefert nur bei offenem Kopplungsdialog die eine Datei `app/assets/scanner.html` aus. Der QR-Link enthält LAN-Adresse, Port und zufälligen Token; ohne ihn gibt es auch die Seite nicht. Das Handy entzerrt Fotos und sendet an `/v1/scan`; der Empfänger prüft Token, Typ und Größe und gibt nie Notizbuchdaten heraus. `api/scanner_import.dart` übergibt an den normalen Import, `/v1/complete` beendet die Sitzung.

## MCP

- `api/mcp_server.dart`: zustandsloses Streamable HTTP auf `127.0.0.1`, Port 27191 mit Ausweichport. Nötig sind Bearer-Token und lokaler Host-Header; Browser-Origins werden abgewiesen. Port und Token liegen in `learningMcp`.
- `api/learning_access.dart`: löst IDs auf und prüft Passcodes auf Seite, Unterseite, Abschnitt und Gruppe, unabhängig vom lokalen Entsperren. Fehlende Vorfahren sperren. Nach asynchroner Arbeit wird das Ziel erneut geprüft. Bildcache: 6 Einträge, 12 MiB.
- `api/page_edit.dart`: `list_blocks` liefert Positionen und Revision; `edit_page` prüft den Stapel in einer Arbeitskopie und speichert Seite und Blobs in einer Transaktion. Undo hält je Seite nur den letzten Stapel. Enthält auch die Anleitung für `get_openote_guide`.
- `api/pdf_region_text.dart`: PDF-Text eines Ausschnitts mit Seitenkoordinaten.
- `api/flashcard_tools.dart`: `list_flashcards`, `read_flashcard_deck`, `create_flashcard_folder`, `create_flashcard_deck`, `edit_flashcards` (alles oder nichts, Fehler mit Index). Karteikarten haben keinen Passcode-Schutz. Nach dem Schreiben meldet `AppState.flashcardsChanged()` die Seite neu.

## Sync-Server

**Server** (`rust/onote_server/`, axum + SQLite): Konten, Sitzungstoken, TOTP, tägliches Backup. Je Nutzer Elemente der Arten `notebook`, `node`, `page` (JSON aus `page_mirror`) und `flashcard` mit fortlaufender Revision. Schreiben ist Vergleich-und-Tausch auf den zuletzt bekannten Hash; ältere Fassungen bleiben 60 Tage als Ausgangsstand. Dateien liegen nach SHA-256 unter `blobs/<nutzer>/`. Alte Datenbanken werden beim Start umgebaut.

**App** (`sync/sync_service.dart`):
1. Änderungen holen, bei eigener Änderung dreiwegig zusammenführen (`sync/sync_merge.dart`).
2. Eigene Änderungen senden, Dateien zuerst.

- Auslöser: SQLite-Update-Hook (`Repository.onLocalWrite`) nach 30 Sekunden Schreibpause, Start, Schließen.
- Zustand (Hashes, `mirror_rev`, Token) in `sync-state.db` im App-Datenordner.
- Eingespielte Seiten laufen über `AppState.applySyncedPage`. Eine gerade bearbeitete Seite wird im nächsten Lauf nachgeholt.
- Karteikarten: eine Zeile als kanonisches JSON `{kind, parentId, name, json, updatedAt, deletedAt}`, Löschen als Grabstein. `mergeFlashcardJson` führt Felder dreiwegig und Karten nach `id` zusammen; bei Runden und Flows gewinnt der neuere Stand ganz.

## Browser-Ansicht

Der Server liefert unter `/` dieselbe App als Flutter Web aus (`ONOTE_WEB_DIR`, `rust/onote_server/src/web.rs`), die API unter `/api`.

- **Zwei Hälften:** Natives (FFI, Windows, Video, Code ausführen, `HttpClient`) hat eine Browser-Datei, gewählt per `export '…_native.dart' if (dart.library.js_interop) '…_web.dart'`. `Platform.*` läuft über `core/host_platform.dart`.
- **Speicher:** `core/browser_files_web.dart` leitet `dart:io` über `IOOverrides` in ein Speicher-Dateisystem; SQLite (WebAssembly, `app/web/sqlite3.wasm` passend zur Version in `pubspec.lock`) schreibt über ein eigenes VFS hinein. Gesichert wird alle 3 Sekunden und beim Verlassen in IndexedDB (`openote-files`).
- **Rechte:** `AppState.readOnly` ist wahr, der Sync läuft mit `sendChanges: false` und sendet nur Karteikarten (`sendFlashcards`; `AppState.flashcardsWritable`, solange angemeldet).
- **Dateien:** `SyncService.fetchFile` holt Bilder erst, wenn `AppState.blob` sie braucht. Sie bleiben im Arbeitsspeicher (`_downloaded`, höchstens 96 MB) und im HTTP-Cache, nie im Notizbuch: Sonst schreibt jede Sicherung Megabytes. Bei PDFs nur Vorschauen, die nächsten drei vorab. Handschrift kommt mit der Seite, Fehlendes holt `_fetchMissingInk`.
- **dart2js:** Bit-Operatoren rechnen mit 32 Bit ohne Vorzeichen; `InkCodec` liest Varints deshalb ohne sie. Prüfsummen rechnet `crypto.subtle` (`sync/file_hash_web.dart`).
- **Anmeldung:** HTML-Seite (`app/web/index.html`, `boot.js`, `login.css`). `flutter_bootstrap.js` lädt die App im Hintergrund und startet sie, wenn `boot.js` `window.openoteReady` freigibt: sofort bei `localStorage['openote.signedIn']`, sonst nach `/api/v1/login`. `main.dart` holt das Ergebnis mit `takeBrowserSignIn`, löscht übrige Bücher und speichert es (`SyncService.saveSignIn`). Abmelden löscht die Marke und lädt neu.
- **Nur eigene Quellen:** `protect` in `api.rs` setzt CSP `'self'` ohne Inline-Skripte, `nosniff` und `no-referrer`. CanvasKit liegt unter `/canvaskit/`, Ersatzschriften unter `/noto/` (`fontFallbackBaseUrl`); CI legt sie in `server.yml` ab.
- **Bauen:** in `app/` `flutter build web --release --no-web-resources-cdn`.

## Native Teile

- `core/engine.dart` kapselt Dart- und Rust-Implementierung, `core/onote_ffi.dart` bindet den Kern per C-ABI ein. Rust liefert unter anderem Inhaltshashes und den `.one`-/`.onepkg`-Import.
- CMake baut den Kern automatisch mit, wenn Cargo da ist. Sonst greift der Dart-Fallback ohne OneNote-Import.
- Runner: `app/windows/`, `app/macos/` (Xcode, CocoaPods), `app/linux/` (GTK).
- Lokale Plugin-Fixes liegen in `app/third_party/`, eingebunden über `dependency_overrides`; Herkunft und Patch stehen jeweils in `OPENOTE.md`.
- `update/app_update.dart` holt Releaseinformationen direkt von GitHub. Unter macOS und Linux öffnet das Update die Release-Seite.
