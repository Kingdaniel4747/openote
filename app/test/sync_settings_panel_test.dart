import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/sync/sync_api.dart';
import 'package:openote/sync/sync_service.dart';
import 'package:openote/ui/sync_settings_panel.dart';

import 'support/sqlite.dart';

class _Api implements SyncApi {
  _Api(this.url, {this.admin = false});
  final String url;
  final bool admin;
  @override
  String? token;
  @override
  Uri get base => Uri.parse(url);
  final codes = <String?>[];

  @override
  Future<void> health() async {}

  @override
  Future<({String token, String user, bool admin, bool totp})> login(String user, String password,
      {String? code}) async {
    codes.add(code);
    if (code == null) throw SyncApiException(401, 'code_required', 'Enter the code.');
    if (code != '123456') throw SyncApiException(401, 'bad_login', 'User name, password or code is wrong.');
    token = 't';
    return (token: 't', user: user, admin: admin, totp: true);
  }

  @override
  Future<Map<String, dynamic>> me() async => {'user': 'daniel', 'admin': admin, 'totp': true};

  @override
  Future<({List<RemoteItem> items, int rev, bool more})> changes(int since) async =>
      (items: <RemoteItem>[], rev: 0, more: false);

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host implements SyncHost {
  @override
  bool applySyncedPage(String notebookId, String pageId, String json) => true;
  @override
  void syncedTreeChanged(String notebookId) {}
}

void main() {
  setUpAll(() => expect(initSqliteForTests(), isTrue));

  testWidgets('sign-in asks for the two-factor code, then shows the account', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('onote_sync_ui_');
    late Repository repo;
    late SyncService sync;
    late _Api api;
    await tester.runAsync(() async {
      repo = await Repository.openAt(Directory('${tmp.path}/notes'));
      sync = SyncService(repo, _Host(),
          stateDir: Directory('${tmp.path}/state'), apiFactory: (url, _) => api = _Api(url))
        ..start();
    });
    addTearDown(() {
      sync.dispose();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SyncSettingsPanel(sync: sync)))));
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Code from your authenticator app'), findsNothing);

    await tester.enterText(find.widgetWithText(TextField, 'Server address'), 'https://notes.example.com');
    await tester.enterText(find.widgetWithText(TextField, 'User name'), 'daniel');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'a long test password');
    await tester.runAsync(() async {
      await tester.tap(find.text('Sign in'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(find.text('Code from your authenticator app'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Code from your authenticator app'), '123456');
    await tester.runAsync(() async {
      await tester.tap(find.text('Sign in'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(api.codes.last, '123456');
    expect(find.textContaining('Signed in as daniel'), findsOneWidget);
    expect(find.text('Two-factor sign-in'), findsOneWidget);
  });

  testWidgets('in the app an admin is sent to the browser to manage users', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('onote_sync_ui_');
    late Repository repo;
    late SyncService sync;
    await tester.runAsync(() async {
      repo = await Repository.openAt(Directory('${tmp.path}/notes'));
      sync = SyncService(repo, _Host(),
          stateDir: Directory('${tmp.path}/state'), apiFactory: (url, _) => _Api(url, admin: true))
        ..start();
      await sync.signIn('https://notes.example.com', 'daniel', 'a long test password', code: '123456');
    });
    addTearDown(() {
      sync.dispose();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SyncSettingsPanel(sync: sync)))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(sync.admin, isTrue);
    expect(find.textContaining('Manage users in the browser'), findsOneWidget);
    expect(find.text('Add user'), findsNothing);
  });

  test('a sign-in is remembered until signing out (the browser starts at the sign-in then)', () async {
    final tmp = Directory.systemTemp.createTempSync('onote_sync_ui_');
    final state = Directory('${tmp.path}/state');
    final repo = await Repository.openAt(Directory('${tmp.path}/notes'));
    final sync = SyncService(repo, _Host(), stateDir: state, apiFactory: (url, _) => _Api(url))..start();
    addTearDown(() {
      sync.dispose();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    expect(SyncService.hasSavedSignIn(state), isFalse);
    await sync.signIn('https://notes.example.com', 'daniel', 'a long test password', code: '123456');
    expect(SyncService.hasSavedSignIn(state), isTrue);
    await sync.signOut();
    expect(SyncService.hasSavedSignIn(state), isFalse);
  });

  test("the browser's sign-in page hands its sign-in to the app", () async {
    final tmp = Directory.systemTemp.createTempSync('onote_sync_ui_');
    final state = Directory('${tmp.path}/state');
    SyncService.saveSignIn(state, server: 'https://notes.example.com/', user: 'daniel', admin: true, token: 't');
    expect(SyncService.hasSavedSignIn(state), isTrue);
    final repo = await Repository.openAt(Directory('${tmp.path}/notes'));
    String? usedToken;
    String? usedUrl;
    final sync = SyncService(repo, _Host(), stateDir: state, apiFactory: (url, token) {
      usedUrl = url;
      usedToken = token;
      return _Api(url);
    })..start();
    addTearDown(() {
      sync.dispose();
      repo.dispose();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    expect(usedToken, 't');
    expect(usedUrl, 'https://notes.example.com');
    expect(sync.user, 'daniel');
    expect(sync.admin, isTrue);
  });
}
