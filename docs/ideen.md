# Ideen & Wünsche (später)

Stand: 16.12.2026. **Was jetzt gebaut wird, steht in docs/paket-1.md.** Hier steht nur, was danach kommt. Vor dem Bauen mit Daniel brainstormen und sein Go abwarten.
Reihenfolge laut Daniel: erst Paket 1 fertig und getestet, dann Server/Sync, Web, Karteikarten, MCP, Backup.

**Als Nächstes (Daniel, 17.12.2026 abends), in dieser Reihenfolge, jeweils erst brainstormen:**
1. Stufe 4: Karteikarten/Vokabeln (Daniel wichtiger als Bearbeiten).
2. Stufe 3b: Bearbeiten im Browser (zurückgestellt 21.12.2026: erst nach den Karteikarten neu entscheiden).
3. Hinweis „Als App installieren“ am Handy: wie man Openote auf den Startbildschirm legt (noch gewünscht? fragen).

## Grundsätze (Daniel, 16.12.2026)
- **Keine Handy-App.** Openote gibt es nur als Desktop-App (Windows, macOS, Linux).
- **Scannen läuft immer über den QR-Code und eine Webseite**, die der Laptop ausliefert, mit oder ohne Server (Paket 1, Punkte 12–16). Die spätere Handy-Ansicht vom Server scannt nicht.
- **Die Handy-Ansicht vom Server** ist nur zum Lesen der Seiten und zum Karteikarten-Lernen da.
- **Der Server ist freiwillig** und selbst gehostet (für Homelabber). Openote läuft ohne ihn komplett offline. Das ersetzt die alte Entscheidung „kein Benutzerkonto, kein Cloudserver“, sobald Stufe 2 gebaut wird.

## Stufe 2: Sync-Server (Docker, Homelab)
**Stand 16.12.2026: gebaut auf Branch `feat/sync-server`** (`rust/onote_server/`, `app/lib/sync/`). Zusätzlich: Admin-Nutzerverwaltung und 2FA-Einrichtung in den Einstellungen. Offen: Videos, Erinnerungen und Einstellungen syncen; Docker-Image noch nie gebaut (kein Docker auf dem Laptop, CI baut es im PR).

- **Problem heute:** Der Ordner Dokumente\Openote liegt im Nextcloud-Client. Während Daniel arbeitet, meldet Nextcloud manchmal „fehlgeschlagen“, danach klappt es. Vermutliche Ursache, ungeprüft: Die Notizbücher sind SQLite-Dateien, die sich beim Arbeiten laufend ändern. Der Sync-Server ersetzt Nextcloud für diesen Ordner.
- **Sparsam**: kein ständiges Mitlesen. Synchronisiert wird nach einer Schreibpause, beim Start und beim Schließen, und nur geänderte Seiten (über einen Seiten-Hash). Vorhanden: `mergeMirrors` und `pageHash` in core/onote_ffi.dart (Rust).
- **Sync-Wolke** oben rechts neben Suche und Kalender, ohne eigene Leiste. Zustände: offline · lädt · alles gespeichert · Fehler.
- **Konten**: Das Admin-Konto kommt aus der `.env`, der Admin legt weitere Nutzer an. Der Admin ist ein normales Konto mit Extra-Rechten.
- **Sicherheit**: starkes Passwort, Schutz gegen Durchprobieren, 2FA (TOTP oder Passkey), nur https über die eigene Domain (Nginx Proxy Manager im Homelab). Ohne Login sieht und ändert niemand etwas.
- Der Server ist gleichzeitig das **Backup**.

## Stufe 3: Openote im Browser vom Server
**Stand 17.12.2026: Stufe 3a (nur lesen) gebaut und gemergt (PR #12).** Offen ist Stufe 3b (Bearbeiten).
- **Am Rechner** (z. B. unter Linux ohne Installation): Openote fast vollständig, inklusive Bearbeiten. Was im Browser nicht geht, wird ausgegraut, zum Beispiel Bildschirmausschnitt, MCP und lokale Dateien. Vorbild ist die Web-Demo von upstream: Flutter-Web-Build mit `*_web.dart`-Hälften und `core/capabilities.dart`. Nicht `flutter create --platforms=web` laufen lassen, das zerstört die Desktop-Registranten (Warnung von upstream).
- **Auf dem Handy** (als Web-App zum Startbildschirm hinzufügbar): vereinfachte Ansicht.
  - Navigator eingeklappt, bis man ihn aufklappt.
  - Keine Werkzeugleiste.
  - Nur Seiten lesen, PDFs herunterladen und Karteikarten lernen.
  - Offline bleibt das zuletzt Geöffnete verfügbar (braucht https).
  - iPhone-Vorbehalt: Wie lange iOS diese Daten behält, ist ungeprüft.
- Kalender online ansehen oder den Kalender ganz streichen: noch offen.

## Stufe 4: Karteikarten wie Vokora
**Beschlossen 21.12.2026 (Daniel), wird gebaut.**
- Vokora kommt 1:1 in Openote: Abläufe, Ansichten, Lernmodi und Regeln wie dort. Vorgabe sind die Vokora-Referenzen (Repo Dokumente\GitHub\Vokora, `.agents/skills/vokora/references/`: product, learning, flows, sync, import). Nur Farben, Schrift und Knöpfe kommen aus Openote; kein Logo, kein Name, kein Konto-Knopf. Der Name Vokora fällt weg.
- Knopf „Karteikarten“ im Navigator unter der Suche, immer an derselben Stelle (egal ob Abschnitte über der Seite oder daneben stehen). Er öffnet eine ganze Seite im Inhaltsbereich, der Navigator bleibt sichtbar, und zeigt direkt das aktuelle Buch.
- Leiste oben: Start, Sammlung, Suche (nur Karten), Erstellen, Einstellungen.
- Sammlung: oberste Ebene sind die Bücher, darunter nur freie Ordner und Kartensätze. Abschnitte spielen keine Rolle. Kartensätze stehen nicht in der Seitenliste.
- Karten nur Text. Keine Streaks, Fälligkeiten oder Lernhistorie (wie Vokora).
- Fällt weg: Konten, Anmeldung, Admin und Backups von Vokora (hat Openote). Import nur eigener Formate (JSON aus Chatbot-Prompt, Kartensatz-JSON, Sammlungs-ZIP). Anki, Quizlet, CSV fallen weg: KI/MCP wandelt um (Daniel, 21.12.2026). Keine Vokora-Kompatibilität (Formate, Import), nur eigene Formate (Daniel, 21.12.2026).
- Handy: dieselbe Seite in der Browser-Ansicht; dort werden Lernrunden gespeichert.
- Speicher: eigene Tabelle im Buch-Container, keine Knoten in `nodes`. Für den Sync braucht der Server eine neue Art (heute nur notebook/node/page, `rust/onote_server/src/sync.rs`).
- Reihenfolge: (1) Lernlogik, Speicher, Knopf, Sammlung, Kartensatz, Lernmodi · (2) Import/Export · (3) Flows · (4) Browser/Handy.
- Ideen für später, nicht bauen: Handschrift oder Bild auf Karten (nur Modus Karteikarten), Vokabel-Block in einer Seite.

## Stufe 5: MCP bedient Openote
**Stand 16.12.2026: größtenteils vorgezogen und gebaut** (Commit 7ffaa0e plus Feinschliff, Details in docs/features.md):
- MCP startet mit Openote, verbunden wird über die Einstellungen.
- Lesen und Bearbeiten über alle Notizbücher, mit Passcode-Schutz und gebündeltem Strg+Z.
- PDF-Import, MyHandwrite-Tinte, Formeln und Graphen.
- Notizbuch und Startseite werden in einem Aufruf angelegt.
- Einzelne Blöcke und PDF-Text mit Positionen lassen sich gezielt lesen, Bildausschnitte bleiben für Scans.
- Mitgelieferte Anleitung über `get_openote_guide`.

Messung am 16.12.2026: dasselbe Arbeitsblatt-PDF, Median aus 8 Läufen, Wegwerf-Notizbuch:
| | Alt (ganzes Seitenbild) | Alt (Bildausschnitt) | Neu |
|---|---|---|---|
| MCP-Aufrufe | 8 + Notizbuch per Hand | 8 + Notizbuch per Hand | 6 |
| Dauer in Openote | 404 ms | 345 ms | 254 ms |
| Daten ans Modell (geschätzt) | ~4 500 Tokens | ~2 600 Tokens | ~1 600 Tokens |
Die Schätzung rechnet Text mit 4 Zeichen pro Token und Bilder mit Pixel/750. Die abschließende Kontrollansicht (~900 Tokens) ist in allen drei Fällen gleich.

Noch offen:
- Lernsitzungen fortsetzbar machen: Die KI notiert auf der Lernseite kurz, was sitzt, was offen ist und was als Nächstes kommt.
- Karteikarten (Stufe 4).

Ursprüngliche Wünsche:
Vorbild ist der Aufbau bei SolidCraft und den *Craft-Apps: kleine Befehle mit Suche, gebündelte Schritte und ein Skill zum Nachschlagen.
- **Immer an**, kein An/Aus-Schalter, nur „MCP verbinden“. Der eigene MCP-Bereich oben fällt weg.
- Die KI kann **das ganze Programm bedienen**, nicht nur lesen: Seiten, Kästen, Text, Formeln, Graphen, Tabellen, Karteikarten (z. B. „füge die Vokabeln dieser Seite ein“).
- **Tokensparend**: Befehle und ein Inhaltsverzeichnis statt Screenshots.
- Sie schreibt **neben die Aufgabe** (rechts daneben), Text in **Daniels Handschrift** (MyHandwrite). Mathe kommt als Formel in den Formel-Editor, zum Erklären mit Graphen.
- **PDFs**: Ausfüllbare Lücken und Tabellen füllt sie in Handschrift, sonst schreibt sie daneben.
- **Mitgelieferter Skill** mit Überblick, Bedienung und gutem Erklären. Dafür Ideen aus Daniels Lern-Skills im Brain übernehmen (z. B. teach).
- Dauerhaft lokaler, authentifizierter Dienst. Das Verbinden sitzt in den Einstellungen. Der Kopfbereich mit Copy for Chat, An/Aus und Seitenbereich entfällt. Notizbuchdaten werden bei Bedarf gelesen.
- Zusammengehörige Bearbeitungen sollen einen gemeinsamen Strg+Z-Schritt ergeben.
- Passcodegeschützte Seiten und Seiten mit geerbtem Schutz bleiben außerhalb des MCP-Zugriffs. Das gilt auch nach lokalem Entsperren in Openote.

## Stufe 6 (zuletzt): Backup ohne Server
Für Klassenkameraden: automatisch als ZIP in einen Ordner wie OneDrive (kostenlos nur 5 GB, Daniel liegt bei fast 4 GB) oder über GitHub.

## Kalender-Umbau
Daniel gefällt der Kalender nicht ganz, das Original fand er etwas besser. Erst brainstormen. Der Zähler wird schon in Paket 1 repariert.

## Testergebnisse Handy-Browser (16.12.2026)
Testseite vom Laptop über http im WLAN.

| Funktion | Android 10, Chrome 159 | iPhone, Safari 27.2 |
|---|---|---|
| Foto mit Kamera aufnehmen und hochladen | ✔ 3,4 MB in 0,2 s | ✔ 1,9 MB in 0,2 s |
| Mehrere Bilder aus der Galerie | ✔ | ✔ |
| Live-Kamera in der Seite | ✘ (braucht https) | ✘ (braucht https) |
| Offline-Speicher / Service Worker | ✘ (braucht https) | ✘ (braucht https) |
| Automatische Kantenerkennung wie ML Kit | gibt es im Browser nicht | gibt es im Browser nicht |
