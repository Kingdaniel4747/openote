# Abgleich mit Upstream (icmric/openote)

**Stand:** Abgleich 1 abgeschlossen am 16.12.2026 (v0.8.128), verglichen bis upstream **v1.0.3, Commit 4beb706** (02.12.2026). Gemeinsame Basis: ee0fa22 (22.08.2026).

## Nächster Abgleich
1. Upstream klonen, nur Änderungen nach 4beb706 ansehen (`git log 4beb706..`, Release-Notes ab v1.0.3).
2. Was unter „Fest bei uns“ steht, nicht neu fragen.
3. Neue Punkte und „Noch nicht entschieden“ Daniel vorlegen, Ja oder Nein abwarten, dann bauen.
4. Funktion und Aussehen nachbauen, Code nicht blind kopieren (Ausnahme Mathe, siehe docs/entscheidungen.md).
5. Fertig, wenn jeder neue Punkt ein Ergebnis hat und oben der neue Commit steht.

## Fest bei uns (nicht wieder anbieten)
- **Eigener Sync:** kein Git-, Drive- oder Geräte-Sync, kein Gerätename, kein Merge-Dialog.
- **Eigene Karteikarten:** weder Lernkarten noch Study-Panel von upstream.
- **Eigene Browser-Ansicht** über unseren Server, nicht die Web-Demo.
- **Eigener MCP-Dienst**, nicht der KI-Dialog.
- **Navigator zeigt nur das gewählte Buch:** kein Notizbuch-Baum, keine einklappbare Abschnittsspalte. Das Bücherverzeichnis bleibt.
- **Kein Seitenverlauf**, keine automatischen Backups je Buch, kein Zusammenführen und kein Duplizieren von Büchern. ZIP-Backups von Hand bleiben.
- **OneNote nur lokal** aus .one/.onepkg: keine Microsoft-Anmeldung, kein Mehrfachimport.
- **Tabellen und Bilder bleiben eigene Kästen.**
- **Formelleiste** als Zusatzzeile unter der Werkzeugleiste.
- **Stift:** Stillhalten = perfekte Linie oder Form, Radieren per Seitenknopf, Finger zeichnet in „Automatisch“ nie.
- **Eigene Rechtschreibprüfung** statt Harper, keine Willkommenstour.
- **Wortzahl und Seitenübersicht** wurden übernommen und auf Daniels Wunsch wieder entfernt.
- **Nur bei uns:** MyHandwrite (Beta), Splitscreen, Scanner-Kopplung, eigenes Windows-Fenster.

## Noch nicht entschieden (beim nächsten Abgleich fragen)
- Textprüfung als Panel mit Fehlerliste und „Alle beheben“ (`ui/review_panel.dart`, hängt an Harper)
- Handy-Layout: schmale Kopfleiste, Navigator als Schublade (`ui/phone_shell.dart`)
- Ein Export-Dialog für Seite, Abschnitt, Gruppe und Buch mit Format-Karten (`ui/export_dialog.dart`)
- Theme-Galerie mit Vorschaubildern (`ui/theme_gallery.dart`)
- Prüfungsdatum am Abschnitt (`ui/exam_date.dart`), „Vor dem Unterricht erinnern“ (`ui/event_alert_dialog.dart`)
- Weitere Sprachen (zurückgestellt)

## Ergebnis von Abgleich 1
Die Kürzel kommen in Entscheidungen, Tests und Commits vor. Den vollen Wortlaut zeigt `git show v0.8.131:docs/upstream-abgleich.md`.

| Bereich | Übernommen | War schon da | Abgelehnt |
|---|---|---|---|
| A Daten & Speichern | A1 SQL-Sperre, A2 Eingeklapptes merken, A6/A7 Undo für Seiten, A9 Papierkorb-Meldung, A10 Entf-Schutz, A11 Bild beim Kopieren, A14 Bildformat, A19 OneNote-Nummerierung, A21 Passcode je Fenster | A3, A4, A5, A8 | A12, A13, A15–A18, A20 |
| B Navigator | B2 Verschieben, B3 Größe und Ort, B4 Gruppieren, B5 Papierkorb im Fuß, B6 Rechtsklick, B9 Seitenlink, B10 Duplizieren, B11 Seitenvorgaben | B7 | B1, B8 |
| C Text | C1 Strg+B/I/U, C3 Fett löschen, C4 Tabellenbedienung, C5 Spalten ziehen, C6 Links, C7 Mitrollen, C8–C10 Einfügen und HTML, C11 Bild löschen, C12 SVG, C13 Gruppen, C15 Strg+Y, C16 Mathe-Tempo, C17 Code-Box | C2, C14, C18 | – |
| D Stift & PDF | D3 Leertaste, D4/D5 Lasso, D7/D8 Farben, D9–D11 Folien und Auswahl, D12 Stifttest, D15 Ziehen bei Zoom, D16 Formatbeschreibung | D1, D6, D13, D14 | D2 |
| E Mathe | E1–E5 | – | – |
| F Oberfläche | F1 Midnight, F2 Größe, F4 (wieder entfernt), F5 Exportfenster, F6–F8 Meldungen und Menüs, F12 Sprache, F14 Tempo | F3, F10 | F9, F11, F13 |
| G Anders bei uns | – | – | G1–G4 |

**Bewusst nur teilweise:** B3 ohne Listenlayout und „Von diesem Gerät entfernen“ · B4 zwei Knöpfe statt ein Plus · C4 keine Tabelle im Absatz · C5 keine automatische Spaltenbreite · C9 beim Einfügen in einen Kasten keine Bilder oder Handschrift · C10 HTML ohne Bilder · D4 kein Löschen-Knopf für einzelne Striche.

**Nicht gemessen:** Tempo bei viel Mathe (C16) und Ziehen auf vollen Seiten (D15).
