# Ideen & Wünsche (Backlog)

Stand: 16.12.2026. Hier ist alles nur **notiert, noch nicht gebaut**. Vor dem Bauen mit Daniel brainstormen und sein Go abwarten.
Erledigtes wandert nach docs/features.md und wird hier gelöscht.

## 1. Aufräumen (klein, klar)
- **Wortzahl komplett entfernen**: Anzeige im Tab „Seite“ und die Funktion (ui/page_word_count.dart). Daniel braucht sie nicht.
- **Knopf „Seitenübersicht“ entfernen** (rechts neben der Wortzahl, mit Gliederung, Tags und Links). Daniel nutzt weder Tags noch Gliederung, und Links muss er nicht rechts sehen. Gilt nur für das Panel, das Tag-Menü im Start-Tab bleibt.
- **„Zuletzt“ im Navigator entfernen**, samt Funktion. Unten bleibt nur der Papierkorb.

## 2. Navigator
- **Eingeklappter Navigator**: Die Seiten-Kacheln sind zu groß. Sie sollen quadratisch und so hoch sein wie eine Seitenzeile im offenen Navigator (z. B. „Untitled Page“), mit demselben Symbol.
- **„+ Neue Seite“** steht direkt unter der letzten Seite statt ganz unten. Bei den Abschnitten oben ist das schon so.

## 3. Kastenrahmen (Text, Bild, PDF, Tabelle)
- **Eckgriff unten rechts** sitzt außen auf der Ecke. Kein Stück Ecke darf nach innen in den Kasten ragen.
- **Ovale Griffe** an den Seiten genau mittig auf der Rahmenlinie, deckend statt durchsichtig. Gerade sitzen sie leicht daneben.
- **Drehknopf in der Leiste weg.** Der Eckgriff unten rechts skaliert *und* dreht. Er muss klar erkennbar sein und darf nicht hakeln. Im Brainstorm klären: Woran merkt man, ob man skaliert oder dreht? Zum Beispiel dreht ein Ziehen knapp außerhalb der Ecke, und der Zeiger wechselt dabei.

## 4. Schreibmodus-Leiste
- **Breiter, sodass alles sichtbar ist**, auch die Stiftdicke ganz rechts. Dafür reicht der Platz gerade nicht.
- Aufbau wie im normalen Modus: **Beschriftung unten unter dem Symbol**, etwas kleiner.
- **Leiste links (senkrecht)**: Die Schrift ist unlesbar und alles ist zusammengequetscht. Das muss sauber angeordnet werden.

## 5. Kalender
- **Ursache der dauerhaften „1“** (geprüft 16.12.2026): Der Zähler am Kalenderknopf (`_PlannerButton` in ui/command_bar.dart) zählt *jede* offene Aufgabe, jedes Prüfungsdatum und jede Erinnerung, egal wie weit in der Zukunft oder wie alt. Ein einziger solcher Eintrag zeigt also immer „1“. Upstream zählt nur, was heute fällig oder überfällig ist (oder wartende Erinnerungen), und hat ab 10 die Anzeige „9+“.
- Daniel will den Kalender **überarbeiten**, weil er ihm nicht ganz gefällt. Upstream fand er etwas besser. Erst brainstormen.

## 6. MCP: Die KI bedient Openote (großes Projekt, nächster Chat)
Vorbild ist der Aufbau bei SolidCraft und den anderen *Craft-Apps: kleine Befehle mit Suche danach, gebündelte Schritte und ein Skill zum Nachschlagen.
- **Immer an**, kein An/Aus-Schalter. Es gibt nur noch „MCP verbinden“, der eigene MCP-Bereich oben fällt weg.
- Die KI kann **das ganze Programm bedienen**, nicht nur lesen: Seiten, Kästen, Text, Formeln, Graphen, Tabellen.
- **Schnell und tokensparend**: Befehle statt Screenshots. Ein Inhaltsverzeichnis zeigt ihr, wo was liegt.
- Sie schreibt **neben die Aufgabe**, meistens rechts daneben.
- **Text in Daniels Handschrift** (MyHandwrite). Mathe kommt als **Formel in den Formel-Editor**, zum Erklären mit **Graphen**.
- **PDFs**: Ausfüllbare Lücken und Tabellen füllt sie in Daniels Handschrift (Zahlen, Buchstaben). Wenn eine PDF nicht ausfüllbar ist, schreibt sie daneben.
- **Mitgelieferter Skill**: Beim Verbinden bekommt die KI einen Skill mit Überblick, Bedienung und Tipps zum guten Erklären. Dafür Ideen aus Daniels Lern-Skills im Brain übernehmen (z. B. teach), damit es auch Nutzern ohne eigene Skills hilft.
- Offen fürs Brainstorming: Soll die KI Änderungen erst bestätigen lassen? Wie macht man ihre Schritte mit Strg+Z rückgängig? Was gilt für geschützte Seiten (heute: kein MCP-Zugriff)?

## 7. Großes Ziel: Sync + Lernen unterwegs (Vokora wird Teil von Openote)
Daniels Idee vom 16.12.2026, nur notiert. Erst brainstormen.

**Problem heute:** Der Ordner Dokumente\Openote liegt im Nextcloud-Desktop-Client. Während Daniel arbeitet, meldet Nextcloud manchmal „fehlgeschlagen“. Sobald er aufhört, klappt alles. Vermutliche Ursache, noch nicht geprüft: Die Notizbücher sind SQLite-Dateien, die sich beim Arbeiten laufend ändern.

**Workflow, den Daniel will:**
- Auf dem Laptop lokal und offline arbeiten: Notizen anlegen, Karteikarten bauen.
- Auf dem Handy unterwegs Karteikarten lernen, Seiten nur lesen und durchklicken, PDFs herunterladen (z. B. für ChatGPT), Kalender ansehen.
- Sync läuft im Hintergrund.

**Bausteine:**
- **Sync** zwischen Laptop, Server und Handy. Am liebsten über Nextcloud; wenn das nicht sauber geht, ein eigener Server.
- **Vokora geht in Openote auf.** Der Name Vokora fällt weg. Was bleibt: Konten und Sync im Hintergrund und Vokabeln lernen.
- **Karteikarten in Openote**, aber nicht als eingefügter Block. Sie öffnen sich als Fenster rechts, als Pop-up oder als eigene Lernseite, so wie Daniel es von seiner Vokora-Webseite kennt.
- **Handy**: Lesen, Karteikarten lernen, Scannen und Importieren. Entweder im Browser oder in der vorhandenen Android-Scanner-App.
- **Online nur lesen**: Seiten durchklicken, PDFs herunterladen. Bearbeitet wird nur am Rechner.
- **Kalender** auch online sehen, oder den Kalender ganz streichen (offen).
- **Server**: Daniels Homelab (Nextcloud vorhanden, Docker, eigene Domain). Möglich ist ein eigener Docker-Container mit Sync, Web-Leser und Lernen. Upstream hat eine Web-Demo, die als Vorlage dienen kann.
- **MCP schreibt auch** (siehe Punkt 6).

**Ergänzt am 16.12.2026 (Brainstorm):**
- **Server privat und sicher**: Login mit starkem Passwort, Schutz gegen Durchprobieren und am besten 2FA (TOTP oder Passkey). Nur HTTPS über die eigene Domain. Ohne Login sieht und ändert niemand etwas.
- **Effizienter Sync**: Kein ständiges Mitlesen. Synchronisiert wird nach einer Pause beim Schreiben, beim Start und beim Schließen, und nur die geänderten Seiten (über einen Seiten-Hash).
- **Sync-Wolke** oben rechts bei Suche und Kalender, ohne eigene Statusleiste. Zustände: offline · lädt · alles gespeichert · Fehler.
- **Handy als Web-App (PWA)** statt eigener App: Sie kommt vom Server und lässt sich auf Android und iPhone zum Startbildschirm hinzufügen. Offline zeigt sie das zuletzt Geladene und lernt weiter, online gleicht sie ab. Auf dem iPhone noch zu prüfen: wie lange iOS gespeicherte Daten behält und ob die Kamera in der Web-App geht.
- Ohne Server gibt es keinen Handy-Teil, egal ob mit Web-App oder eigener App. Der Android-Scanner mit seiner WLAN-Kopplung bleibt davon unberührt.

**Handy-Test vom 16.12.2026** (Android 10, Chrome 159; Testseite vom Laptop über http im WLAN):
| Funktion | http im WLAN (Laptop) | https (eigener Server) |
|---|---|---|
| Foto mit der Kamera-App aufnehmen und hochladen | ✔ getestet (3,4 MB in 0,2 s) | ✔ erwartet |
| Bilder/PDFs aus der Galerie hochladen | ✔ getestet | ✔ erwartet |
| Live-Kamera in der Seite | ✘ getestet, gesperrt | ✔ erwartet |
| Offline-Speicher / echtes Installieren | ✘ getestet, gesperrt | ✔ erwartet |
| Automatische Kantenerkennung wie ML Kit | ✘ gibt es im Browser nicht | ✘, Ersatz nötig |
iPhone (Safari 27.2, am 16.12.2026 getestet) verhält sich über http genauso: Kamera-Foto ✔ (1,9 MB in 0,2 s), Galerie mit mehreren Bildern ✔, Live-Kamera ✘, Service Worker ✘.
Folge: Im WLAN kann eine Webseite auf Android und iPhone den Scanner beim Fotografieren und Hochladen ersetzen, aber nichts offline anbieten. Offline-Lernen geht nur über den eigenen Server mit https.

**Entschieden (Daniel, 16.12.2026): Ohne Server braucht man keine Handy-App.** Die Scanner-App wird durch eine Webseite ersetzt, die Openote auf dem Laptop selbst ausliefert.
- Ablauf: In Openote „Scannen“ öffnen. Openote zeigt einen QR-Code mit der aktuellen Adresse (`http://<IP>:27198/?t=<Token>`). Man scannt ihn mit der normalen Handy-Kamera, die Seite öffnet sich in Safari oder Chrome, man fotografiert oder wählt Bilder aus, und sie landen in Openote. Es wird nichts installiert und kein Lesezeichen gebraucht.
- Die IP-Adresse wechselt je nach Netz, deshalb gibt es **jedes Mal einen frischen QR-Code**. Ein gespeichertes Lesezeichen würde ins Leere führen.
- Fast alles ist schon da: `api/scanner_receiver.dart` (lauscht im WLAN, zufälliger Token im QR-Code, Größenlimit, läuft nur bei offenem Dialog, gibt keine Notizbuchdaten heraus). Neu wäre nur, dass er eine HTML-Seite ausliefert und der QR-Code einen http-Link enthält.
- Grenzen: Schul- und öffentliche WLANs blockieren oft Verbindungen zwischen Geräten. Ausweg: Der Laptop geht in den Hotspot des Handys. Die Windows-Firewall fragt beim ersten Mal nach. Die Kantenerkennung von ML Kit entfällt, den Zuschnitt macht Openote am Laptop.

**Widerspricht einer alten Entscheidung:** „Kein Benutzerkonto, kein Cloudserver“ (docs/entscheidungen.md). Das muss neu entschieden werden. Vorschlag: Der Server ist freiwillig und selbst gehostet, Openote läuft ohne ihn voll offline weiter.

**Vorhanden:** Rust-Merge für Seiten (`mergeMirrors`, `pageHash` in core/onote_ffi.dart), Android-Scanner mit Kopplung, Vokora (React + Docker, Repo Dokumente\GitHub\Vokora).

## Schlachtplan (Daniel, 16.12.2026)
Ziel: ein Lernsystem ohne Handy-App. Am Rechner notieren, unterwegs lernen und lesen, die KI füllt Vokabeln per MCP ein.

**Stufe 1: Scanner-Webseite statt Android-App (für alle, ohne Server)**
- QR-Code in Openote führt zur Webseite (siehe oben). Dort: Kamera-Foto oder Galerie, mehrere Seiten, **Zuschneiden direkt auf dem Handy** (vier Ecken ziehen, entzerren), dann senden.
- Danach die **Android-App komplett löschen**: Ordner `scanner/`, APK-Job im Release-Workflow, Doku, AGENTS-Regel „Scanner bleibt im Repo“, Entscheidung „Android nur Scanner“.
- Desktop-App läuft auf Windows, macOS und Linux.

**Stufe 2: Sync-Server für Homelabber (Docker)**
- Ersetzt Nextcloud für den Openote-Ordner. Nur geänderte Seiten, kein Dauer-Mitlesen. Sync-Wolke oben rechts.
- Konten: Admin über `.env`, der Admin legt weitere Nutzer an (Admin = normales Konto mit Extra-Rechten). Starkes Passwort, Schutz gegen Durchprobieren, 2FA, nur https.
- Der Server speichert alles und ist damit gleichzeitig das Backup.

**Stufe 3: Openote im Browser vom Server**
- Am Rechner (z. B. unter Linux ohne Installation): Openote fast vollständig, inklusive Bearbeiten. Ausgeblendet wird, was im Browser nicht geht (Bildschirmausschnitt, MCP, lokale Dateien öffnen, …). Vorbild ist die Web-Demo von upstream: Flutter-Web-Build mit `*_web.dart`-Hälften und `core/capabilities.dart`, die Nicht-Funktionierendes ausgraut.
- Auf dem Handy: vereinfachte Ansicht, Navigator eingeklappt, keine Werkzeugleiste, nur lesen und **Karteikarten lernen**, offline für zuletzt Geöffnetes.

**Stufe 4: Karteikarten wie Vokora** in Openote: eigenes Fenster bzw. eigene Lernseite. Lernstand wird synchronisiert.

**Stufe 5: MCP schreibt** (Punkt 6), z. B. „füge die Vokabeln dieser Seite als Karteikarten ein“.

**Stufe 6 (zuletzt): einfaches Backup für Leute ohne Server**, z. B. automatisch als ZIP in einen Ordner wie OneDrive (kostenlos nur 5 GB, Daniel liegt bei fast 4 GB) oder über GitHub.

## 8. Eigene Ideen (später)
- Eigene Lernkarten-Idee statt des Study-Panels von upstream (siehe Punkt 7).
