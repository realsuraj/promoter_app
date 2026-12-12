import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/security/token_store.dart';

/// Shows the location disclosure and asks for permission without blocking the
/// promoter from opening the app when they choose Not now.
Future<void> showLocationConsentPrompt(BuildContext context) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _LocationConsentDialog(),
  );
}

class _LocationConsentDialog extends StatefulWidget {
  const _LocationConsentDialog();

  @override
  State<_LocationConsentDialog> createState() => _LocationConsentDialogState();
}

class _LocationConsentDialogState extends State<_LocationConsentDialog> {
  bool _working = false;
  String? _message;

  Future<void> _allowLocation() async {
    if (_working) return;
    final tokens = context.read<TokenStore>();
    setState(() {
      _working = true;
      _message = null;
    });

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        await Geolocator.openLocationSettings();
        if (mounted) {
          setState(() {
            _message = 'Turn on location services, then return and try again.';
          });
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
        if (mounted) {
          setState(() {
            _message =
                'Allow location access in app settings to verify attendance.';
          });
        }
        return;
      }

      if (permission != LocationPermission.always) {
        await Geolocator.requestPermission();
        permission = await Geolocator.checkPermission();
      }
      if (permission != LocationPermission.always) {
        await Geolocator.openAppSettings();
        if (mounted) {
          setState(() {
            _message = 'Choose “Allow all the time” in app location settings.';
          });
        }
        return;
      }

      if (await Geolocator.getLocationAccuracy() !=
          LocationAccuracyStatus.precise) {
        await Geolocator.openAppSettings();
        if (mounted) {
          setState(() {
            _message = 'Enable precise location in app settings.';
          });
        }
        return;
      }

      if (defaultTargetPlatform == TargetPlatform.android) {
        final notificationsAllowed =
            await const MethodChannel(
              'promoter_kiosk/notifications',
            ).invokeMethod<bool>('requestAttendanceNotificationPermission') ??
            false;
        if (!notificationsAllowed) {
          if (mounted) {
            setState(() {
              _message =
                  'Allow notifications to see when attendance tracking is running.';
            });
          }
          return;
        }
      }

      await tokens.setLocationConsentGiven();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _message =
              'Location access could not be checked. You can try again later.';
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    icon: const Icon(Icons.location_on_outlined, size: 22),
    iconPadding: const EdgeInsets.only(top: 16, bottom: 4),
    title: const Text(
      'Enable location for attendance?',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 20),
    ),
    titlePadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
    contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your location is checked every 15 minutes during your assigned shift. '
          'Tracking stops when your shift ends. '
          'Kiosk coordinates are needed to verify attendance.',
          style: TextStyle(fontSize: 14, height: 1.35),
        ),
        if (_message != null) ...[
          const SizedBox(height: 8),
          Text(
            _message!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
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
              onPressed: _working ? null : _allowLocation,
              icon:
                  _working
                      ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.my_location, size: 18),
              label: Text(
                _working ? 'Checking…' : 'Allow location',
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
