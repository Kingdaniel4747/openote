# Contributing to Openote

Openote is a free, local note app for pen and touch on Windows, with an Android
companion scanner. Bug reports, ideas, device tests, translations and focused
code changes are all welcome. English and German are both fine.

## Report a bug

Search the [issues](https://github.com/Kingdaniel4747/openote/issues) first, then
open a bug report. Include the Openote version (Settings → About), your device
and input (pen, touch, mouse) and the exact steps. Use sample notes. Never upload
private notebooks, school material, backups or passwords.

## Suggest an idea

Describe what you want to do in class or while studying before proposing a
solution. Questions and open ideas go to
[Discussions](https://github.com/Kingdaniel4747/openote/discussions). Talk about
larger changes there before writing a big pull request.

## Your first contribution

Look for issues labelled
[good first issue](https://github.com/Kingdaniel4747/openote/labels/good%20first%20issue).
Comment on the issue so nobody works on it twice.

## Set up the project

You need Flutter 3.44.8 (the version CI uses) and, on Windows, Visual Studio with
the "Desktop development with C++" workload. Rust is optional; without it the
OneNote import is disabled.

```sh
cd app        # Windows/macOS/Linux app; use scanner/ for the Android companion
flutter pub get
flutter run
flutter analyze
flutter test
```

Start with [ARCHITECTURE.md](ARCHITECTURE.md) for entry points and data flow, and
[LEARNINGS.md](LEARNINGS.md) when a Windows build fails. Interface changes follow
[DESIGN.md](DESIGN.md): colours, fonts and spacing come from `app/lib/theme/`.

## Rules for changes

- Keep changes small and focused. One topic per pull request.
- Existing notebooks, unknown blocks, backups and QR transfer must keep working.
- Add or update a test for the behaviour you change. Never delete or weaken a
  test to make it pass.
- `flutter analyze` must report no problems.
- No keys, keystores, personal notes or local test data in Git.

## Pull requests

Explain the visible change, why it helps and what you tested (device and input).
Add screenshots for interface changes. Sign off your commits with
`git commit -s` (Developer Certificate of Origin). Contributions are licensed
under the license of the component you change, see [Licenses](README.md#licenses).
