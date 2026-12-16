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

## 7. Eigene große Ideen (später)
- **Eigener Sync-Ansatz**, anders als bei upstream. Der Rust-Merge (`mergeMirrors` in core/onote_ffi.dart) liegt noch bereit.
- **Eigene Lernkarten-Idee** statt des Study-Panels von upstream.
