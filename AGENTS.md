# Openote

## Brain
Globale Regeln & Skill-Kompass: Dokumente\brain\AGENTS.md (zuerst lesen)
Projektkarte: Dokumente\brain\projects\Openote.md

## Dieses Projekt
Nur lesen, was die Aufgabe braucht. Der aktuelle Code ist die technische Wahrheit.
- Stand & nächste Schritte: STATUS.md
- Features (Überblick): docs/features.md · Bedienregeln und entfernte Funktionen im Detail: PRODUCT.md
- Entscheidungen: docs/entscheidungen.md
- Aktueller Bauauftrag mit Checkliste: docs/paket-1.md · Später: docs/ideen.md · Abgleich mit Upstream und was fest bleibt: docs/upstream-abgleich.md
- Design (nur bei UI): DESIGN.md
- Architektur: ARCHITECTURE.md · Stolperstellen (zuerst bei Windows-Buildproblemen): LEARNINGS.md
- Offene Geräteprüfungen und Release-Notizen: TASKS.md

## Befehle
Im jeweiligen Paket `app/` oder `scanner/` ausführen.
- Starten: flutter run · Prüfen: flutter analyze · Tests: flutter test

## Regeln
- Windows-App und Android-Scanner bleiben gemeinsam im Repository.
- Bestehende Funktionen, Notizformate, unbekannte Blöcke, Sicherungen und QR-Übertragung erhalten.
- Kleine, gezielte Änderungen. Vorhandene lokale Änderungen erhalten.
- Keine globalen SDK-/Pub-Cache-Patches und keine pauschalen Paketupdates.
- Funktionale Regressionstests behalten; Fehler nicht durch Löschen oder Abschwächen von Tests verstecken.
- Für reine Dokumentationsänderungen keine vollständige Testsuite starten.
- Manuelle Geräte- und Bedienprüfungen übernimmt Daniel.
- Kein Push und kein Release ohne ausdrücklichen Auftrag. Nur „Main release“ veröffentlicht.
- Vor einem Release den markierten Abschnitt „Nächstes Release“ in TASKS.md aktualisieren (Markierungen erhalten).
- Keine Schlüssel, persönlichen Notizen oder lokalen Testdaten einchecken.
