# Abgleich mit Upstream (icmric/openote)

**Status: abgeschlossen am 16.12.2026, veröffentlicht als v0.8.128.**
Gemeinsamer Stand bis 22.08.2026 (Commit ee0fa22). Verglichen mit upstream **v1.0.3 (02.12.2026, Commit 4beb706)**.
Markierung: `[ ]` offen · `[x]` übernommen · `[-]` abgelehnt · `[=]` war schon da · `[~]` zurückgestellt

## Nächster Abgleich: so geht's
1. Upstream klonen, nur Änderungen **nach 4beb706** ansehen (`git log 4beb706..`, Release-Notes ab v1.0.3).
2. Jeden Punkt gegen „Fest bei uns“ unten prüfen: Was dort steht, wird nicht neu gefragt.
3. Neue Punkte als eigener Abschnitt (z. B. „Abgleich 2“) mit derselben Markierung anhängen. Daniel sagt Ja/Nein, dann bauen.
4. Nur Funktion und Aussehen nachbauen, keinen Code blind kopieren (Ausnahme Mathe, siehe entscheidungen.md).

## Fest bei uns (nicht wieder anbieten)
- **Kein Sync von upstream.** Git/Drive/Geräte-Sync, Gerätename, Merge-Dialog, Backup-Schalter, Git-Beitreten. Daniel plant einen eigenen Sync-Ansatz (docs/ideen.md). Der Rust-Merge (`onote_core_merge`, `mergeMirrors` in core/onote_ffi.dart) bleibt dafür liegen.
- **Keine Lernkarten / kein Study-Panel.** Daniel hat eine eigene Idee.
- **Kein Notizbuch-Baum links.** Das Bücherverzeichnis (Notizbuch-Verwaltung) bleibt, der Navigator zeigt nur das gewählte Notizbuch.
- **Kein Seitenverlauf** (frühere Versionen), keine automatischen Backups; ZIP-Backups von Hand bleiben.
- **Keine Microsoft-Anmeldung**: OneNote-Import nur lokal aus .one/.onepkg.
- **Keine Willkommenstour**, keine Web-Demo, kein Harper (eigene Rechtschreibprüfung bleibt).
- **Tabellen und Bilder bleiben eigene Kästen**, nicht Teil eines Absatzes.
- **Formelleiste als Zusatzzeile** unter der Werkzeugleiste, nicht in der Leiste.
- **Stift**: Stillhalten = perfekte Linie/Form, Radieren nur per Seitenknopf, Finger zeichnet in „Automatisch“ nie.
- **MCP gehört uns**: eigener Ansatz (heute lesend, geplant: volle Bedienung, docs/ideen.md), nicht der KI-Dialog von upstream.
- **Nur bei uns**: MyHandwrite (Beta), Splitscreen, Scanner-Kopplung, eigenes Windows-Fenster, Bücherverzeichnis.

## Gesehen, noch nicht entschieden
Upstream hat das, bei uns gibt es nichts Gleiches. Beim nächsten Abgleich fragen.
- Text-Prüfung als Panel: alle Fehler als Liste, „Alle beheben“, Haken/Kreuz pro Fehler (ui/review_panel.dart, hängt an Harper)
- Handy-Layout: schmale Kopfleiste, Navigator als Schublade (ui/phone_shell.dart)
- Ein Export-Dialog für Seite/Abschnitt/Gruppe/Notizbuch mit Format-Karten (ui/export_dialog.dart); bei uns Export-Menü
- Theme-Galerie mit Vorschaubildern in den Einstellungen (ui/theme_gallery.dart)
- Kalender: Prüfungsdatum direkt am Abschnitt (ui/exam_date.dart), Einstellungen „Vor dem Unterricht erinnern“ (ui/event_alert_dialog.dart), Kalender-Zähler nur für heute/überfällig

## A. Daten & Speichern (Kern)
- [x] A1 SQL-Box kann keine Dateien schreiben (ATTACH/VACUUM INTO gesperrt) – 15.12.2026
- [x] A2 Eingeklappte Gruppen/Seiten bleiben nach Neustart eingeklappt (bei uns nur im Speicher) – 15.12.2026
- [=] A3 Handschrift vervielfacht sich nicht, wenn eine nicht offene Seite gespeichert wird (Planer-Haken, Duplizieren, PDF-Sperre); kaputte Seiten beim Lesen reparieren — bei uns nicht betroffen: Fehler kam von seinen losen Pro-Strich-Blöcken (1.0.2), die es bei uns nicht gibt; einziger Speicherweg läuft über persistAll (Code gelesen, 15.12.2026)
- [=] A4 Radieren bis auf einen Strich holt die anderen nicht zurück — gleiche Ursache wie A3, bei uns nicht vorhanden (Code gelesen)
- [=] A5 Jedes Notizbuch öffnet auf der zuletzt offenen Seite — schon da (`lastPages` in app_state.dart)
- [x] A6 Strg+Z holt gelöschte Seite/Abschnitt/Gruppe zurück, Meldung mit „Rückgängig“ – 15.12.2026 (Strg+Z nur, solange nichts anderes passiert ist; Meldungs-Knopf holt immer genau diesen Eintrag)
- [x] A7 Strg+Z nimmt auch das Anlegen von Seite/Abschnitt/Gruppe zurück – 15.12.2026 (Strg+Y bringt es wieder; Zurücknehmen legt es in den Papierkorb)
- [=] A8 Ein Papierkorb für Notizbücher, Abschnitte, Gruppen und Seiten (je markiert, was es ist) — schon da (ein Papierkorb, Symbol je Art); Unterschied: Seiten/Abschnitte nur aus dem offenen Notizbuch, bei ihm aus allen
- [x] A9 Löschen sagt „in den Papierkorb verschoben“; nach Löschen einer Seite bleibt man im selben Abschnitt – 15.12.2026 (im selben Abschnitt bleiben war schon da; neu: Meldung „Moved X to the recycle bin“ mit Undo auch beim Löschen über das Menü)
- [x] A10 Entf löscht nicht mehr den ganzen Abschnitt, wenn man nicht auf ihn gezielt hat – 15.12.2026 (Abschnitts-/Gruppenzeile gibt Entf beim Klick woanders ab: TapRegion in ui/sidebar.dart)
- [x] A11 Bild, das in ein anderes Notizbuch eingefügt wird, behält sein Bild – 15.12.2026 (fehlende Bild-/PDF-/Datei-Blobs werden beim Einfügen aus dem Quell-Notizbuch mitkopiert: `_carryClipboardBlobs`)
- [-] A12 Verschollenes Bild wird gefunden, wenn ein Cloud-Ordner es umbenannt hat (Bytes geprüft, nichts gelöscht) — übersprungen: Bilder liegen bei uns im Container, kein Sync
- [-] A13 Bild, das noch nachkommt, erscheint, sobald es da ist; Warnung verschwindet von selbst — übersprungen: kein getrenntes Nachladen bei uns
- [x] A14 Importiertes Bild behält sein echtes Format – 15.12.2026 (OneNote-Import erkennt JPEG/GIF/WebP/BMP/TIFF an den Bytes: `imageMimeOf` in export/onenote_import.dart)
- [-] A15 Frühere Versionen einer Seite ansehen/wiederherstellen — Daniel will keinen Seitenverlauf (15.12.2026)
- [-] A16 Backups: ein Schalter pro Notizbuch in „Dateien und Speicher“ — übersprungen (15.12.2026), manuelle ZIP-Backups bleiben
- [-] A17 Notizbücher zusammenführen (eins in ein anderes, als Gruppe oder lose Abschnitte, ein Strg+Z) — übersprungen (15.12.2026)
- [-] A18 Mehrere OneNote-Notizbücher auf einmal importieren — abgelehnt (15.12.2026), die Mehrfachauswahl im Original gehört zum Microsoft-Import aus A20
- [x] A19 Lokaler OneNote-Import erhält Nummerierungen (1, I, i, A, a) und Bilder in Tabellenzellen. Tabellen mit Bildern erscheinen nur einmal (15.12.2026).
- [x] A21 Passcode pro Seitenfenster und Besuch, kein MCP-Zugriff auf geschützte Seiten, „Bei jedem Öffnen“ bleibt bis zum Seitenwechsel entsperrt (15.12.2026)
- [-] A20 OneNote direkt per Microsoft-Anmeldung importieren (ohne Export) — abgelehnt (15.12.2026), keine Microsoft-Anmeldung in Openote

## B. Navigator / Seitenleiste
- [-] B1 Alle Notizbücher als Baum in einer Seitenleiste, eigene Farbe/Symbol, Reihenfolge per Ziehen, ausblenden — abgelehnt (15.12.2026), Navigator bleibt beim jeweils ausgewählten Notizbuch
- [x] B2 Abschnitt/Gruppe in ein anderes Notizbuch ziehen (mit Strg+Z) – 15.12.2026 (über „Verschieben nach …“ statt Ziehen, da B1 abgelehnt; jetzt auch Gruppen, mit Unterabschnitten, Passcodes, Bildern; Strg+Z/Strg+Y über Notizbücher hinweg)
- [x] B3 Notizbuch-Verwaltung neu: Ort, Größe nach Art (Seiten, Bilder, Verlauf), umbenennen, Farbe, duplizieren – 15.12.2026 teilweise: eigene Verwaltung bleibt; neu Größe (Seiten / Bilder & Dateien) und Speicherort mit „Ordner öffnen“. Abgelehnt: Liste+Details-Layout, Duplizieren, „Von diesem Gerät entfernen“
- [x] B4 Ein Plus für Abschnitte; Abschnitt auf Abschnitt ziehen = Gruppe; „In Gruppe verschieben“ bietet neue Gruppe an – 15.12.2026 teilweise: „In Gruppe verschieben“ bietet „Neue Gruppe“ (an der Stelle des Abschnitts). Ein Plus: eigene zwei Knöpfe bleiben. Abschnitt 0,5 s über anderem Abschnitt halten = neue Gruppe (wie bei Unterseiten)
- [x] B5 „Zuletzt“ und „Papierkorb“ als feste Orte unten in der Leiste – 15.12.2026: Fuß der Leiste mit „Zuletzt“ (war vorhanden, aber nicht erreichbar) und „Papierkorb“ (Knopf aus der Kopfzeile dorthin verschoben)
- [x] B6 Rechtsklick auf leere Fläche der Liste (neue Seite/Abschnitt) – 15.12.2026: Abschnittsliste: Neuer Abschnitt / Neue Abschnittsgruppe; Seitenliste: Neue Seite (`_blankMenu`)
- [=] B7 Seite/Abschnitt in den leeren Bereich unter der Liste ziehen → ans Ende – 15.12.2026 geprüft: war schon so (Test in nav_foot_test.dart)
- [-] B8 Abschnittsspalte einklappbar
- [x] B9 Seite aus dem Navigator auf die Seite ziehen → Live-Fenster bzw. Seitenlink – 15.12.2026 nur Seitenlink: Drop auf die offene Seite legt `[[Titel|id]]` an die Drop-Stelle. Kein Fenster (Seitenfenster-Einfügen bleibt entfernt)
- [x] B10 Umbenennen und Duplizieren im Rechtsklickmenü – 15.12.2026: „Duplizieren“ für Seiten (mit Unterseiten) und Abschnitte; nicht bei eigenem Passcode (`duplicateNode`)
- [x] B11 Neue Seite übernimmt Linien, Raster, Breite, Papier der Seite darüber (Vorlagen entfallen) – 15.12.2026: Hintergrund, Rastergröße und Breite kommen jetzt dazu (Papier/Querformat gab es schon)

## C. Text & Editor
- [x] C1 Strg+B/I/U gilt für das, was man als Nächstes tippt; Knopf leuchtet solange – 15.12.2026: Strg+B/I/U im leeren Raum wartet auf den nächsten Buchstaben, Knopf leuchtet (`pendingMarks`, `PendingMarksFormatter`)
- [=] C2 Formatierungen frei kombinierbar; Entfernen klappt unabhängig von anderen Stilen; Rücktaste am Ende eines formatierten Worts – 15.12.2026 geprüft: kombinieren, einzeln entfernen und Rücktaste am Wortende gab es schon (Tests vorhanden)
- [x] C3 Fett-Wort löschen nimmt alles; Markup taucht nie sichtbar auf – 15.12.2026: markiertes formatiertes Wort löschen nimmt die Markierungen mit; Markup bleibt unsichtbar
- [x] C4 Tabelle gehört zum Absatz: in Zelle klicken und tippen, Tab nach Wort = Tabelle, Tab in letzter Zelle = neue Zeile, Rechtsklick-Menü – 15.12.2026 teilweise: Klick in Zelle tippt dort, Tab in letzter Zelle = neue Zeile, Rechtsklick: Zeilen/Spalten einfügen/löschen. Nicht: Tabelle im Absatz, Tab nach Wort = Tabelle (Tabelle bleibt eigener Kasten)
- [x] C5 Tabellenspalten passen sich an, Spaltenbreite ziehen ohne Tabelle zu öffnen; Strg+Z in Zelle löscht nicht die Tabelle – 15.12.2026: Spaltenränder ziehbar, auch ohne die Tabelle zu öffnen; Strg+Z in Zelle war schon korrekt (Test). Nicht: automatische Breite nach Inhalt
- [x] C6 Links: bleiben ihre Wörter, Strg+K setzt/bearbeitet Link, „Seitenlink“ heißt „Link“ – 15.12.2026: Links zeigen im Editor nur ihre Wörter, Strg+K setzt/ändert/entfernt einen Link, Einfügen-Eintrag heißt „Link“
- [x] C7 Seite scrollt beim Schreiben über den Fensterrand mit – 15.12.2026: Tippen über den Fensterrand rollt die Seite mit (CanvasController.reveal)
- [x] C8 Einfügen landet unter dem zuletzt bearbeiteten Kasten bzw. am Mauszeiger – 15.12.2026: Strg+V landet unter dem zuletzt bearbeiteten Kasten, Rechtsklick ▸ Einfügen am Zeiger (war schon); mehrere Blöcke behalten ihre Anordnung
- [x] C9 Kasten in Kasten einfügen (ausschneiden, in anderen Kasten klicken, einfügen) – 15.12.2026: Kopieren/Ausschneiden legt die Wörter (Markdown) in die Zwischenablage; Einfügen in einen anderen Kasten übernimmt sie formatiert. Bilder/Handschrift nicht
- [x] C10 Blöcke kopieren und in Word/Google Docs einfügen – 15.12.2026: Kopieren legt zusätzlich HTML ab (Überschriften, Listen, Fett/Kursiv, Links, Tabellen) für Word/Google Docs. Bilder nicht
- [x] C11 Bilder: Klick wählt aus, Rücktaste neben Bild löscht es ganz, Bild hat eigene Zeile, „Bild speichern unter…“ – 15.12.2026: Rücktaste/Entf neben Bild löscht das ganze Bild, Rechtsklick ▸ „Bild speichern unter…“; eigene Zeile und Auswahlrahmen waren schon da
- [x] C12 SVG-Zeichnungen; Bild auf leere Fläche = Kasten zum Tippen – 15.12.2026 teilweise: SVG wird beim Einfügen/Ziehen/Einfügen-Menü als scharfes Bild (1600 px) übernommen. „Bild auf leere Fläche = Textkasten“ abgelehnt (Bilder bleiben eigene Blöcke, PRODUCT.md)
- [x] C13 Mehrere Dinge auswählen und gruppieren (auch Handschrift + Kasten) – 15.12.2026: Strg+G / Strg+Umschalt+G und Rechtsklick ▸ Gruppieren; Klick auf ein Teil wählt die ganze Gruppe, zweiter Klick das einzelne Teil
- [=] C14 Seitentitel mit einem Klick bearbeitbar; Enter aus dem Titel springt in die Seite – war schon da: ein Klick öffnet den Titel, Enter springt in die Seite
- [x] C15 Strg+Z/Y funktionieren beim Tippen eines Namens/Titels – 15.12.2026: Strg+Z ging schon; Strg+Y in allen Textfeldern ergänzt
- [x] C16 Tippen auf Seiten mit viel Mathe ist nicht mehr langsam – 15.12.2026: Formeln werden nur neu berechnet, wenn sie sich ändern (OnoteMath merkt sich das Ergebnis); nicht gemessen
- [x] C17 Code-Box: Kommentare grün, Strings warm; neue Code-Box in letzter Sprache; fragt vor dem Ausführen – 15.12.2026: Kommentare grün, Strings warm; neue Code-Box in zuletzt gewählter Sprache (gespeichert); fragt einmal pro Box und Sitzung vor dem Ausführen
- [=] C18 Dollarzeichen werden beim Öffnen nicht gelöscht (bei uns vermutlich nicht betroffen, prüfen) – geprüft: Öffnen/Schließen lässt alle $ unverändert (Test in editor_engine_test)

## D. Stift, Handschrift, PDF
- [=] D1 Gerade Linien und einfache Formen mit dem Stift (als Tinte) – war schon da: Stift kurz still halten macht Linie/Form (Formerkennung, abschaltbar)
- [-] D2 Stift still halten zum Radieren – abgelehnt (Daniel 15.12.2026): Stillhalten nach Linie/Form = perfekte Linie/Form (D1), Stillhalten ohne Strich = nichts, Radieren nur über den Seitenknopf
- [x] D3 Leertaste halten und ziehen = Seite verschieben – 15.12.2026: Leertaste halten + Maus ziehen schiebt die Seite (nicht beim Tippen); Leertaste startet kein Tippen mehr in einem ausgewählten Kasten
- [x] D4 Lasso wählt auch Kästen, Bilder, Graphen; Schleife wird beim Zeichnen sichtbar; ein Strich bietet Löschen an – 15.12.2026: Lasso wählt auch Kästen/Bilder/Graphen (mind. halb innen, Folien ausgenommen); Schleife war schon beim Zeichnen sichtbar. Nicht: Löschen-Knopf für einen einzelnen Strich
- [x] D5 Lasso verschiebt Striche nicht mehr in andere Kästen – 15.12.2026: Ganz eingefangene Handschrift bleibt unverändert; nur angeschnittene wird geteilt, nie mit anderer zusammengeschweißt
- [=] D6 Radierer zeigt seine Reichweite – war schon da: Radierer zeigt seinen Kreis bei Berührung (beim Schweben bewusst nicht)
- [x] D7 Strg+Umschalt+C tauscht die letzten zwei Farben – 15.12.2026: Strg+Umschalt+C wechselt zwischen den letzten zwei Textfarben (Start: Rot und Automatisch)
- [x] D8 Textmarker mit Farbwähler, getrennt von Textfarbe; im Dunkelmodus abgeschwächt – 15.12.2026: Markieren-Knopf mit Farbpfeil, neues Format `{{=RRGGBB text}}`, `==x==` bleibt Gelb; Dunkelmodus dämpft per Transparenz
- [x] D9 Mittlere Maustaste schiebt auch über PDF/Bild; Auswahlrechteck über Folien – 15.12.2026: Mittlere Taste war schon da (jetzt mit Test); Auswahlrechteck startet auf gesperrten Folien. Ungesperrte Folien lassen sich weiter durch Ziehen verschieben
- [x] D10 PDF als Ganzes sperren/entsperren; gesperrte Folie verhält sich wie Hintergrund – 15.12.2026: Rechtsklick „Alle Seiten dieser PDF sperren/entsperren“; gesperrtes Bild/Folie wird per Klick nicht ausgewählt, Rechtsklick-Menü bleibt
- [x] D11 Auswahlrechteck nimmt nur, was es abdeckt – 15.12.2026: mindestens die Hälfte der Fläche muss im Rechteck liegen
- [x] D12 Einstellungen ▸ Stift- und Touch-Test – 15.12.2026: Einstellungen ▸ Stift und Touch ▸ „Test öffnen“ zeigt Gerät, Tasten, Druck und was eine Seite daraus macht (ui/pen_test_dialog.dart)
- [=] D13 Finger zeichnet nicht mehr, sobald ein Stift benutzt wurde – war schon strenger: in „Automatisch“ zeichnet der Finger nie (nur „Immer“). Bleibt so (Daniel 15.12.2026): Finger verschiebt nur, geschrieben wird mit dem Stift
- [=] D14 Touch: Zwei-Finger-Zoom auch auf Kasten, hält den Startpunkt; Finger über Kasten scrollt – war schon da, jetzt mit Tests (Zoom mit Finger auf Kasten, Startpunkt, Schieben bei maximalem Zoom)
- [x] D15 Gezogener Kasten folgt dem Zeiger bei jedem Zoom; Ziehen auf vollen Seiten flüssig – 15.12.2026: Textkasten mit dem Finger verschoben lief bei Zoom ≠ 100 % vor/nach (Zoom doppelt verrechnet), behoben; Maus und Größenänderung waren richtig. Nicht gemessen: Flüssigkeit auf vollen Seiten
- [x] D16 Handschrift-Format als Spezifikation dokumentiert – 15.12.2026: docs/handschrift-format.md mit Byte-Beispiel, das ein Test gegen den Encoder prüft

## E. Mathe
- [x] E1 Werte in Formeln mit mehreren Variablen einsetzen. „Auswerten“ steht seit E3 direkt neben „Graph“.
- [x] E2 Große Operatoren vorbefüllt; Symbol mit mehreren Kürzeln; Teil markieren + `(`/`[`/`{` umklammert
- [x] E3 Formelleiste mit „Graph“ und „Auswerten“ in der Zeile. Bei wenig Platz wechseln hintere Symbolgruppen in „Mehr“.
- [x] E4 Screenreader liest Gleichungen vor
- [x] E5 Graph-Fehler behoben („a graph that had opinions“)

## F. Oberfläche & Einstellungen
- [x] F1 „Midnight“ und Farbwähler mit Farbrad, Helligkeit und Hex-Eingabe. Farben können zur Werkzeugleiste hinzugefügt werden.
- [x] F2 Oberflächengröße von 75 bis 200 %, abhängig von der Fenstergröße. Die Notizfläche verwendet die Schriftgrößen der Notiz.
- [=] F3 Einstellungen zeigen die Gruppen links und den Inhalt rechts, bei wenig Platz mit Gruppenauswahl.
- [x] F4 Tab „Seite“, Wortzahl mit Details und gemeinsame Seitenübersicht für Gliederung, Tags und Links. **Daniel 16.12.2026: Wortzahl und Seitenübersicht fliegen wieder raus** (docs/ideen.md). Rückgängig und Wiederholen waren bereits in der Tableiste.
- [x] F5 Gemeinsames Exportfenster im Rechtsklickmenü für die angeklickte Seite.
- [x] F6 Kurze Meldungen schließen nach höchstens fünf Sekunden. Bedienungshilfen können sie offen halten.
- [x] F7 Werkzeugleistenknöpfe nutzen die Höhe der Leiste und zeigen den Klickzeiger.
- [x] F8 Einheitliche Textmenüs mit dauerhaft sichtbarem Einfügen-Eintrag, bei leerer Zwischenablage ausgegraut.
- [-] F9 Gerätename ausgelassen, da der Fork ohne Sync arbeitet.
- [=] F10 „Fehler melden“ öffnet bereits das GitHub-Formular des Forks.
- [-] F11 Harper ausgelassen. Die Rechtschreibprüfung für Text und Handschrift bleibt.
- [x] F12 „Systemstandard“ für Deutsch und Englisch übernommen. Weitere Sprachen sind zurückgestellt.
- [-] F13 Willkommenstour abgelehnt.
- [x] F14 Werkzeugleisten werden bei unveränderten Anzeige- und Bedienzuständen wiederverwendet.

Die Tabs verwenden kompakte Symbolknöpfe bei wenig Platz. Start bündelt Absatzstile und Formatierung. Einfügen gruppiert Formel, Tabelle, Code und Board. Text-, Code- und Bildkästen zeigen beim Darüberfahren den Rahmen mit Verschiebeleiste und Größenänderung. Die Leiste sieht aus wie im Original: ein Umriss mit dem Kasten, Griff in der Mitte, Drehen (Bilder), Duplizieren und Löschen rechts, auch bei Tabellen und Datei-Karten (16.12.2026). Start-Tab sieht aus und funktioniert wie im Original, eigener Code: Felder für Format, Schrift, Größe; Symbolknöpfe ohne Namen; Farb-Split-Knöpfe; Tag-Menü am Ende; Inline-Code-Knopf entfällt wie im Original (16.12.2026).

## G. Bei uns bewusst entfernt oder anders
- [-] G1 Lernkarten neu, Study-Panel, Wiederholungen (PRODUCT.md: entfernt)
- [-] G2 Sync, Google Drive, Geräte-Identität, SSH-Schlüssel, Freigegebene Ordner (Sync bei uns entfernt)
- [-] G3 KI-Helfer von upstream (bei uns eigener MCP-Weg, siehe „Fest bei uns“)
- [-] G4 Web-Demo im Browser
