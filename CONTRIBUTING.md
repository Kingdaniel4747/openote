# Contributing to Openote

Openote is a free, local note app for pen and touch on Windows, with macOS and
Linux builds. Bug reports, ideas, device tests, translations and focused code
changes are all welcome. English and German are both fine.

## Report a bug

Search the [issues](https://github.com/Kingdaniel4747/openote/issues) first, then
open a bug report. Include the Openote version (Settings → About), your device
and input (pen, touch, mouse) and the exact steps. Use sample notes. Never upload
private notebooks, school material, backups or passwords.

## Suggest an idea

Describe what you want to do in class or while studying before proposing a
solution. Post questions, open ideas and larger changes in
[Discussions](https://github.com/Kingdaniel4747/openote/discussions) before you
write a big pull request.

## Your first contribution

Look for issues labelled
[good first issue](https://github.com/Kingdaniel4747/openote/labels/good%20first%20issue).
Comment on the issue so nobody works on it twice.

## Set up the project

You need Flutter 3.44.8 (the version CI uses) and the tools for your system:

| System | Also needed |
|---|---|
| Windows | Visual Studio with the "Desktop development with C++" workload |
| macOS | Xcode and CocoaPods |
| Linux | [Flutter Linux toolchain](https://docs.flutter.dev/platform-integration/linux/setup) and the libraries listed in [build-linux.yml](.github/workflows/build-linux.yml) |

Rust is optional. Without Cargo the app builds with its Dart core and has no
OneNote import.

```sh
cd app
flutter pub get
flutter run
```

While the app runs, `r` reloads, `R` restarts and `q` quits. C++ and Rust changes
need a new build. Keep the plugin overrides in `app/pubspec.yaml`; do not patch
the global Pub cache.

## Check your change

| Changed | Run | In |
|---|---|---|
| App | `flutter analyze` and `flutter test test/<file>_test.dart` | `app/` |
| Rust core or sync server | `cargo test` | `rust/onote_core/` or `rust/onote_server/` |
| Workflows or release scripts | `node --test .github/scripts/*.test.mjs` | repository root |

`flutter build windows --release` creates a release build. Linux packages: run
`flutter build linux --release` in `app/`, then
`bash packaging/linux/build-packages.sh <version> app/build/linux/x64/release/bundle`
from the root (needs `dpkg-deb` and `rpmbuild`).

## Find your way

| Path | Purpose |
|---|---|
| `app/` | Desktop app and browser view |
| `rust/onote_core/` | Optional native core with the OneNote import |
| `rust/onote_server/` | Optional [sync server](rust/onote_server/README.md) |
| `packaging/` | Windows, macOS and Linux packages |
| `website/` | Project website |

[ARCHITECTURE.md](ARCHITECTURE.md) explains entry points and data flow,
[PRODUCT.md](PRODUCT.md) the intended behaviour, [LEARNINGS.md](LEARNINGS.md)
known pitfalls, for example when a Windows build fails. These notes are in German.
Colours, fonts and spacing come from `app/lib/theme/`.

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
