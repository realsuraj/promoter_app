import 'package:flutter/material.dart';

import 'github_app_updates.dart';

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.updates,
    required this.release,
  });

  final GitHubAppUpdates updates;
  final AndroidAppRelease release;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _working = false;
  double? _progress;
  String? _status;

  Future<void> _install() async {
    setState(() {
      _working = true;
      _progress = null;
      _status = null;
    });
    try {
      if (!await widget.updates.prepareInstall()) {
        if (mounted) {
          setState(() {
            _status =
                'Allow installs from Promoter UDI in Android settings. '
                'Then return and tap Download and install.';
          });
        }
        return;
      }
      await widget.updates.install(widget.release, (progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _status = 'Could not prepare the update. Try again.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: AlertDialog(
      title: const Text('App update available'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Version ${widget.release.version} is ready. Android will ask you to confirm the installation.',
          ),
          if (_working) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _progress),
          ],
          if (_status case final status?) ...[
            const SizedBox(height: 12),
            Text(status),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: _working ? null : _install,
          child: const Text('Download and install'),
        ),
      ],
    ),
  );
}
