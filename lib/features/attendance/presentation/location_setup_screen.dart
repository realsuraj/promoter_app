import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/security/token_store.dart';

class LocationPermissionHint extends StatelessWidget {
  const LocationPermissionHint({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.touch_app_outlined, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'For attendance, choose '),
                  TextSpan(
                    text: 'Allow all the time / Always allow',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(
                    text:
                        ' and enable precise location. If you only see '
                        '“While using the app” first, select it, then choose '
                        'the always option in location settings.',
                  ),
                ],
              ),
              style: TextStyle(fontSize: 14, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool> showLocationPermissionHint(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Location permission'),
            content: const LocationPermissionHint(),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Not now'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Continue'),
              ),
            ],
          ),
    ) ??
    false;

/// Shows the location disclosure and asks for permission without blocking the
/// promoter from opening the app when they choose Not now.
Future<bool> showLocationConsentPrompt(
  BuildContext context, {
  String? issue,
}) async {
  return await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _LocationConsentDialog(issue: issue),
      ) ??
      false;
}

/// Check current device access even if consent was saved on an earlier visit.
Future<bool> ensureAttendanceLocationAccess(BuildContext context) async {
  final tokens = context.read<TokenStore>();
  if (await tokens.locationConsentGiven() &&
      await Geolocator.isLocationServiceEnabled() &&
      await Geolocator.checkPermission() == LocationPermission.always &&
      await Geolocator.getLocationAccuracy() ==
          LocationAccuracyStatus.precise &&
      await _requestAttendanceNotifications()) {
    return true;
  }
  if (!context.mounted) return false;
  return showLocationConsentPrompt(context);
}

Future<bool> _requestAttendanceNotifications() async {
  if (defaultTargetPlatform != TargetPlatform.android) return true;
  return await const MethodChannel(
        'promoter_kiosk/notifications',
      ).invokeMethod<bool>('requestAttendanceNotificationPermission') ??
      false;
}

class _LocationConsentDialog extends StatefulWidget {
  const _LocationConsentDialog({this.issue});
  final String? issue;

  @override
  State<_LocationConsentDialog> createState() => _LocationConsentDialogState();
}

class _LocationConsentDialogState extends State<_LocationConsentDialog>
    with WidgetsBindingObserver {
  bool _working = false;
  bool _waitingForSettings = false;
  bool _recheckPending = false;
  bool _openServices = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _openServices = widget.issue == 'GPS_DISABLED';
    _message = switch (widget.issue) {
      'GPS_DISABLED' => 'Turn on location services so attendance can resume.',
      'PRECISE_REQUIRED' =>
        'Open Permissions → Location and turn on precise location.',
      'BACKGROUND_PERMISSION_REQUIRED' =>
        'Location is only allowed while the app is open. Go to Permissions → Location → Allow all the time.',
      'PERMISSION_REQUIRED' =>
        'Open Permissions → Location → Allow all the time and enable precise location.',
      _ => null,
    };
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_waitingForSettings) return;
    _waitingForSettings = false;
    if (_working) {
      _recheckPending = true;
    } else {
      unawaited(_allowLocation(openSettings: false));
    }
  }

  Future<void> _showSettings(
    String message, {
    required bool openSettings,
    bool locationServices = false,
  }) async {
    if (!mounted) return;
    _openServices = locationServices;
    setState(() => _message = message);
    if (!openSettings) return;
    _waitingForSettings = true;
    final opened =
        locationServices
            ? await Geolocator.openLocationSettings()
            : await Geolocator.openAppSettings();
    if (!opened) _waitingForSettings = false;
  }

  Future<void> _allowLocation({bool openSettings = true}) async {
    if (_working) return;
    final tokens = context.read<TokenStore>();
    setState(() {
      _working = true;
      _message = null;
    });

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        await _showSettings(
          'Turn on location services, then return to continue.',
          openSettings: openSettings,
          locationServices: true,
        );
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && openSettings) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        await _showSettings(
          'Allow location access in app settings to verify attendance.',
          openSettings: openSettings,
        );
        return;
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.unableToDetermine) {
        if (mounted) {
          setState(
            () =>
                _message =
                    'Location permission is required to punch in. Tap Allow location to try again.',
          );
        }
        return;
      }

      if (permission != LocationPermission.always && openSettings) {
        await Geolocator.requestPermission();
        permission = await Geolocator.checkPermission();
      }
      if (permission != LocationPermission.always) {
        await _showSettings(
          'Choose "Allow all the time" in app location settings.',
          openSettings: openSettings,
        );
        return;
      }

      if (await Geolocator.getLocationAccuracy() !=
          LocationAccuracyStatus.precise) {
        await _showSettings(
          'Enable precise location in app settings.',
          openSettings: openSettings,
        );
        return;
      }

      if (!await _requestAttendanceNotifications()) {
        if (mounted) {
          setState(() {
            _message =
                'Allow notifications to see when attendance tracking is running.';
          });
        }
        return;
      }

      if (!mounted) return;
      await tokens.setLocationConsentGiven();
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _message =
              'Location access could not be checked. You can try again later.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _working = false);
        if (_recheckPending) {
          _recheckPending = false;
          unawaited(_allowLocation(openSettings: false));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    icon: const Icon(Icons.location_on_outlined, size: 22),
    iconPadding: const EdgeInsets.only(top: 16, bottom: 4),
    title: Text(
      widget.issue == null
          ? 'Enable location for attendance?'
          : 'Attendance GPS paused',
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 20),
    ),
    titlePadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
    contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Your location is checked while you are punched in, including overtime, at the interval shown in your profile. '
            'Tracking stops when you punch out or after 24 hours. '
            'Kiosk coordinates are needed to verify attendance.',
            style: TextStyle(fontSize: 14, height: 1.35),
          ),
          const SizedBox(height: 12),
          const LocationPermissionHint(),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(
              _message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    actions: [
      Row(
        children: [
          Expanded(
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: _working ? null : () => Navigator.of(context).pop(),
              child: const Text('Not now', maxLines: 1),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed:
                  _working
                      ? null
                      : widget.issue == null
                      ? _allowLocation
                      : () => _showSettings(
                        _message ?? 'Check location access.',
                        openSettings: true,
                        locationServices: _openServices,
                      ),
              icon:
                  _working
                      ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.my_location, size: 18),
              label: Text(
                _working
                    ? 'Checking…'
                    : widget.issue == null
                    ? 'Allow location'
                    : 'Open settings',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    ],
  );
}
