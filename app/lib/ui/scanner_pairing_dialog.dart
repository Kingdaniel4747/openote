import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api/scanner_import.dart';
import '../api/scanner_receiver.dart';
import '../export/pdf_import.dart';
import '../l10n/app_strings.dart';
import '../state/app_state.dart';
import 'onote_dialog.dart';
import 'transfer_progress.dart';

Future<void> showScannerPairingDialog(
    BuildContext context, AppState app) async {
  final notebookId = app.notebookId;
  final pageId = app.pageId;
  if (notebookId == null || pageId == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Open a page before starting the scanner.')),
    );
    return;
  }
  final title = app.node(pageId)?.title ?? 'Openote page';
  await showOnoteDialog<void>(
    context: context,
    builder: (_) => _ScannerPairingDialog(
      app: app,
      notebookId: notebookId,
      pageId: pageId,
      pageTitle: title,
    ),
  );
}

class _ScannerPairingDialog extends StatefulWidget {
  const _ScannerPairingDialog({
    required this.app,
    required this.notebookId,
    required this.pageId,
    required this.pageTitle,
  });

  final AppState app;
  final String notebookId;
  final String pageId;
  final String pageTitle;

  @override
  State<_ScannerPairingDialog> createState() => _ScannerPairingDialogState();
}

class _ScannerPairingDialogState extends State<_ScannerPairingDialog> {
  ScannerReceiver? _receiver;
  List<String> _hosts = const [];
  String? _host;
  String? _error;
  int _received = 0;
  bool _importing = false;
  int _pagesDone = 0;
  int _pagesTotal = 1;
  String _filename = '';

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  ScannerReceiver _createReceiver(String scannerPage) => ScannerReceiver(
      scannerPage: scannerPage,
      onScan: (bytes, mime, filename) async {
        if (mounted) {
          setState(() {
            _importing = true;
            _pagesDone = 0;
            _pagesTotal = 1;
            _filename = filename;
          });
        }
        try {
          if (mime == 'application/pdf') {
            if (widget.app.pageProps.pdfOnly) {
              widget.app.setPdfEditorView(false);
            }
            await importPdfBytes(widget.app, bytes, filename,
                onProgress: (done, total) {
              if (mounted) {
                setState(() {
                  _pagesDone = done;
                  _pagesTotal = total;
                });
              }
            });
          } else {
            await importPhoneFile(
              widget.app,
              notebookId: widget.notebookId,
              pageId: widget.pageId,
              bytes: bytes,
              mime: mime,
              filename: filename,
            );
          }
          if (mounted) setState(() => _received++);
        } finally {
          if (mounted) setState(() => _importing = false);
        }
      },
      onComplete: () {
        if (mounted) Navigator.of(context).pop();
      },
    );

  Future<void> _start() async {
    try {
      final scannerPage = await rootBundle.loadString('assets/scanner.html');
      if (!mounted) return;
      final receiver = _receiver = _createReceiver(scannerPage);
      final hosts = await receiver.start();
      if (!mounted) {
        await receiver.stop();
        return;
      }
      setState(() {
        _hosts = hosts;
        _host = hosts.firstOrNull;
        if (hosts.isEmpty) {
          _error = 'No local network was found. Connect both devices to the '
              'same Wi-Fi network and try again.';
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not start scanner: $error');
    }
  }

  @override
  void dispose() {
    unawaited(_receiver?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    final pairing = host == null ? null : _receiver?.pairingUri(host: host);
    return AlertDialog(
      title: const Text('Scan from phone'),
      content: SizedBox(
        width: 390,
        child: _error != null
            ? Text(_error!)
            : pairing == null
                ? const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.pageTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 14),
                      Container(
                        color: Colors.white,
                        padding: const EdgeInsets.all(12),
                        child: QrImageView(
                          data: pairing.toString(),
                          size: 220,
                        ),
                      ),
                      const SizedBox(height: 14),
                      const AppText(
                        'Scan this code with your phone camera. Both devices '
                        'must be on the same Wi-Fi. If your school network '
                        'blocks the connection, use your phone hotspot. '
                        'Windows Firewall may ask on the first connection.',
                        textAlign: TextAlign.center,
                      ),
                      if (_hosts.length > 1) ...[
                        const SizedBox(height: 10),
                        DropdownButton<String>(
                          value: host,
                          items: [
                            for (final address in _hosts)
                              DropdownMenuItem(
                                value: address,
                                child: Text(address),
                              ),
                          ],
                          onChanged: (value) => setState(() => _host = value),
                        ),
                      ],
                      const SizedBox(height: 10),
                      if (_importing) ...[
                        Text(_filename, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 12),
                        TransferMeter(
                            fraction: _pagesDone / _pagesTotal,
                            done: _pagesDone,
                            total: _pagesTotal,
                            unit: 'pages'),
                      ] else
                        Text(
                          _received == 0
                              ? 'Waiting for scans…'
                              : '$_received page${_received == 1 ? '' : 's'} imported',
                        ),
                    ],
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
