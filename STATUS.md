# Status
Stand: 12.12.2026

## Zuletzt gemacht
- 12.12.2026: Release v0.8.127 veröffentlicht (alle Plattformen grün). Windows-Workflow installiert jetzt unzip vor dem Flutter-Setup
- 11.12.2026: Gesamt-Testsuite grün (2563 bestanden, 23 übersprungen; lokal Flutter 3.50.1). Veraltete Tests an heutiges Verhalten angepasst
- 11.12.2026: Zwei Touch-Fehler behoben: Finger am Größen-/Drehgriff verschiebt nicht mehr die Seite; Halten auf gesperrtem Text/Ink öffnet das Objektmenü. Klick in ein bearbeitetes Objekt beendet die Bearbeitung nicht mehr
- 11.12.2026: Mitmachen vorbereitet: CONTRIBUTING.md, Issue-Vorlagen, README-Abschnitt „Contributing“
- 27.11.2026: Radierte Striche bei Undo/Redo, Handschrift unter vorhandenem Inhalt, „Verschieben nach …“, Seiten umordnen im eingeklappten Navigator

## Nächste Schritte
- Restliche Geräteprüfungen aus TASKS.md („Als Nächstes“); Touch-Korrekturen vom 11.12. von Daniel am 12.12. geprüft, laufen
- Auf GitHub 3–5 Issues als „good first issue“ markieren
- Ersten macOS- und Linux-Build prüfen

## Offene Probleme
- Lokal Flutter 3.50.1, CI baut mit 3.44.8; Suite unter 3.44.8 noch nicht geprüft. `flutter analyze` zeigt lokal nur 3.50-Hinweise (material.dart veraltet), keine Warnungen/Fehler
- macOS-Pakete nur ad-hoc signiert
