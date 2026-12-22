# Aufgaben

Release-Notizen und offene Prüfungen. Erledigtes wird gelöscht (steht in Git), Projektstand in STATUS.md, Ideen in docs/ideen.md.

## Nächstes Release

Vor jedem „Main release“ den Text zwischen den Markierungen durch die neuen Änderungen aus Nutzersicht ersetzen. Die Markierungen bleiben stehen. Unveränderter Text wird nicht noch einmal veröffentlicht, dann erscheint nur ein Wartungshinweis. **Aktuell steht hier noch der Text von v0.8.131.**

<!-- release-notes:start -->
- Karteikarten: Neuer Knopf „Karteikarten“ im Navigator. In jedem Buch legst du
  Ordner und Kartensätze an und lernst mit Karteikarten, Schreiben, Multiple
  Choice oder Vokabeltest. Angefangene Runden setzt du auf „Start“ fort.
- Flows: Karten aus mehreren Büchern zusammenstellen, auf Wunsch täglich,
  wöchentlich oder monatlich neu gemischt.
- Karten aus einem Foto: Prompt kopieren, mit dem Foto an einen Chatbot geben,
  Ergebnis einfügen. Die ganze Sammlung lässt sich als ZIP sichern und laden.
- MCP: Claude kann deine Karteikarten lesen, Kartensätze anlegen und Karten
  eintragen, zum Beispiel direkt aus einem Foto.
- Sync: Karteikarten, Runden und Flows werden über deinen Server abgeglichen.
  Im Browser und am Handy kannst du lernen und Karten bearbeiten.
- Einstellungen übersichtlicher, mit klaren Gruppen.
- Server-Update: vorher ein Backup machen, dann `docker compose pull` und
  `docker compose up -d`. Beim ersten Start baut der Server seine Datenbank
  einmal für die Karteikarten um.
<!-- release-notes:end -->

## Geräteprüfungen (Daniel)

✔ geht → Zeile löschen. ✘ geht nicht → Notiz dazu. Alles hier ist gebaut, aber noch nicht als am Gerät geprüft eingetragen.

### Paket 1 (16.12.2026)
- [ ] Wortzahl, Seitenübersicht (Gliederung, Tags, Links) und „Zuletzt“ sind weg; der Papierkorb bleibt unten im Navigator
- [ ] Eingeklappter Navigator: quadratische Seitenkacheln, so hoch wie eine Seitenzeile
- [ ] „+ Neue Seite“ steht direkt unter der letzten Seite
- [ ] Eckgriff sitzt außen auf der Ecke. Diagonal ziehen skaliert, um die Bildmitte bewegen dreht; ein Strg+Z nimmt alles zurück
- [ ] Ovale Seitengriffe sitzen mittig auf der Linie und sind deckend
- [ ] Schreibleiste oben: Werkzeuge beschriftet, Farben und Dicke darunter
- [ ] Schreibleiste links: lesbar, drei Farbspalten, nichts gequetscht
- [ ] Kalender-Zähler: nur heute Fälliges, Überfälliges und wartende Erinnerungen; ab 10 „9+“, rot nur bei Überfälligem
- [ ] Kästen frei verschieben: Hilfslinien an gemeinsamen Kanten und bei gleicher Breite oder Höhe, Kasten bleibt eingerastet

### Handy-Scanner
- [ ] QR-Code öffnet die Webseite auf Android und iPhone im gemeinsamen WLAN
- [ ] Foto aufnehmen → Zuschnitt mit vier Ecken und Lupe öffnet sich direkt
- [ ] Mehrere Bilder und PDFs zusammen senden; sie landen auf der gekoppelten Seite

### Stift und Touch
- [ ] Schreiben, Speichern, Neustart, Undo/Redo, Stift- und Radierertaste, Lasso, Pinch-Zoom, Zweifinger-Lineal
- [ ] Radierer in beiden Modi schnell und fein, Textmarker-Ränder, Knopfwechsel bei Kontakt und Hover
- [ ] Kurze Tupfer mit Stift, Kugelschreiber und Textmarker bleiben als Punkt stehen
- [ ] Gewähltes Werkzeug bleibt nach dem Abheben aktiv; Schreiben aus dem Auswahlmodus kehrt zur Auswahl zurück
- [ ] Handballenschutz: Hand vor dem Stift auflegen, Ärmel am Scrollbalken, Schreibpausen, Wischen und Zoomen bei aufliegender Hand
- [ ] Eigene Handschrift (Beta): Einlernen, Varianten, Einfügen. Tritt der sporadische Hänger des Schreibfelds noch auf?

### Navigator und Menüs
- [ ] Sektionen (oben und links) und Seiten mit Maus und Finger verschieben, auch in langen Listen und in andere Sektionen oder Gruppen
- [ ] Seite 0,5 s über einer anderen halten: Vorschau als Unterseite, Loslassen übernimmt, Wegziehen bricht ab
- [ ] 0,6 s ruhig halten öffnet das Kontextmenü, auch eingeklappt
- [ ] „Verschieben nach …“: Sektion in anderes Buch, Seite samt Unterseiten; PDFs, Anhänge und Passcodes bleiben
- [ ] Seitenmenü: alle Exportformate; Menü weicht am Fensterrand aus
- [ ] Nach dem Löschen einer Seite folgt die nächste derselben Sektion, am Ende die vorherige

### Kalender, Einstellungen, Bücher
- [ ] Kalender: Tag antippen, Aufgabe mit Enter speichern, lange Texte, „Alle anzeigen“, Entwürfe beim Tageswechsel, Knopf für den aktuellen Monat
- [ ] Einstellungen: Themenwahl, Lesbarkeit, ganze Schalterzeile bedienbar
- [ ] Bücher- und Backup-Auswahl: lange Namen, viele Bücher, Farben, Einzel- und Gesamtsicherung

### PDF, Import, Export
- [ ] PDF nachschärfen und verschieben ohne Bildsprung; schließen während des Renderns, sofort neu starten
- [ ] Die früher fehlerhafte Original-PDF erneut importieren
- [ ] Bilder und PDFs importieren: Reihen wachsen rechts, Spalten unten, 36 px Abstand, auch bei mehreren Scans gleichzeitig und alten PDFs
- [ ] PDF-Export mit echtem Foliensatz: normal (keine Folie zerschnitten), „2 pro Blatt“, „4 pro Blatt“, mit Handschrift auf und neben den Folien
- [ ] Fortschrittsanzeige und Zielauswahl; „Save original“ speichert dieselbe PDF nur einmal

### Start, Update, MCP
- [ ] Schließen und sofort neu öffnen; während des Setups starten; Start nach dem Update
- [ ] Große Notizbücher und laufende Videos beim Schließen und beim Backup
- [ ] MCP dauerhaft im KI-Client einrichten; gesperrte Seiten bleiben gesperrt

### macOS und Linux
Die Pakete bauen seit v0.8.131 in der CI. Auf echten Geräten ist noch nichts geprüft.
- [ ] macOS (Intel und Apple Silicon) und Linux (DEB und RPM): Installation, Start, Speichern und Neustart, PDF, Video, OneNote-Import, Handy-Scan, MCP
- [ ] Linux zusätzlich: Menüeintrag und Öffnen per Datei

## Sonst offen
- macOS-Pakete sind nur ad-hoc signiert; Developer-ID und Notarisierung fehlen.
- Website: im GitHub-About verlinken, in der Search Console anmelden und `https://kingdaniel4747.github.io/openote/sitemap.xml` einreichen; Sichtprüfung im Browser.
- Größenbereinigung bestehender Notizbücher ist nicht gebaut.
- VS Code zeigt einen Auto-Fix-Dialog, dessen Wortlaut noch fehlt.
