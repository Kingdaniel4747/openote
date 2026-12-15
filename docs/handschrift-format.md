# Handschrift-Format (OIS1)

So speichert Openote Handschrift. Damit lassen sich Striche auch ohne Openote lesen.
Code: `app/lib/ink/ink_codec.dart` (Bytes), `app/lib/ink/ink_storage.dart` (Verweis im Block).
Das Beispiel unten prüft `app/test/ink_format_spec_test.dart`.

## Verweis im Block

Ein Handschrift-Block (`type: ink`) trägt in `content`:

```json
"ink": {"v": 1, "base": "sha256:…", "add": [], "gone": "", "n": 1, "o": [10, 20]}
```

- `base`: Hash des Daten-Blobs (MIME `application/x-onote-ink+binary`).
- `n`: Anzahl Striche. `o`: Ursprung `[x, y]` in Seitenpixeln, auf den sich die Koordinaten im Blob beziehen.
- `add`, `gone`: reserviert, heute leer. Beim Speichern unverändert mitnehmen.
- Ältere Seiten haben statt `ink` noch `strokes`: eine JSON-Liste von Strichen
  (`{"id", "brush": {"tool", "color", "size", "opacity"}, "x": [], "y": [], "p": [], …}`).

## Zahlen

- `u8`: ein Byte.
- `uvar`: vorzeichenlose Zahl als LEB128 (7 Bit pro Byte, oberstes Bit = es folgt noch ein Byte).
- `svar`: Zahl mit Vorzeichen, erst ZigZag (`(v << 1) ^ (v >> 63)`), dann `uvar`.

## Aufbau

**Kopf (6 Byte, nie komprimiert):** `4F 49 53 31` („OIS1“), Version `01`, Methode (`00` roh, `01` zlib).
Bei `01` ist alles danach ein zlib-Strom. Openote komprimiert nur ab 256 Byte und nur, wenn es kleiner wird.

**Rumpf, in dieser Reihenfolge:**

1. `u8` Flags für den ganzen Blob: Bit 0 Druck, Bit 1 Zeit, Bit 2 Neigung.
2. `uvar` Maßstab: Einheiten pro Seitenpixel (heute 16, also 1/16 px).
3. `uvar` Anzahl Striche.
4. `svar` ×4 Grenzen minX, minY, maxX, maxY in Maßstab-Einheiten, relativ zu `o`.
5. `uvar` Anzahl Pinsel, dann je Pinsel:
   - `u8` Werkzeug: 0 pen, 1 highlighter, 2 ballpoint, 3 shape-rectangle, 4 shape-triangle, 5 shape-circle.
   - `u8` Farbart: 1 → drei `u8` R, G, B (`#RRGGBB`); 2 → `uvar` Länge + UTF-8-Text (unbekannte Farbangabe, bleibt erhalten).
   - `uvar` Größe × 64. `u8` Deckkraft × 255.
6. `uvar` Basiszeit (Epoch-ms, kleinster Strichbeginn; 0 = unbekannt).
7. Strichtabelle, je Strich: `u8` Flags (wie oben, für diesen Strich), `uvar` Pinsel-Index,
   `uvar` Beginn minus Basiszeit, `uvar` Punktanzahl.
8. Spalten, jeweils Strich für Strich hintereinander, jeder Wert als `svar`-Differenz zum vorigen Punkt
   (der laufende Wert beginnt bei jedem Strich wieder bei 0):
   - alle x (Maßstab-Einheiten relativ zu `o`), dann alle y;
   - Druck × 255, nur Striche mit Druck-Flag;
   - Zeit in ms seit Strichbeginn, nur Striche mit Zeit-Flag;
   - Neigung x, dann Neigung y, je × 64 und so viele Werte wie Punkte, nur Striche mit Neigungs-Flag.

Punkt zurückrechnen: `x = o.x + summe / Maßstab`, ebenso y.

## Beispiel

Ein Stift-Strich, Farbe `#211F1B`, Größe 2, Punkte (10|20), (12|21), (15|23), Druck 0,2 / 0,4 / 1,0, Ursprung `o = [10, 20]`:

```
4F 49 53 31 01 00   Kopf: OIS1, Version 1, roh
01                  Flags: Druck
10                  Maßstab 16
01                  1 Strich
00 00 A0 01 60      Grenzen 0, 0, 80, 48
01                  1 Pinsel
00 01 21 1F 1B      pen, Farbe #211F1B
80 01 FF            Größe 2 (128), Deckkraft 1 (255)
00                  Basiszeit 0
01 00 00 03         Strich: Druck, Pinsel 0, Beginn 0, 3 Punkte
00 40 60            x: 0, +32, +48  → 10, 12, 15
00 20 40            y: 0, +16, +32  → 20, 21, 23
66 66 B2 02         Druck: 51, +51, +153 → 0,2 / 0,4 / 1,0
```
