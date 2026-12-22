# Release, Pakete und Website

Alles startet von Hand über GitHub → Actions → **Run workflow**. Nur `server.yml` läuft zusätzlich bei Push auf `master` und bei PRs, wenn Server, `app/lib`, `app/web` oder `app/pubspec.*` betroffen sind; dabei wird nichts veröffentlicht.

| Workflow | Datei | Ergebnis |
|---|---|---|
| **Main release** | `release.yml` | baut alle Plattformen und das Server-Image, veröffentlicht den GitHub-Release |
| Build Windows / macOS / Linux package | `build-*.yml` | Testpaket unter Artifacts (7 Tage), kein Release. Testversion X.Y.Z eingeben |
| Sync server | `server.yml` | testet Server und Browser-Ansicht; veröffentlicht das Image nur mit Haken bei „Publish“ |
| Publish website | `pages.yml` | veröffentlicht `website/` auf GitHub Pages |

## Release machen (nur auf Daniels Auftrag)
1. Text zwischen den Markierungen in TASKS.md, Abschnitt „Nächstes Release“, durch die Änderungen aus Nutzersicht ersetzen. Muss auf `master` sein.
2. **Main release** starten. Version leer lassen: Es wird die nächste Patch-Version aus Tags und `app/pubspec.yaml`. Eine eigene Version darf noch nicht als Tag existieren. Optionale Notizen im Formular ersetzen den TASKS-Text.
3. Fertig, wenn alle Jobs grün sind und der Release vier Dateien hat: Windows-Setup, macOS-DMG, Linux-DEB und -RPM. Schlägt eine Plattform fehl, wird kein GitHub-Release veröffentlicht.
4. Neue Version in STATUS.md eintragen.

`release-notes.mjs` baut den Release-Text aus dem TASKS-Abschnitt und den Commits seit dem letzten Tag. Ist der Abschnitt unverändert, erscheint ein Wartungshinweis. Die App zeigt denselben Text beim Update. Starte nicht mehrere Releases kurz hintereinander: GitHub kann einen wartenden Lauf ersetzen.

## Pakete
- **Windows:** x64-Setup mit Inno Setup (`packaging/windows/`).
- **macOS:** `packaging/macos/build-dmg.sh` legt die Rust-dylib neben das Executable, prüft beide Architekturen und die Ad-hoc-Signatur und erzeugt die Universal-DMG (ab macOS 12). Keine Developer-ID, keine Notarisierung, keine App Sandbox (Dateizugriff, MCP und Scan-Empfang brauchen das).
- **Linux:** Build in `debian:12` (glibc ab 2.36, x86_64). `packaging/linux/verify-bundle.sh` prüft fehlende Bibliotheken und `libmpv.so.2`, `build-packages.sh` erzeugt DEB und RPM mit Menüeintrag, Icon und Dateizuordnung.
- **Server-Image:** `ghcr.io/kingdaniel4747/openote-server`, je Release `:X.Y.Z` und `:latest`.

Skripte testen: `node --test .github/scripts/*.test.mjs` im Hauptordner.

## Website
Reines HTML, CSS und JS in `website/`, Englisch, ohne Build, Analytics oder externe Schriften. `/en/` leitet auf die Wurzel um. `downloads.js` setzt direkte Downloadlinks; ohne JavaScript oder GitHub-API führen sie zur Release-Seite. In GitHub muss unter Settings → Pages „GitHub Actions“ gewählt sein.

**Screenshots** in `website/assets/screenshots/` kommen aus der echten Oberfläche mit Wegwerf-Beispieldaten. In `app/` mit gesetztem `FLUTTER_ROOT`:

```powershell
$env:OPENOTE_PUBLICATION_SHOTS = '1'; flutter test test/publication_screenshots_test.dart --update-goldens
```

Die PNGs vor dem Commit ansehen: keine persönlichen Bücher, keine aktiven QR-Codes.
