import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/browser_files.dart';
import '../l10n/app_strings.dart';
import '../sync/sync_api.dart';
import '../sync/sync_service.dart';
import '../theme/tokens.dart';
import 'roomy_buttons.dart';
import 'settings_group.dart';

/// Settings → Sync server: sign in, status, two-factor sign-in, users (admin).
class SyncSettingsPanel extends StatefulWidget {
  const SyncSettingsPanel(
      {super.key, required this.sync, this.compact = false});
  final SyncService sync;

  /// Only the sign-in form and, once signed in, the status line (the
  /// browser view's first screen).
  final bool compact;

  @override
  State<SyncSettingsPanel> createState() => _SyncSettingsPanelState();
}

class _SyncSettingsPanelState extends State<SyncSettingsPanel> {
  SyncService get sync => widget.sync;

  final _url = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _needsCode = false;
  bool _busy = false;
  String? _error;

  // Two-factor setup.
  bool? _totpOn;
  ({String secret, String uri})? _totpSetup;
  final _totpCode = TextEditingController();
  final _totpPassword = TextEditingController();

  // Admin.
  List<ServerUser>? _users;
  final _newUser = TextEditingController();
  final _newPassword = TextEditingController();

  @override
  void initState() {
    super.initState();
    // The browser view always talks to the server it was loaded from.
    _url.text = sync.serverUrl ?? (kIsWeb ? Uri.base.origin : 'https://');
    _user.text = sync.user ?? '';
    if (sync.signedIn && !widget.compact) _loadAccount();
  }

  @override
  void dispose() {
    for (final c in [
      _url,
      _user,
      _password,
      _code,
      _totpCode,
      _totpPassword,
      _newUser,
      _newPassword
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on SyncApiException catch (e) {
      if (e.code == 'code_required') _needsCode = true;
      _error = e.code == 'code_required' ? null : e.message;
    } catch (e) {
      _error =
          'Could not reach the server. Check the address and your connection.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadAccount() => _run(() async {
        final me = await sync.api!.me();
        _totpOn = me['totp'] == true;
        if (sync.admin && kIsWeb) _users = await sync.api!.users();
      });

  Future<void> _signIn() => _run(() async {
        await sync.signIn(_url.text, _user.text.trim(), _password.text,
            code: _needsCode ? _code.text : null);
        _password.clear();
        _code.clear();
        _needsCode = false;
        if (!widget.compact) await _loadAccount();
      });

  Widget _field(TextEditingController c, String label,
          {bool obscure = false,
          String? hint,
          TextInputType? keyboard,
          VoidCallback? onSubmit}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: OnoteSpace.x6),
        child: TextField(
          controller: c,
          obscureText: obscure,
          keyboardType: keyboard,
          autocorrect: false,
          enableSuggestions: false,
          decoration:
              InputDecoration(labelText: tr(context, label), hintText: hint),
          onSubmitted: onSubmit == null ? null : (_) => onSubmit(),
        ),
      );

  /// A titled card; [rows] are separated by hairlines.
  Widget _card(String? title, List<Widget> rows) =>
      SettingsGroup(title: title, children: [
        for (final r in rows)
          Padding(padding: OnoteSpace.settingsRow, child: r),
      ]);

  Widget _help(String text) => AppText(text,
      style: OnoteType.small.copyWith(color: context.surfaces.textSecondary));

  Widget _problem(String text) => Text(tr(context, text),
      style:
          OnoteType.small.copyWith(color: Theme.of(context).colorScheme.error));

  String _statusText(BuildContext context) => switch (sync.status) {
        SyncStatus.off => tr(context, 'Not signed in.'),
        SyncStatus.syncing => sync.uploading == null
            ? tr(context, 'Syncing…')
            : '${tr(context, 'Uploading files')} ${sync.uploading!.done}/${sync.uploading!.total}',
        SyncStatus.offline => tr(context,
            'Offline. Changes are synced when the server is reachable again.'),
        SyncStatus.error => sync.message ?? tr(context, 'Sync failed.'),
        SyncStatus.idle => sync.lastSync == null
            ? tr(context, 'Signed in.')
            : '${tr(context, 'Everything synced')} · ${TimeOfDay.fromDateTime(sync.lastSync!).format(context)}',
      };

  @override
  Widget build(BuildContext context) => RoomyButtons(
        child: ListenableBuilder(
          listenable: sync,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: !sync.signedIn
                ? _signInForm(context)
                : widget.compact
                    ? [AppText(_statusText(context))]
                    : _signedIn(context),
          ),
        ),
      );

  List<Widget> _signInForm(BuildContext context) => [
        _card(null, [
          if (!kIsWeb)
            _help(
                'Optional: keep your notebooks on your own Openote server. It replaces a file-sync folder and backs everything up. Openote works fully without it.'),
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (sync.status == SyncStatus.error && sync.message != null)
              Padding(
                  padding: const EdgeInsets.only(bottom: OnoteSpace.x6),
                  child: _problem(sync.message!)),
            if (!kIsWeb)
              _field(_url, 'Server address',
                  hint: 'https://notes.example.com',
                  keyboard: TextInputType.url),
            _field(_user, 'User name'),
            _field(_password, 'Password',
                obscure: true, onSubmit: _needsCode ? null : _signIn),
            if (_needsCode)
              _field(_code, 'Code from your authenticator app',
                  keyboard: TextInputType.number, onSubmit: _signIn),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.only(bottom: OnoteSpace.x6),
                  child: _problem(_error!)),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: _busy ? null : _signIn,
                child: AppText(_busy ? 'Signing in…' : 'Sign in'),
              ),
            ),
          ]),
        ]),
      ];

  List<Widget> _signedIn(BuildContext context) => [
        _card(null, [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                '${tr(context, 'Signed in as')} ${sync.user} · ${sync.serverUrl}',
                style: OnoteType.uiStrong),
            const SizedBox(height: OnoteSpace.x3),
            Text(_statusText(context),
                style: sync.status == SyncStatus.error
                    ? OnoteType.small
                        .copyWith(color: Theme.of(context).colorScheme.error)
                    : OnoteType.small
                        .copyWith(color: context.surfaces.textSecondary)),
          ]),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: OnoteSpace.x5, runSpacing: OnoteSpace.x5, children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.sync, size: OnoteIcon.lg),
                label: const AppText('Sync now'),
                onPressed:
                    sync.status == SyncStatus.syncing ? null : sync.syncNow,
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          await sync.signOut();
                          // The browser keeps nothing of its own: start over at
                          // the sign-in so another account can sign in.
                          if (kIsWeb) await forgetBrowserStorage();
                        }),
                child: const AppText('Sign out'),
              ),
            ]),
            const SizedBox(height: OnoteSpace.x6),
            _help(kIsWeb
                ? 'Syncs at start and after changes on your other devices. Signing out removes the notes from this browser; they stay on the server.'
                : 'Syncs after a pause in writing, at start and when closing. Signing out keeps all notes on this device.'),
            if (_error != null) ...[
              const SizedBox(height: OnoteSpace.x5),
              _problem(_error!),
            ],
          ]),
        ]),
        ..._twoFactor(context),
        // Accounts are managed in one place: the browser view, signed in as
        // admin. The apps only point there.
        if (sync.admin && kIsWeb) ..._admin(context),
        if (sync.admin && !kIsWeb)
          _card('Users on this server', [
            _help(
                '${tr(context, 'Manage users in the browser: open')} ${sync.serverUrl} ${tr(context, 'and sign in as admin.')}'),
          ]),
      ];

  List<Widget> _twoFactor(BuildContext context) {
    if (_totpOn == null) return const [];
    return [
      _card('Two-factor sign-in', [
        if (_totpOn!)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const AppText(
                'On. Signing in on a new device asks for a code from your authenticator app.'),
            const SizedBox(height: OnoteSpace.x6),
            _field(_totpPassword, 'Password', obscure: true),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          await sync.api!.disableTotp(_totpPassword.text);
                          _totpPassword.clear();
                          _totpOn = false;
                        }),
                child: const AppText('Turn off'),
              ),
            ),
          ])
        else if (_totpSetup == null)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const AppText(
                'Off. Turn it on so a stolen password alone is not enough.'),
            const SizedBox(height: OnoteSpace.x6),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () async => _totpSetup = await sync.api!.beginTotp()),
              child: const AppText('Turn on'),
            ),
          ])
        else
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const AppText(
                'Scan the code with an authenticator app, then enter the six-digit code it shows.'),
            const SizedBox(height: OnoteSpace.x6),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(OnoteSpace.x5),
              child: QrImageView(data: _totpSetup!.uri, size: 160),
            ),
            const SizedBox(height: OnoteSpace.x4),
            SelectableText(_totpSetup!.secret, style: OnoteType.mono),
            const SizedBox(height: OnoteSpace.x6),
            _field(_totpCode, 'Code from your authenticator app',
                keyboard: TextInputType.number),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        await sync.api!.enableTotp(_totpCode.text);
                        _totpCode.clear();
                        _totpSetup = null;
                        _totpOn = true;
                      }),
              child: const AppText('Confirm'),
            ),
          ]),
      ]),
    ];
  }

  List<Widget> _admin(BuildContext context) => [
        _card('Users on this server', [
          for (final u in _users ?? const <ServerUser>[])
            Row(children: [
              Expanded(
                child: Text(
                    '${u.name}${u.admin ? ' · admin' : ''}${u.totp ? ' · 2FA' : ''}'),
              ),
              if (!u.admin)
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: OnoteIcon.md),
                  tooltip: tr(context, 'Remove user and their synced notes'),
                  onPressed:
                      _busy ? null : () => _confirmDelete(context, u.name),
                ),
            ]),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _field(_newUser, 'New user name'),
            _field(_newPassword, 'Password (at least 12 characters)',
                obscure: true),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        await sync.api!
                            .addUser(_newUser.text.trim(), _newPassword.text);
                        _newUser.clear();
                        _newPassword.clear();
                        _users = await sync.api!.users();
                      }),
              child: const AppText('Add user'),
            ),
          ]),
        ]),
      ];

  Future<void> _confirmDelete(BuildContext context, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${tr(context, 'Remove')} $name?'),
        content: const AppText(
            'Their account and all notes synced to the server are deleted. Notes on their own devices stay.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const AppText('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const AppText('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await sync.api!.deleteUser(name);
      _users = await sync.api!.users();
    });
  }
}
