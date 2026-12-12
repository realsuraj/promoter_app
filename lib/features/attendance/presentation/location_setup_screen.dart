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
    icon: const Icon(Icons.location_on_outlined),
    title: const Text('Enable location for attendance?'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'After you punch in, one precise location sample is saved every 15 minutes during your assigned shift to verify time at your kiosk. Samples stay on this device while offline. Location is not collected outside your shift.',
          ),
          const SizedBox(height: 12),
          const Text(
            'Your administrator must configure the kiosk coordinates before attendance can be verified. You can continue using the app if you choose Not now.',
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _working ? null : () => Navigator.of(context).pop(),
        child: const Text('Not now'),
      ),
      FilledButton.icon(
        onPressed: _working ? null : _allowLocation,
        icon:
            _working
                ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
                : const Icon(Icons.my_location),
        label: Text(_working ? 'Checking…' : 'Allow location'),
      ),
    ],
  );
}
