import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';

import '../../sales/domain/promoter_models.dart';
import '../data/attendance_tracking_service.dart';
import 'location_setup_screen.dart';

Future<void> promptForKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  final register = await showDialog<bool>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: const Text('Register kiosk coordinates'),
          content: Text(
            'Coordinates for ${profile.locationName ?? 'your kiosk'} are missing. '
            'Stand at the kiosk and save its GPS location on this device before punching in.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Register coordinates'),
            ),
          ],
        ),
  );
  if (register != true || !context.mounted) return;
  await showKioskCoordinates(context, profile);
}

Future<Map<String, Object?>?> showKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  final register = !profile.hasGeofence;
  try {
    if (register && !profile.hasLocationAndShift) {
      throw StateError(
        'Ask your administrator to assign a kiosk and shift first.',
      );
    }
    if (!await Geolocator.isLocationServiceEnabled()) {
      await Geolocator.openLocationSettings();
      throw StateError('Turn on location services, then try again.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      if (!context.mounted || !await showLocationPermissionHint(context))
        return null;
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      if (permission == LocationPermission.deniedForever)
        await Geolocator.openAppSettings();
      throw StateError(
        'Allow location access in app settings, then try again.',
      );
    }
    if (await Geolocator.getLocationAccuracy() !=
        LocationAccuracyStatus.precise) {
      throw StateError(
        'Enable precise location in app settings, then try again.',
      );
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 12),
      ),
    );
    if (!context.mounted) return null;
    final latitude = position.latitude.toStringAsFixed(6);
    final longitude = position.longitude.toStringAsFixed(6);
    final save = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: Text('${profile.locationName ?? 'Kiosk'} coordinates'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  register
                      ? 'Confirm you are standing at the kiosk before saving.'
                      : 'Your current GPS location',
                ),
                const SizedBox(height: 12),
                SelectableText('Latitude: $latitude'),
                SelectableText('Longitude: $longitude'),
                Text('GPS accuracy: ${position.accuracy.toStringAsFixed(1)} m'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(register ? 'Cancel' : 'Close'),
              ),
              if (register)
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Save kiosk location'),
                )
              else
                FilledButton(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: '$latitude, $longitude'),
                    );
                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                  },
                  child: const Text('Copy coordinates'),
                ),
            ],
          ),
    );
    if (save != true || !context.mounted) return null;
    final target = await context
        .read<AttendanceTrackingService>()
        .registerKioskCoordinates(profile, position);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Kiosk coordinates saved. Tap Punch In to start your shift.',
          ),
        ),
      );
    }
    return target;
  } on TimeoutException {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'GPS could not get a fix. Try again while standing at the kiosk.',
          ),
        ),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Bad state: ', '')),
        ),
      );
    }
  }
  return null;
}
