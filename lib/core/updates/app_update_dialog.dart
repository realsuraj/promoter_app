import 'dart:async';

import 'package:flutter/material.dart';

import 'app_version.dart';
import 'github_app_updates.dart';

/// Keeps the required update above the router as its pages are replaced.
class AppUpdateOverlay extends StatelessWidget {
  const AppUpdateOverlay({super.key, required this.child, this.dialog});

  final Widget child;
  final Widget? dialog;

  @override
  Widget build(BuildContext context) {
    final prompt = dialog;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: prompt != null,
          child: ExcludeFocus(excluding: prompt != null, child: child),
        ),
        if (prompt != null) ...[
          const ModalBarrier(dismissible: false, color: Colors.black54),
          SafeArea(
            child: Semantics(
              scopesRoute: true,
              explicitChildNodes: true,
              child: FocusScope(autofocus: true, child: prompt),
            ),
          ),
        ],
      ],
    );
  }
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.updates,
    required this.release,
    required this.installedVersion,
  });

  final GitHubAppUpdates updates;
  final AndroidAppRelease release;
  final AppVersion? installedVersion;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _working = false;
  bool _waitingForPermission = false;
  bool _apkReady = false;
  late bool _fullDownload;
  late final AppLifecycleListener _lifecycle;
  double? _progress;
  String? _status;

  @override
  void initState() {
    super.initState();
    _fullDownload = !widget.release.hasPatch;
    _lifecycle = AppLifecycleListener(onResume: _continueAfterPermission);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _continueAfterPermission() async {
    if (!_waitingForPermission || _working) return;
    _waitingForPermission = false;
    await _install(openSettings: false);
  }

  Future<void> _install({bool openSettings = true}) async {
    setState(() {
      _working = true;
      _progress = null;
      _status = null;
    });
    try {
      _waitingForPermission = openSettings;
      final allowed =
          await (openSettings
              ? widget.updates.prepareInstall()
              : widget.updates.canInstall());
      if (!allowed) {
        if (mounted) {
          setState(() {
            _status =
                'Allow installs from Promoter UDI in Android settings. '
                'Return here to continue.';
          });
        }
        return;
      }
      _waitingForPermission = false;
      final download =
          _fullDownload ? widget.updates.downloadFull : widget.updates.download;
      await download(widget.release, (progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (!mounted) return;
      setState(() {
        _apkReady = true;
        _status =
            'Update downloaded. Confirm in Android’s installer. '
            'If you close it, tap Install update to try again.';
      });
      await widget.updates.openInstaller(widget.release);
    } on ApkPatchUnavailable {
      if (mounted) {
        setState(() {
          _fullDownload = true;
          _status =
              'This installed build cannot use the smaller update. You can download the full APK below.';
        });
      }
    } catch (_) {
      _waitingForPermission = false;
      if (mounted) {
        setState(() => _status = 'Could not start the update. Try again.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: const Text('App update required'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Installed version: ${widget.installedVersion?.label ?? 'Unavailable'}',
          ),
          Text('Latest Android version: ${widget.release.appVersion.label}'),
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
        FilledButton(
          onPressed: _working ? null : () => unawaited(_install()),
          child: Text(
            _apkReady
                ? 'Install update'
                : _fullDownload
                ? 'Download full APK'
                : 'Download update',
          ),
        ),
      ],
    ),
  );
}
