# Design – Openote
Stil-Dateien: `app/lib/theme/tokens.dart` (Maße, Schrift, Bewegung) und `app/lib/theme/onote_theme.dart` (Farben, Material-Theme). Vorbild: `website/assets/screenshots/`. Datei und Code immer zusammen ändern. Gilt für alle Plattformen.

## Idee
Ein ruhiges, dichtes Schreibwerkzeug wie warmes Papier mit violetter Tinte. Die Seite ist der Held, alles darum herum tritt zurück. Openote ist ein Desktop-Programm für Stift, Touch und Maus und darf nie wie eine Handy-App wirken.

## Farben
Flächen immer nach Rolle: `context.surfaces.<rolle>`, nie selbst nach hell oder dunkel unterscheiden.

| Rolle | Hell | Dunkel | Wofür |
|---|---|---|---|
| `canvas` | #F8F7F4 | #17161C | nur die Seite selbst („Midnight“: Schwarz) |
| `chrome` | #F3F2EE | #1E1D24 | Leisten, Seitenpanel |
| `chrome2` | #ECEAE5 | #26252E | Vertiefungen: Abschnittsspalte, Eingaben |
| `raised` | #F8F7F4 | #26252E | Menüs, Dialoge, immer mit Schatten |
| `border` | #E2E0D9 | #33313C | jede feine Linie |
| `textPrimary` | #403D38 | #E6E3EC | Text |
| `textSecondary` | #6E6B63 | #B8B4C2 | Hinweise, Nebendaten |
| **Akzent** (`primary`) | #5B5BE6 | #7B7FEE | Auswahl, Fokus, aktives Werkzeug, eine Hauptaktion |

- Der Akzent zeigt einen **Zustand**. Normale Knöpfe in Leisten bleiben in Textfarbe.
- `textDisabled` nur für Gesperrtes und Zierde, nie für lesbaren Text.
- Rot `danger` und Grün `success` nur mit dieser Bedeutung. Stiftfarben kommen aus `OnoteColors.drawingColors`.
- Farbflächen gehören zum Inhalt des Nutzers: Bücher, Abschnitte, Karten.

## Schrift
**Inter** für die Oberfläche, JetBrains Mono für Pfade und Code. Nur ganze Pixel, nur diese Stile (`OnoteType`). Der Seiteninhalt hat eine eigene Größe.

| Stil | Größe / Gewicht | Wofür |
|---|---|---|
| `display` | 22 / Bold | eine Zahl, die selbst die Aussage ist, selten |
| `headline` | 18 / SemiBold | leerer Zustand, erster Schritt |
| `title` | 15 / SemiBold | Dialog, Blatt |
| `ui`, `uiStrong` | 13 / normal, SemiBold | Standard: Zeilen, Menüs, Knöpfe |
| `small` | 12 | Untertitel, Hilfezeile |
| `caption` | 11 | Statusleiste, Abzeichen, kleinste Größe |
| `overline` | 11 / Bold | Panel- und Gruppentitel, einziger Stil in Großbuchstaben |

## Form und Abstand
- **Rundung** (`OnoteRadius`): Eingabe 4, Knopf und Zeile 6, Menü und Karte 8, Dialog 12. Ganz rund nur Abzeichen und Profilbilder.
- **Abstand** (`OnoteSpace`): 2, 4, 6, 8, 12, 16, 20, 24, 32. Fertige Innenabstände: `control`, `panel`, `row`, `settingsRow`.
- **Größen** (`OnoteSize`): Menüzeile 36, Knopf 32, in dichten Leisten 28, in Einstellungen und Karteikarten 44, Panel 320 breit. Tippfläche mindestens 32, für Touch 44.
- **Icons** (`OnoteIcon`): 16 in Zeilen, 18 in Leisten, 20 allein stehend, 32 im leeren Zustand. Material, bevorzugt `_outlined`.
- **Zustände** (`OnoteAlpha`): Überfahren 5 %, gewählt 10 %, Ziehen 18 %, gesperrt 38 %.

## Bausteine
Erst hier suchen, dann bauen (alle in `app/lib/ui/`).

| Baustein | Wann |
|---|---|
| `showOnoteDialog` | jeder Dialog; in Einstellungen und Karteikarten `showRoomyDialog` |
| `SidePanel`, `PanelHeader` | jedes Panel rechts |
| `CommandButton` | beschrifteter Befehl in der oberen Leiste |
| `CompactingToolbar` | Leiste, die bei wenig Platz in „More“ einklappt |
| `ObjectRow` | Zusatzzeile, nur wenn ein Objekt sechs oder mehr eigene Befehle braucht |
| `SettingsGroup`, `SettingsLabel` | Einstellungen |
| `RoomyButtons`, `OnoteSwitch` | große Knöpfe, Schalter |
| `showToast` | kurze Meldung |
| `OnoteInput.bare` | Textfeld, das Seiteninhalt ist |

## Bewegung
`OnoteMotion`: 100 ms Rückmeldung, 180 ms Panel und Menü, 260 ms Seitenwechsel, Kurve `OnoteMotion.curve`. Dialoge blenden in 150 ms ein. Kein Material-Wellen-Effekt.

## Immer / Nie
- **Immer:** Werte aus den Stil-Dateien; neue Material-Bausteine zuerst im Theme gestalten; hell und dunkel ansehen; Platz für die Seite lassen.
- **Nie:** pillenförmige Knöpfe, Handy-Dialoge, volle Farbflächen in Leisten, eigene Ränder an Panels, neue Einzelwerte. Alte Stellen mit eigenen Werten nur beim Anfassen angleichen.
