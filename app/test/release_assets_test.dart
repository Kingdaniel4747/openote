import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  final root = Directory.current.parent;
  Map workflow(String name) =>
      loadYaml(File('${root.path}/.github/workflows/$name').readAsStringSync())
          as Map;

  test('a manual main release builds every platform with one version', () {
    final release = workflow('release.yml');
    final triggers = release['on'] as Map;
    final jobs = release['jobs'] as Map;

    // Pushes no longer publish: only a manual "Main release" does.
    expect(triggers.keys, ['workflow_dispatch']);
    expect(
        jobs.keys,
        unorderedEquals(
            ['version', 'windows', 'macos', 'linux', 'publish', 'server']));
    for (final platform in ['windows', 'macos', 'linux']) {
      expect(jobs[platform]['needs'], 'version');
      expect(jobs[platform]['uses'], './.github/workflows/build-$platform.yml');
      expect(jobs[platform]['with']['version'],
          r'${{ needs.version.outputs.value }}');
    }
    expect(jobs['publish']['needs'],
        unorderedEquals(['version', 'windows', 'macos', 'linux']));
    // The server image of the same version follows the published release.
    expect(jobs['server']['needs'], unorderedEquals(['version', 'publish']));
    expect(jobs['server']['uses'], './.github/workflows/server.yml');
    expect(jobs['server']['with']['publish'], true);
    expect(jobs['server']['with']['version'],
        r'${{ needs.version.outputs.value }}');
    expect(jobs['server']['permissions']['packages'], 'write');
    final server = workflow('server.yml');
    expect((server['on'] as Map).keys, contains('workflow_call'));
    expect(server['jobs']['server']['steps'].toString(),
        contains('openote-server:{0}'));
    expect(release['permissions']['contents'], 'write');
    expect(release['concurrency']['group'], 'openote-release');
    expect(release['concurrency']['cancel-in-progress'], false);
  });

  test('the Windows package has the injected app version and native core', () {
    final windows = workflow('build-windows.yml');
    expect((windows['on'] as Map).keys,
        unorderedEquals(['workflow_dispatch', 'workflow_call']));
    final steps = windows['jobs']['windows']['steps'] as List;
    expect(windows['jobs']['windows']['runs-on'], 'windows-latest');
    final build =
        steps.singleWhere((s) => s['name'] == 'Build the Windows app');
    expect(build['run'], contains('--build-name='));
    expect(build['run'], contains('--dart-define=OPENOTE_VERSION='));
    expect(build['run'], contains('OPENOTE_REPOSITORY=Kingdaniel4747/openote'));

    final packer = File('${root.path}/packaging/windows/build-installer.ps1')
        .readAsStringSync();
    expect(packer, contains("'onote_core.dll'"));
    expect(packer, contains(r'Remove-Item -LiteralPath $taskStage'));
  });

  test('the public release verifies and attaches every desktop package', () {
    final steps = workflow('release.yml')['jobs']['publish']['steps'] as List;
    final verify = steps.singleWhere((s) => s['name'] == 'Verify packages');
    for (final suffix in [
      'windows-x64-setup.exe',
      'macos-universal.dmg',
      'linux-amd64.deb',
      'linux-x86_64.rpm',
    ]) {
      expect(verify['run'], contains(suffix));
    }
    expect(verify['run'], isNot(contains('.apk')));
    final publish =
        steps.singleWhere((s) => s['name'] == 'Publish the release');
    final files = (publish['with']['files'] as String).trim().split('\n');
    expect(files, hasLength(4));
    expect(files, everyElement(isNot(endsWith('.apk'))));
    expect(publish['with']['draft'], false);
    expect(publish['with']['target_commitish'], r'${{ github.sha }}');
    expect(publish['with']['body_path'], 'release-body.md');
    expect(publish['with']['generate_release_notes'], true);
    final notes =
        steps.singleWhere((s) => s['name'] == 'Prepare readable release notes');
    expect(
        notes['env']['RELEASE_NOTES_OVERRIDE'], r'${{ inputs.release_notes }}');
    expect(notes['run'], contains('writeReleaseNotes'));
    expect(notes['run'], isNot(contains(r'${{ inputs.release_notes }}')));
  });

  test('the website deploys independently with Pages permissions', () {
    final pages = workflow('pages.yml');
    // Started by hand ("Publish website"), independent of app releases.
    expect((pages['on'] as Map).keys, ['workflow_dispatch']);
    final deploy = pages['jobs']['deploy'];
    expect(deploy['needs'], isNull);
    expect(deploy['permissions']['pages'], 'write');
    expect(deploy['permissions']['id-token'], 'write');
    expect(deploy['environment']['name'], 'github-pages');
    final upload = (deploy['steps'] as List).singleWhere((s) =>
        (s['uses'] as String? ?? '')
            .startsWith('actions/upload-pages-artifact@'));
    expect(upload['with']['path'], 'website');
  });

  test('Windows writing services use standard C++20 coroutines', () {
    final runner = File('windows/runner/CMakeLists.txt').readAsStringSync();
    expect(
        runner,
        contains(
            r'target_compile_features(${BINARY_NAME} PRIVATE cxx_std_20)'));
    expect(runner, isNot(contains('/await')));
    expect(
        runner,
        isNot(
            contains('_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS')));
    final writing =
        File('windows/runner/writing_services.cpp').readAsStringSync();
    final standardHeader = writing.indexOf('#include <coroutine>');
    expect(standardHeader, greaterThanOrEqualTo(0));
    expect(standardHeader, lessThan(writing.indexOf('#include <winrt/')));
  });

  test('Windows, Linux and macOS desktop targets are present', () {
    expect(File('windows/CMakeLists.txt').existsSync(), true);
    expect(File('linux/CMakeLists.txt').existsSync(), true);
    expect(Directory('macos/Runner').existsSync(), true);
    final metadata = loadYaml(File('.metadata').readAsStringSync());
    final platforms =
        (metadata['migration']['platforms'] as List).map((p) => p['platform']);
    expect(platforms, unorderedEquals(['root', 'windows', 'linux']));
  });
}
