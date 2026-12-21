# Architektur

## Programme

`website/` ist eine buildfreie englische GitHub-Pages-Website; die alte Adresse
`en/` leitet auf die Wurzel um. Gemeinsame CSS-Datei und progressive Downloadlinks
über `downloads.js`. Ohne GitHub-API/JavaScript bleiben die Release-Seiten verlinkt.
`.github/workflows/pages.yml` veröffentlicht manuell, unabhängig von den App-Builds.
Pushes starten keinen Workflow. `build-windows.yml`, `build-macos.yml` und
`build-linux.yml` sind einzeln manuell testbar und per `workflow_call` vom
Hauptrelease wiederverwendet. Einzelbuilds laden nur Artefakte hoch (7 Tage),
ohne Veröffentlichung; der Hauptrelease berechnet die gemeinsame Version.
`features.html` listet die Werkzeuge und erklärt ihre Bedienung; beide Seiten
verlinken sie über die auch mobil sichtbare Navigation „Features & guide“.
`release.yml` (Main release) baut nur manuell Windows, macOS und Linux; `release-notes.mjs` erstellt
aus dem markierten TASKS-Abschnitt, vorherigem Release-Stand und Git-Commits den
Release-Text. Keine neue separate Markdown-Chronik.

Echte öffentliche UI-Bilder unter `website/assets/screenshots/` entstehen aus
`app/test/publication_screenshots_test.dart`.
opt-in `OPENOTE_PUBLICATION_SHOTS=1`, gesetztes `FLUTTER_ROOT`, `--update-goldens`.
Nur temporäre Beispieldaten, keine persönlichen Bücher oder aktiven QR-Tokens.

## macOS-Build

`app/macos/` enthält den Flutter-Xcode-Runner mit CocoaPods, eigener Bundle-ID
und Openote-Icon. Direkte Distribution ohne App Sandbox erhält bestehende
Dateizugriffe, lokale MCP-Verbindungen und Scan-Empfang. Die plist erklärt den
lokalen Netzwerkzugriff. `release.yml` baut auf `macos-15` eine Universal-App
sowie beide Rust-Ziele; `packaging/macos/build-dmg.sh` bündelt die dylib neben
dem Executable, prüft beide Architekturen und die Ad-hoc-Signatur und erzeugt
eine DMG mit Applications-Verknüpfung. Keine Developer-ID/Notarisierung;
erster CI-Build und Geräteprüfung offen. Updates öffnen die Release-Seite.

## Linux-Build

`build-linux.yml` baut den vorhandenen GTK-Runner in `debian:12` auf einem x64-Runner,
mit Flutter 3.44.8 und Rust. CMake bündelt `libonote_core.so` neben dem Executable.
`packaging/linux/verify-bundle.sh` prüft alle dynamisch verknüpften ELF-Dateien
auf fehlende Bibliotheken und den Video-ABI `libmpv.so.2`. Das vorhandene
`build-packages.sh` erzeugt DEB/RPM mit Menüeintrag, Icon und MIME-Zuordnung.
Beide Pakete sind Voraussetzung für den gemeinsamen Release; Grundlinie ist
glibc 2.36, x86_64. Die CI prüft die Paketierung zusätzlich mit echten
`dpkg-deb`-/`rpmbuild`-Werkzeugen. Linux-Start und Geräteprüfung bleiben offen.

## Windows-App

| Bereich | Einstieg |
|---|---|
| Start, Workspace, Lebenszyklus | `app/lib/main.dart` |
| Oberfläche, Navigation, Menüs | `app/lib/ui/` |
| Dokumentzustand, Speichern, Undo | `app/lib/state/app_state.dart` |
| Seitenfläche, Kamera, Eingaben | `app/lib/canvas/` |
| Text-/Objekteditoren | `app/lib/editor/` |
| Formeln und Graphen | `app/lib/math/` |
| PDF, Video, Import/Export | `app/lib/media/`, `app/lib/export/` |
| Datenmodell und Persistenz | `app/lib/model/`, `app/lib/store/` |
| Handschrift, Planer, Sprache, Theme | `app/lib/ink/`, `planner/`, `l10n/`, `theme/` |

Text wird als Markdown, Mathematik als LaTeX gespeichert. Der eigene Editor
verwaltet Darstellung und Quelltextpositionen; Änderungen dürfen Caret,
Auswahl und Inline-Objekte nicht auseinanderbringen. Farben und Abstände
kommen aus `theme/`, nicht aus neuen parallelen Stilsystemen.

Handschrift: `canvas/page_canvas.dart` erfasst Stiftbewegungen und erhält kurze
Tupfer als Punkte für Stift, Kugelschreiber und Textmarker. `canvas/ink_eraser.dart`
schneidet Striche gegen die gesamte vom runden Radierer überstrichene Fläche;
Schnittpunkte interpolieren Druck, Neigung und Zeit. Unveränderte Striche bleiben
im Cache, Undo/Redo und Speichern werden weiter am Gestenende abgeschlossen.
`canvas/ink_painter.dart` erkennt auch Änderungen in der Mitte der Strichliste.
Der Strichcache in `page_canvas.dart` prüft neben dem Zeitstempel die Identität
der Rohstrichliste, damit Undo/Redo wiederhergestellte Zeichnungen neu darstellt.
Radieren invalidiert alte Ink-Blob-Referenzen vor dem nächsten Speichern.
Die bestehende Knopf-/Hover-Auswertung in `canvas/windows_pen_buttons.dart`
und im Windows-Runner bleibt davon unabhängig und wurde nicht geändert.
Referenz für Schnittintervalle und Stabilisierung: [Xournal++](https://github.com/xournalpp/xournalpp/tree/master/src/core/control/tools).
Tests: `ink_eraser_test.dart`, `windows_pen_buttons_test.dart`,
`drawing_regressions_test.dart`, `ink_storage_test.dart` und `ink_codec_test.dart`.

Handschrift-Beta: `ui/handwriting_dialog.dart` erfasst Zeichen auf einem festen
Schreibfeld mit Grundlinie; Stift/Maus schreiben, Touch scrollt den Dialog.
Die Einrichtung führt durch alle 84 Zeichen mit festem Bestätigen-Knopf und
automatischem Weiterschalten. Der nächste Schritt wird aus den gespeicherten
Vorlagen abgeleitet; kein separater Freigabeschalter. `HandwritingProfile.isComplete`
sperrt auch die Erzeugung selbst, solange Pflichtzeichen fehlen. Nach Abschluss
öffnet sich die Umwandlung; Variantenbearbeitung bleibt separat erreichbar.
`ui/handwriting_pad.dart` kapselt Entwurf, Strich-/Radierer-Undo und die gemeinsame
Darstellung für Schreibfeld, Zeichenübersicht und Variantenauswahl. Die blasse
Inter-Vorlage sitzt auf der festen Grundlinie und wird nie als Strich gespeichert.
Die Stifttaste nutzt `WindowsPenButtons`, Radieren den vorhandenen `eraseStroke`.
Aufnahme und Profilansicht verwenden `ballpoint` mit `sampleSize = 2.5`; neue
Punkte speichern konstanten Druck 0,5. `fixedSample` vereinheitlicht die Darstellung
alter Vorlagen bei erhaltener Geometrie und Sensormetadaten. Der Generator schreibt
ebenfalls druckunabhängige Ballpoint-Striche mit der gewählten Ausgabedicke.
Das Schreibfeld beobachtet globale Pointer-End-/Hover-/Removed-Meldungen und
Fenster-/App-Fokus. Frische Kontakte beenden einen unvollständigen Vorgänger;
Aufgezeichnetes bleibt im Entwurf, explizites Cancel stellt den Vorzustand wieder her.
Beim Abbau werden Pointer-Route und Observer entfernt und späte Endmeldungen ignoriert.
Der Handballenschutz verfolgt Stiftkontakte je physischem Gerät: neuer Down oder
Hover bereinigt verlorene Endmeldungen desselben Geräts, ohne fremde Stifte oder
bereits abgewiesene Handkontakte freizugeben.
Windows-Touch läuft nach dem Binding-Start über `runner/touch_input.cpp` und
`canvas/windows_touch_input.dart`: app-lokale Subclass, Windows-Confidence und
Kontaktfläche, DPI-Umrechnung vor dem Hit-Test. Nur übernommene Touch-Sequenzen
werden im Runner konsumiert; Stift/Maus und ältere Runner behalten den Enginepfad.
Verlorene Confidence bricht genau diesen Kontakt ab und sperrt ihn bis zum Abheben.
Bestätigte Finger bleiben auch bei Stiftkontakt für Pan/Pinch verfügbar;
Fokusverlust/Capture-Verlust beendet die Sequenz ohne Klick. Native Regression:
`test/native/touch_input_test.cpp` (MSVC C++20, `/MD`, Flutter-Wrapper/Engine-Libs);
Flutter-Tests: `windows_touch_input_test.dart`, `writing_touch_guard_test.dart`.
Das sichtbare Schreibfeld ist 160 Pixel breit; das gespeicherte 220×160-System
und `letterHeight` bleiben unverändert. Die proportional kleinere Vorlage und
Pointer-Abbildung ändern damit weder vorhandene Proben noch die Ausgabegröße.
Der bestätigte Profil-Reset leert `handwritingProfileBeta` sowie den Dialogentwurf,
setzt Einrichtung/Undo zurück und ändert keine Ink-Blöcke auf Notizseiten.
Die Bestätigungsknöpfe sind ebenfalls gezielte Touch-Ziele während Stift-Hover.
Speichern ersetzt nur die ausgewählte Variante; maximal fünf ohne Verdrängen.
Der Editor bleibt beim Speichern geöffnet und wählt den nächsten leeren Entwurf,
solange weniger als fünf Varianten gespeichert sind; bei fünf bleibt die gespeicherte
Variante ausgewählt.
„Gespeichert“ verhindert doppeltes Anhängen desselben Entwurfs. Beim Wechsel oder
Zurückgehen werden leere gespeicherte Varianten entfernt; Zielindizes werden
entsprechend angepasst. Leere neue Entwürfe bleiben ungespeichert, genau eine
Neue-Variante-Kachel bleibt bis zur Fünfergrenze verfügbar. Die Werkzeugleiste und
Einzellöschung sind durch einen mittigen Entwurf-Reset ersetzt; Cursor ist im
Schreibfeld unsichtbar, Radieren bleibt über die Stifttaste erreichbar.
`WritingTouchGuard.registerControlTarget` erlaubt frische kleine Fingerkontakte
nach Pen-up nur an den sichtbaren Dialogkontrollen, nicht auf dem Schreibfeld;
Registrierungen enden beim Dialogabbau. Aktive Stiftkontakte und alte Handkontakte
haben weiter Vorrang. Generator, Abstände und existierende Vorlagen bleiben erhalten.
`ink/handwriting_profile.dart` speichert Zeichenvarianten als Strichpfade und
setzt Text mit Umbruch in seitenabsolute `Stroke`s um. Das lokale Profil liegt
im Workspace-Setting `handwritingProfileBeta`, unabhängig von Notizbuchinhalten.
Die Layoutregler skalieren ihre beiden Hälften getrennt, damit die unveränderten
Dialogstandards 28/600/1/1 jeweils mittig stehen. Wertebereich: Höhe 7–60,
gewünschte Breite 100–900, Wortabstand 0,25–2 und Zeilenabstand 0,5–2.
Die Erzeugung berücksichtigt unabhängig vom Breitenregler die Breite fester
Papierseiten. `AppState.insertHandwriting`
fügt gewöhnliche Ink-Blöcke ein; Radierer, Lasso und Speicherformat bleiben gemeinsam.
Lasso-Formatierung ändert `brush.color`/`brush.size`, invalidiert gespeicherte
Ink-Referenzen und erhöht die Cache-Revision auch bei schnellen Folgeänderungen.
Tests: `handwriting_profile_test.dart`, `handwriting_beta_test.dart`,
`handwriting_pad_test.dart` und `writing_touch_guard_test.dart`.

## Navigation und Kontextmenüs

`ui/inline_section_strip.dart` enthält die gemeinsame direkte Verschiebelogik
für obere Sektionstabs und vertikale Sektions-/Seitenlisten. Sie hält den
Griffpunkt, animiert Nachbarn, begrenzt die Bewegung und scrollt am Rand.
Die 500-ms-Unterseitenvorschau wird erst beim Loslassen übernommen.
`ui/sidebar.dart` und `ui/app_shell.dart` binden sie ein; `AppState` speichert
Reihenfolge und Seitenbäume über `reorderNode`, `reorderPageTree` und
`makeSubpageOf`. Der frühere `moveNode(id, delta)`-Befehl ist entfernt.
Die eingeklappte Seitenleiste nutzt dieselbe `_PageList` mit kompakten Symbolen;
Seitenbäume, Unterseitenvorschau und Randscrollen bleiben dadurch gemeinsam.

`ui/node_context_menu.dart` stellt das Kontextmenü bereit;
`NavigatorHoldMenu` vereinheitlicht den 600-ms-Langdruck in direkten Listen,
Sektionstabs und der eingeklappten Leiste. Deren Tooltips beanspruchen keine
Haltegeste mehr; Maus-Hover bleibt verfügbar.
`ui/page_export_menu.dart` definiert Formatauswahl und Export der angeklickten
Seite. `ui/insert_catalog.dart` ist der gemeinsame Einfügen-Katalog für Ribbon
und Canvas-Menü. Kalenderdaten bleiben in `state/study_state.dart`,
`state/planner_state.dart` und `planner/`; `StudyState` enthält nur noch
Prüfungsdaten/-zeiten, keine Lernkartenplanung.

`ui/node_move_dialog.dart` wählt Buch/Sektion ohne Editorwechsel.
`AppState.moveNodeTo` sichert offene Editoren und serialisiert mit Medienimporten;
buchübergreifend schreibt `Repository.moveNodesToNotebook` erst das vollständige
Ziel mit rohem Seiten-JSON, Blobs, Medien und Passcodes und entfernt dann die
Quelle. Gelöschte Sektionsseiten bleiben im Ziel wiederherstellbar, Planerlinks
folgen den verschobenen Seiten. Regressionen: `node_move_test.dart`.

Der Planer öffnet `ui/planner_entry_editor.dart` direkt unter dem Monatsraster.
`PlannerPanel` hält Entwürfe je Tag/Eintrag und die feste Tages- und Aktionsleiste.
`Reminder.color` ist ein optionaler Farbschlüssel in den bestehenden Settings;
`MonthGrid` und Listen verwenden denselben Akzent. Neue Einträge sind ganztägig,
Bearbeiten erhält alte Uhrzeiten und Notebook-/Seiten-IDs. Das Monatsraster selbst
bleibt erhalten; der aktuelle-Monat-Knopf setzt seine Widget-Identität zurück.

## Medienimport und Dateiexport

| Aufgabe | Einstieg |
|---|---|
| Fortschrittsmodell, Anzeige und Dialog-Lebensdauer | `ui/transfer_progress.dart`: `TransferProgress`, `TransferMeter`, `runTransfer` |
| Dateiauswahl für Bilder, Dateien, Tabellen und PDFs | `ui/insert_catalog.dart` |
| PDF-Quelle, Vorschauen und Platzierungsmodi | `export/pdf_import.dart` |
| QR-Dateien auf der gekoppelten Zielseite | `api/scanner_import.dart`, `ui/scanner_pairing_dialog.dart` |
| Drop und Clipboard | `canvas/media_drop.dart`, `canvas/page_canvas.dart`, `ui/app_shell.dart` |
| Originalquellen zusammenfassen und Namen reservieren | `core/original_download.dart` |
| Originale speichern, auch Anhänge/Videos | `ui/selection_toolbar.dart`; Datei-/Videokarten delegieren dorthin |
| Markdown, PDF und offene Formate | `export/markdown_export.dart`, `pdf_vector_export.dart`, `pdf_export.dart`, `open_export.dart` |
| Notizbuch-/Backup-Import und Export | `ui/notebook_manager.dart`, `state/app_state.dart` |

`AppState.mediaImportPlacement` ist die gemeinsame Platzierung für ausgewählte
Bilder, PDF-Ausdrucke und Handy-Dateien. Sie verwendet tatsächliche sichtbare
Blockgrenzen einschließlich Rotation; ohne gespeicherte/gemessene Bildhöhe
werden `naturalW`/`naturalH`, sonst ein Bild-Seitenverhältnis als Fallback benutzt.
Off-screen-Importe verwenden die Daten der gekoppelten Seite, keine Messwerte
der aktuell sichtbaren Seite. Erkennbare horizontale Reihen wachsen rechts;
sonst wächst der Inhalt unten. Feste Papier-/PDF-Seiten behalten ihre Grenzen.
PDF-Ausdrucke berechnen die Position für jedes neu veröffentlichte Blatt erneut.
Der erste Import beginnt 44 Pixel unter dem Titelbereich, passend zum linken
Rand. Leere Textcontainer zählen für die Platzierung nicht als Inhalt;
zwischen vorhandenen Inhalten und Folgeblättern bleiben 36 Pixel Abstand.

`AppState.runMediaImport` serialisiert PDF- und Handy-Importe einschließlich
Lesen, Dekodieren und Speichern. Das verhindert sowohl überlagerte Positionen
als auch das Überschreiben von Off-screen-Seiten durch veraltete Kopien.
Nach einem Fehler kann der nächste Import fortfahren. PDF-only und eine
Openote-Seite je PDF-Blatt bleiben eigene Platzierungsmodi.

Ein PDF-Blatt ist ein Bildblock mit `content['pdf']` als vollständiger
Originalquelle und optionalem `blob` als Seitenvorschau. `uniqueOriginals`
dedupliziert zuerst nach der Originalreferenz, nicht nach Vorschau oder
Blattnummer; normale Blob-Anhänge derselben Quelle zählen ebenfalls nur einmal.
Medien-/Pfadreferenzen bilden eigene Schlüssel. Zielauswahl erfolgt vor dem
Schreiben; nie automatisch in Downloads. Originale werden temporär im
Zielordner geschrieben und erst danach auf den gewählten Dateinamen umbenannt.
Mehrere Originale bekommen kollisionsfrei reservierte `OpenNote N.<ext>`-Namen.

`TransferProgress` trennt abgeschlossene Einträge, Teilfortschritt und Fehler.
`runTransfer` besitzt seine eigene Dialogroute; Bereinigung darf keinen fremden
Dialog schließen. Videoimport behält echten Abbruch, OneNote-Paketimport seine
Hintergrundkarte; beide verwenden dieselbe Fortschrittsanzeige. Eintragszähler
können je Operation Dateien, Seiten oder Schritte zählen; unbekannte Gesamten
werden nicht als erfundene Prozentzahl angezeigt.

Gezielte Regressionen liegen insbesondere in `original_export_test.dart`,
`transfer_progress_test.dart`, `pdf_placement_test.dart`, `phone_scanner_test.dart`,
`media_import_layout_test.dart`, `media_arrangement_test.dart`,
`file_block_view_test.dart`, `page_context_menu_test.dart`,
`sidebar_page_reorder_test.dart`, `sidebar_section_reorder_test.dart` und
`section_tabs_navigation_test.dart` unter `app/test/`.

## Speicherung und native Grenze

`Repository` verwaltet `workspace.json`, Notizbücher und Papierkorb.
Neue Notizbücher liegen in `.onotebook`-Ordnern mit `.onote`-SQLite-Container;
zugehörige Medien bleiben bei ihrem Notizbuch. Keine Dateipfade oder Layouts
aus alten Sync-Plänen übernehmen. Maßgeblich sind `store/repository.dart`,
`store/database.dart`, `store/notebook_writer.dart` und `store/media_store.dart`.

Die Workspace-Liste wird bei Verlust aus Containern und `.onotebook`-Ordnern
einschließlich `Recycle Bin` rekonstruiert. Beim Start und beim Öffnen der
Notizbuchverwaltung erfolgt ein zusammengefasster, flacher Abgleich ohne
Medien-Decodierung. Gelöschte Bücher bleiben im Papierkorb; bei unbekanntem
Löschdatum beginnt eine neue Aufbewahrungsfrist. Container speichern ihre
Notizbuch-ID auch selbst; wiederhergestellte Kopien bekommen eigene Identitäten.
Backups enthalten konsistente Containerkopien einschließlich Papierkorb sowie
passend referenzierte Medien und alte externe Blobs. Restore legt eigene
`.onotebook`-Ordner an. Diese Sicherung ist keine Größenbereinigung: alte
Originaldateien werden erhalten und nicht ungeprüft gelöscht.

Karteikarten (Ordner und Kartensätze) liegen in der eigenen Tabelle
`flashcard_items` im Buch-Container, nicht in `nodes`. Sie wird bei jedem Öffnen
mit `CREATE TABLE IF NOT EXISTS` angelegt, alte Bücher bekommen sie also ohne
Formatänderung. Löschen setzt nur `deleted_at` (weich, für den späteren Sync);
der Server kennt die Art noch nicht, es wird noch nichts synchronisiert.
Zugriff über `flashcards/flashcard_store.dart`.
Ein Flow ist eine Zeile mit `kind = 'flow'` (ohne Eltern, im Buch seiner ersten Quelle; `json` = Quellen, Kartenkopie, Zeitplan, Auswahlgedächtnis); seine Runden sind `kind = 'session'` mit dem Flow als `parent_id`. Alle Listen und die Suche blenden `flow` aus; Zugriff über `flashcards/flow_store.dart`.

Importe verwenden eine gemeinsame Namensvergabe (`Informatik`, `Informatik 2`,
`Informatik 3`); Papierkorb und vorhandene Ordner zählen bei Kollisionen mit.
Anzeigename, Ordner und Container werden gemeinsam benannt. Beim Abgleich werden
Explorer-Umbenennungen anhand der internen ID dem bestehenden Buch zugeordnet,
anstatt ein zweites Buch anzulegen. Der geänderte Ordner- oder Dateiname wird
auf die übrigen Namen übertragen; lose Container erhalten einen eigenen Ordner.

`page_mirror` enthält den maßgeblichen Seiteninhalt als JSON
(`onote-page/1`, pageId, Seiteneigenschaften, Blöcke). Unbekannte Blockinhalte
verlustfrei erhalten. Struktur, Blob-/Referenzindizes und Papierkorb konsistent
halten. Komplette Backups verwenden, nicht beliebige offene SQLite-Dateien
kopieren. App-Passcodes sind keine Verschlüsselung der Datei.

`core/engine.dart` kapselt Dart- und Rust-Implementierung. `core/onote_ffi.dart`
bindet den eigenen Rust-Kern per `dart:ffi`/C-ABI ein. Rust liefert unter anderem
Inhaltshashes und `.one`-/`.onepkg`-Import. CMake baut/bündelt ihn bei vorhandenem
Cargo automatisch; sonst greift der Dart-Fallback. Hot Reload ersetzt keine DLL.

## Sync-Server (optional)

`rust/onote_server/` ist ein eigenständiger Rust-Dienst (axum, SQLite) mit
Konten, Sitzungstoken, TOTP und täglichem Backup auf ein zweites Volume. Er
speichert je Nutzer Elemente der Arten `notebook`, `node` (Zeile aus `nodes`)
und `page` (JSON aus `page_mirror`) mit fortlaufender Revision. Schreiben ist
Vergleich-und-Tausch auf den Hash, den das Gerät zuletzt vom Server kannte;
ältere Fassungen bleiben 60 Tage als Ausgangsstand. Dateien liegen nach SHA-256
unter `blobs/<nutzer>/`.

In der App hält `sync/sync_service.dart` den Abgleich: erst Änderungen holen
(bei eigener Änderung dreiwegig zusammenführen, `sync/sync_merge.dart`), dann
eigene Änderungen senden, Dateien zuerst. Der Zustand (bekannte Hashes,
`mirror_rev`, Token) liegt in `sync-state.db` im App-Datenordner. Ausgelöst wird
über den SQLite-Update-Hook der Notizbücher (`Repository.onLocalWrite`) nach
30 Sekunden Schreibpause, beim Start und beim Schließen. Ändern zwei Geräte
denselben Block, bleibt der neuere stehen und der andere als Kopie daneben.
Eingespielte Seiten laufen über `AppState.applySyncedPage`; eine gerade
bearbeitete Seite wird übersprungen und im nächsten Lauf nachgeholt.

Karteikarten sind die Art `flashcard`: eine Zeile aus `flashcard_items` (Ordner,
Kartensatz, Runde, Flow) als kanonisches JSON `{kind, parentId, name, json,
updatedAt, deletedAt}`, Löschen als Grabstein (`deletedAt`, kein `data: null`).
`mergeFlashcardJson` führt automatisch zusammen wie bei Seiten: Felder dreiwegig,
Karten nach `id` (Bearbeiten schlägt Löschen, bei Streit bleibt die neuere, die
andere als Kopie dahinter); Runden und Flows: ganzer Stand der neueren Seite.
Der Browser sendet nur diese Art (`sendFlashcards`), nie Bücher, Abschnitte, Seiten.
Server: `items.kind` erlaubt `flashcard` (alte Datenbanken werden beim Start umgebaut).

### Browser-Ansicht (Flutter Web, nur lesen)

Der Sync-Server liefert unter `/` die Web-App aus (`ONOTE_WEB_DIR`,
`src/web.rs`), die API bleibt unter `/api`. Die Web-App ist dieselbe App:
Was nativ ist (Rust-Kern über FFI, Windows-Aufrufe, Video-DLLs, Code
ausführen, `HttpClient`), hat eine Browser-Hälfte, gewählt per
`export '…_native.dart' if (dart.library.js_interop) '…_web.dart'`.
`Platform.*` läuft über `core/host_platform.dart`.

Speicher: `core/browser_files_web.dart` leitet über `IOOverrides` alle
`dart:io`-Dateizugriffe in ein Speicher-Dateisystem (`package:file`), SQLite
(WebAssembly, `web/sqlite3.wasm` passend zur sqlite3-Version in pubspec.lock)
schreibt über ein eigenes VFS in dasselbe. Alle 3 Sekunden und beim Verlassen
wird es in IndexedDB (`openote-files`) gesichert und beim Start geladen. So
bleibt `Repository` unverändert.

`AppState.readOnly` ist im Browser wahr: Seiten werden nicht gespeichert, der
`SyncService` läuft mit `sendChanges: false` und sendet nie Seiten (nur Karteikarten,
siehe oben; `AppState.flashcardsWritable` ist dort wahr, solange man angemeldet ist). Er holt nur
Seitentexte; Bilder holt `SyncService.fetchFile`, sobald `AppState.blob` sie
nicht findet. Sie bleiben nur im Arbeitsspeicher (`AppState._downloaded`,
höchstens 96 MB) und im HTTP-Cache des Browsers (der Server schickt
`Cache-Control: immutable`), nie in der Notizbuch-Datei: sonst schreibt jede
Sicherung Megabytes neu. Bei PDF-Seiten zeigt der Browser nur die gespeicherte
Vorschau (`ImageBlockView`) und lädt die nächsten drei vorab; das Original-PDF
lädt er nie, auch nicht für schärferes Zoomen. Handschrift ist die Ausnahme: ihre
kleinen Strichdateien holt der Sync mit der Seite; fehlt beim Öffnen doch eine,
holt `AppState._fetchMissingInk` sie nach und liest die Seite neu. `InkCodec` entpackt im Browser
mit `archive` statt `dart:io` und liest Varints ohne Bit-Operatoren (dart2js
rechnet die auf 32 Bit und ohne Vorzeichen). Die Prüfsumme rechnet
`crypto.subtle` (`sync/file_hash_web.dart`), damit die Anzeige nicht stockt.

Anmeldung: eine echte HTML-Seite (`web/index.html`, `web/boot.js`,
`web/login.css`), kein Flutter, damit Passwortmanager und Einfügen per
Rechtsklick funktionieren und sie sofort erscheint. `web/flutter_bootstrap.js`
lädt die App im Hintergrund und startet sie erst, wenn `boot.js`
`window.openoteReady` freigibt: sofort, wenn `localStorage['openote.signedIn']`
steht, sonst nach der Anmeldung über `/api/v1/login`. Das Ergebnis liegt kurz
in `window.openoteSignIn`; `main.dart` holt es mit `takeBrowserSignIn`, löscht
übrige Bücher und Sync-Stand und speichert es (`SyncService.saveSignIn`). Ohne
gespeicherte Anmeldung geht es zurück zur Anmeldeseite. Abmelden löscht die
Marke und lädt neu. `ui/web_first_sign_in.dart` zeigt nur noch das Warten auf
die ersten Notizbücher. Der Server setzt auf jede Antwort Schutz-Header
(`api.rs` `protect`: CSP ohne Inline-Skripte, kein Einbetten, `nosniff`,
`no-referrer`, alles nur von `'self'`). Der Browser lädt nichts von anderen
Seiten: CI baut mit `flutter build web --no-web-resources-cdn` (CanvasKit liegt
unter `/canvaskit/`) und legt die Ersatzschriften (Noto für Asien, Emoji,
seltene Schriften), deren Pfade in `main.dart.js` stehen, unter `/noto/` ab;
`flutter_bootstrap.js` setzt `fontFallbackBaseUrl: 'noto/'`. Bauen: `flutter
build web --no-web-resources-cdn` in `app/` (CI in `server.yml`). Nie
`flutter create --platforms=web`: das überschreibt die Desktop-Plugin-Listen.

## Handy-Scanner

Der Desktop liefert während des Kopplungsdialogs über `app/lib/api/scanner_receiver.dart`
die eingebettete HTML-Datei `app/assets/scanner.html` aus. Im QR-Link stehen
die LAN-Adresse, der Port und ein zufälliger Sitzungstoken. Die Desktop-App
behält die Zielseite. Der Browser erfasst Fotos und Dateien, entzerrt Bilder
und sendet an `/v1/scan`. Der Empfänger prüft Token, Typ und Größe.
`app/lib/api/scanner_import.dart` übergibt die Dateien an den bestehenden
Bild- und PDF-Import. `/v1/complete` beendet die Sitzung.

## Lokaler MCP-Dienst

MCP startet mit der Desktop-App. `app/lib/api/mcp_server.dart` bietet
zustandsloses Streamable HTTP auf IPv4-Loopback, standardmäßig Port 27191
mit Ausweichport. JSON-RPC-Anfragen benötigen ein Bearer-Token und den
passenden lokalen Host-Header. Browser-Origin-Header werden abgewiesen.
Port und Token liegen lokal in `learningMcp`. Beim Umstieg vom lesenden
Dienst auf den Editor wird das Token einmalig erneuert.

`learning_access.dart` löst Notizbuch- und Seiten-IDs auf Anfrage auf.
Gespeicherte Passcodes auf Seiten, Unterseiten, Abschnitten und Gruppen
werden unabhängig vom lokalen Entsperrstatus geprüft. Fehlende Vorfahren
sperren den Zugriff. Asynchrone Bild- und Importwerkzeuge prüfen das Ziel
nach der asynchronen Arbeit erneut. Der Bildcache ist auf sechs Einträge
und 12 MiB begrenzt. Detailausschnitte verwenden Seitenkoordinaten.

`list_blocks` liefert Objektpositionen und eine Inhaltsrevision. `edit_page`
validiert einen Stapel in einer Arbeitskopie und speichert über den vorhandenen
SQLite-Schreibweg. PDF- und Ink-Blobs werden in derselben Transaktion wie ihre
Seitenreferenzen veröffentlicht. Live-Ansichten übernehmen die gespeicherte
Änderung samt Undo-Eintrag. Der MCP-Undo hält je Seite den letzten begrenzten
Stapel im Speicher. `create_notebook` speichert Abschnitt und Startseite in
einer Transaktion und liefert IDs und Revision. `read_page` kann einen
einzelnen Block lesen. `read_pdf_region` extrahiert Text der ausgewählten
PDF-Folie über PDFium und gibt Positionen in Seitenkoordinaten zurück. Nach
der Extraktion werden Zugriff und Revision erneut geprüft. Bei Scans kann
der Client stattdessen denselben Bildausschnitt anfordern. Der kompakte
Lern-Skill wird über `get_openote_guide` geladen.

Karteikarten-Werkzeuge (`app/lib/api/flashcard_tools.dart`): `list_flashcards`,
`read_flashcard_deck` (lesend), `create_flashcard_folder`,
`create_flashcard_deck`, `edit_flashcards` (schreibend, alles oder nichts, Fehler
mit Index). Nur Bücher außerhalb des Papierkorbs; Runden werden nie gezeigt.
Karteikarten haben keinen Passcode-Schutz (nur Seiten, Abschnitte, Gruppen). Nach
dem Schreiben meldet `AppState.flashcardsChanged()` die offene Seite neu.

## Build und Abhängigkeiten

PDF-Anzeige (`media/pdf_pages.dart`, `editor/image_block_view.dart`): Original-PDF
und dauerhafte Seitenvorschau bleiben erhalten. Die Bilddekodierung folgt Zoom
und Display-Pixeldichte; für höhere PDF-Auflösung werden sichtbare Ausschnitte
mit Rand nachgeladen und ausschließlich im Arbeitsspeicher gecacht. Überholte
Aufträge werden vor dem Öffnen/Rendern verworfen. Ausschnitte werden vor dem
Wechsel dekodiert; Pixel und Ausschnittsposition wechseln im selben Frame.
Anzeigeaufträge enden nach spätestens 30 Sekunden mit erneuter Versuchsmöglichkeit;
verspätete Ergebnisse werden verworfen. Ein zuletzt genutztes großes
PDF darf das Dokumentcache-Budget überschreiten; Inaktivität gibt es wieder frei.
Der Import bereitet weiterhin alle Seitenvorschauen vor dem Abschluss vor;
eine schrittweise Veröffentlichung während des Imports ist nicht umgesetzt.

Start/Ende: Pro Workspace hält `core/single_instance.dart` eine Dateisperre;
beim Schließen werden keine neuen Öffnungsanfragen bestätigt. Ein Neustart
versucht nach ausbleibender Antwort die Sperre erneut, öffnet aber nie ungesperrt.
Schließen wartet auf Speichern, nicht auf einen weiteren Fenster-Frame.
Neue PDF-Aufträge werden beim Schließen gesperrt und laufende abgebrochen.
Nach erfolgreichem Speichern und SQLite-Abschluss beendet `core/process_exit.dart`
den Windows-Prozess direkt, auch bei einem blockierten nativen PDF-Worker.
Updates speichern den letzten Zustand und schließen SQLite vor Prozessende.
Während Setup läuft, verwirft der Windows-Runner manuelle Starts; Setup startet
die fertige Installation mit `--after-update`. Der Setup-Mutex ist an den
Installer-Prozess gebunden, keine dauerhafte Startsperre auf der Festplatte.
Automatisches Anzeigen verwendet unter Windows `runner/window_state.h`:
Start, erneutes Öffnen, Wiederanzeigen nach Bildschirmaufnahme und Fehlerwiederkehr
zeigen maximiert mit Taskleiste. Größenumschaltung nur auf ausdrückliche
Bedienung (Fensterknopf/F11); MCP-Lesezugriffe ändern den Fensterzustand nicht.

Windows-Runner: `app/windows/`; Linux-Runner: `app/linux/`.
Lokale Plugin-Fixes liegen unter `app/third_party/` und sind über
`dependency_overrides` eingebunden. Provenienz, Lizenzen und Patchnotizen bleiben
beim jeweiligen Fremdcode. Die Desktop-App bezieht Releaseinformationen
direkt von GitHub; die Website ist dafür unnötig. Der Workflow baut Windows,
macOS und Linux mit einer gemeinsamen Releaseversion.
