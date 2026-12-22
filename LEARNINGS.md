# Stolperstellen

Nur Erkenntnisse, die künftige Fehler verhindern. Kein Sitzungsprotokoll.

## Windows-Build
- Belegt funktionierende Kombination: Flutter 3.47.7 / Dart 3.13.5, Visual Studio Community 2026 Insiders, CMake 4.3.1.
- Alle Plugin-Fixes sind lokale Kopien unter `app/third_party/`. Vor einem Paketwechsel die `OPENOTE.md` im jeweiligen Ordner lesen:
  - `media_kit_libs_windows_video` 1.0.12: Entpacken von ANGLE ohne 7-Zip braucht `POST_BUILD`.
  - `pdfrx_engine` 0.3.9: feste, nicht-nullbare Cache-Referenz im asynchronen Reader. Ein Paketupdate ändert auch PDFium und dessen Paketierung.
  - Cargokit: `Get-Item -LiteralPath … -Force -ErrorAction Stop` für versteckte Pfade und eckige Klammern. Test: `app/tool/test_windows_symlink_resolver.ps1`.
- Neuere Paketversionen und beabsichtigte Overrides sind keine Buildfehler.
- Hot Reload ersetzt keine DLL: Änderungen an C++ oder Rust brauchen einen neuen Build.
- Nie `flutter create --platforms=web`: Das überschreibt die Desktop-Plugin-Listen.

## Rust
- FFI braucht `panic = "unwind"` für `catch_unwind`; `opt-level = 3` hält den Import schnell.
- JSON-Schlüssel bleiben sortiert, sonst ändern sich Hashes. `serde_json` nie auf `preserve_order` stellen.
- Der lokale `cab`-Patch macht `.onepkg` schnell: `rust/onote_core/vendor/cab/OPENOTE-PATCH.md`.

## Speichern und Beenden
- Speichern vor dem Schließen abwarten; ein fehlgeschlagenes Speichern nie als Erfolg zeigen.
- `exit(0)` überspringt den Widget-Abbau. Vorher App und Repository schließen, damit SQLite den WAL-Checkpoint schreibt.
- `exit(0)` kann auf einen Isolate in einem nativen Aufruf warten. Unter Windows deshalb: speichern, SQLite schließen, Prozess direkt beenden, nicht auf PDF-Cleanup warten.
- Autosave: nach 1 s Schreibpause, spätestens nach 5 s. Gleichzeitige Speicherungen laufen nacheinander.
- Bei Formatänderungen alte Dateien erhalten.

## Stift und Touch
- **Radierer:** gegen die ganze Bewegung zwischen zwei Positionen schneiden, nicht gegen einzelne Kreise. Druck, Neigung und Zeit an Schnittpunkten interpolieren. Beim Neuzeichnen auch Änderungen in der Listenmitte erkennen.
- **Handballenschutz:** muss vor dem Hit-Test greifen, sonst reagieren Scrollbalken und Fensterknöpfe. Bei Stiftkontakt alte Touch-Folgen abbrechen und bis zum Abheben verwerfen. Bestätigte frische Finger weiterreichen; aufliegende Hände zählen nie als Pinch-Finger.
- **Knöpfe im Handschrift-Dialog:** brauchen eine begrenzte Ausnahme vom Nachlaufschutz, sonst verschwindet der erste Tipp. Mit `WritingTouchBinding` testen, nicht nur mit normalen Widget-Taps.
- **Verlorenes Pen-up:** kann Schreibfeld und Knöpfe blockieren. Im Schreibfeld und im Handballenschutz bereinigen: bei neuem Kontakt oder Hover desselben Geräts, globalem End-/Removed-Ereignis und Fokusverlust. Striche behalten, nur ausdrückliches Cancel rollt zurück. Kein Zeitlimit: Das würde echte Schreibpausen abschneiden.
- **Stifttaste:** Hover, Spitzenkontakt und Seitentaste getrennt auswerten. Flutter hält `invertedStylus` manchmal zu lange; das native Loslassen gewinnt. Taste über `GetRawPointerDeviceData` lesen, `PEN_FLAG_BARREL` als Fallback. Eine Radierer-Typkennung ist keine gehaltene Taste. Prüfen: `app/test/native/pen_button_state_test.cpp` mit MSVC `/std:c++20 /Zs`.
- **Drehen mit Einrasten:** den freien Zeigerwinkel getrennt vom angezeigten weiterführen, sonst löst langsames Drehen die Rastung nie.

## PDF und Medien
- PDF-Bytes im Speicher über PDFiums Speicherpfad öffnen, nicht über Lese-Callbacks. Bei Windows-Condition-Variables brauchen Leser und Schreiber denselben Lock und ein Zustandsprädikat. Test: `pdf_memory_loading_test.dart`.
- Decode-Größe an Zoom und Pixeldichte anpassen, auch unter 100 %. Scharfe Ausschnitte nur im Arbeitsspeicher halten, nie als dauerhafte Vorschau speichern.
- Ausschnitte vor dem Positionswechsel fertig dekodieren: `gaplessPlayback` zeigt sonst alte Pixel im neuen Rechteck. Alte Bilder erst nach dem Frame freigeben.
- Veraltete Render-Aufträge vor dem Öffnen verwerfen, außer ein anderer Betrachter braucht sie. Timeouts müssen Warteschlange und Öffnen abdecken; verspätete Ergebnisse nie anzeigen oder speichern.
- Das zuletzt benutzte große PDF trotz Cache-Budget behalten, sonst wird es für jede Seite neu geöffnet.
- Beim Originalexport nach `content['pdf']` deduplizieren, nie nach Vorschaubild oder Blattnummer.
- Medien nach sichtbaren Grenzen platzieren (natürliche Maße, gemessene Höhe, Rotation). Eine pauschale Bildhöhe schiebt Importe hinter vorhandene PDFs. Die Ausrichtung kommt aus der vorhandenen Reihe, nicht aus Auswahl oder Caret.
- Gleichzeitige Importe schon vor dem Lesen der Zielseite serialisieren, sonst überschreiben sich zwei alte Kopien. Nach jedem PDF-Blatt die Position neu berechnen. Ein Fehler darf die Warteschlange nicht blockieren.

## Oberfläche
- Tooltips im Navigator auf `TooltipTriggerMode.manual`: Sonst beanspruchen sie den Langdruck des Kontextmenüs.
- Fortschrittsdialoge über ihre eigene Route schließen, Notifier erst nach `route.completed` freigeben.
- Nach `await` prüfen, ob der Dialog-Kontext noch lebt.
- Lange Menütexte innerhalb der Zeile umbrechen oder begrenzen.
- Im Planer kein zusätzliches Erinnerungsbanner in der Tagesansicht: Banner und Monatsraster drücken die Eingabe auf Höhe null.
- Planer-Seiten-IDs gehören zu einem Notizbuch: vor `selectPage` Ziel prüfen und gegebenenfalls das Buch wechseln; beim Bearbeiten die Ziel-ID nie durch die aktuelle ersetzen. Ganztägig heißt `allDay: true` und `at: yyyy-MM-dd`; alte Zeitstempel nicht migrieren.
- Zwei Löschungen nie mit `||` verketten (`remove(date) || remove(time)`): Die zweite entfällt.
- Beim Entfernen einer Funktion auch Befehle, Kürzel, Hilfsmethoden und Abhängigkeiten prüfen. Die Darstellung alter Notizen ist kein toter Code.

## Tests
- Widgettests haben eine künstliche Uhr: Timer rechtzeitig beenden, echtes Datei-I/O außerhalb ausführen, statische Future-Warteschlangen freigeben.
- Testdoubles müssen neu benötigte Notifier bereitstellen.
- SQLite-DLLs aus einer Kopie laden, sonst sperrt der Test den nächsten App-Build.
- Headless fehlt PDFium: Diese Fälle werden übersprungen, Mocks ersetzen die Prüfung im Programm nicht.
- Hot Reload und saubere Analyse beweisen keine grüne Suite.

## CI und Pakete
- **Linux:** Das gecachte Flutter-SDK kann dem Host-Benutzer gehören. Vor dem ersten Flutter-Aufruf nur `$FLUTTER_ROOT` als `safe.directory` freigeben, nie `*`.
- **Linux:** `flutter_js` 0.8.7 meldet QuickJS unter falschem Namen. Das eigene CMake installiert es nach der Bundle-Bereinigung erneut. Für einzelne `ldd`-Prüfungen `LD_LIBRARY_PATH` auf Bundle/lib und Bundle setzen.
- **macOS:** `lipo <Datei> -verify_arch arm64 x86_64`: Die Datei steht vor dem Befehl.
- **Release-Shell:** läuft mit `bash -e`; `((patch++))` bricht bei 0 ab. `patch=$((patch + 1))` verwenden.
- **Docker:** Der Server läuft als uid 10001. `curl --create-dirs` legt Ordner mit `0750` an, der Server liefert dann 404. Dateien im Image für alle lesbar machen; unter Windows fällt das nicht auf.
