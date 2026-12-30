import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/store/repository.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('development builds never open the real notes folder', () async {
    final documents = await Directory.systemTemp.createTemp('workspace_folder');
    addTearDown(() => documents.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => documents.path);

    final dir = await Repository.resolveWorkspaceDir();

    expect(p.basename(dir.path), 'Openote Test');
    expect(Directory(p.join(documents.path, 'Openote')).existsSync(), isFalse);
  });
}
