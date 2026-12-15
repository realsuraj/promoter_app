import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/security/token_store.dart';
import '../../sales/domain/promoter_models.dart';
import '../data/attendance_tracking_service.dart';

Future<void> showAssignedKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  final latitude = profile.latitude;
  final longitude = profile.longitude;
  if (!PromoterProfile.validCoordinates(latitude, longitude)) return;

  await showDialog<void>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: const Text('Kiosk location set by admin'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (profile.locationName case final name?) ...[
                Text(name, style: Theme.of(dialogContext).textTheme.titleSmall),
                const SizedBox(height: 8),
              ],
              SelectableText(
                'Latitude: ${latitude!.toStringAsFixed(6)}\n'
                'Longitude: ${longitude!.toStringAsFixed(6)}',
              ),
              const SizedBox(height: 12),
              const Text(
                'Please contact your admin to change the location target.',
              ),
            ],
          ),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
  );
}

Future<bool> promptForKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  if (profile.hasAssignedKioskCoordinates) {
    await showAssignedKioskCoordinates(context, profile);
    return false;
  }
  if (profile.coordinateRequestStatus == 'PENDING') {
    _showMessage(
      context,
      'Your kiosk coordinates are awaiting admin approval.',
    );
    return false;
  }
  final send = await showDialog<bool>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: const Text('Request kiosk coordinate approval'),
          content: Text(
            'Stand at ${profile.locationName ?? 'your kiosk'} and send your GPS coordinates to an administrator before punching in.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send coordinates'),
            ),
          ],
        ),
  );
  if (send != true || !context.mounted) return false;
  return requestKioskCoordinates(context, profile);
}

Future<bool> requestKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  if (profile.hasAssignedKioskCoordinates) {
    await showAssignedKioskCoordinates(context, profile);
    return false;
  }
  final tokens = context.read<TokenStore>();
  final attendance = context.read<AttendanceTrackingService>();
  try {
    if (await tokens.isOfflineSession() || await tokens.isBackendDisabled()) {
      throw StateError(
        'Sign in online to send kiosk coordinates for approval.',
      );
    }
    if (!profile.hasLocationAndShift) {
      throw StateError(
        'Ask your administrator to assign a kiosk and shift first.',
      );
    }
    if (!context.mounted) return false;
    if (!await Geolocator.isLocationServiceEnabled()) {
      await Geolocator.openLocationSettings();
      throw StateError('Turn on location services, then try again.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && context.mounted) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      if (permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      }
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
    if (!context.mounted) return false;
    await attendance.submitKioskCoordinates(profile, position);
    if (context.mounted) {
      _showMessage(context, 'Kiosk coordinates sent for admin approval.');
    }
    return true;
  } on TimeoutException {
    if (context.mounted) {
      _showMessage(
        context,
        'GPS could not get a fix. Try again while standing at the kiosk.',
      );
    }
  } on DioException catch (error) {
    if (context.mounted) {
      final body = error.response?.data;
      final message = body is Map ? body['message'] : null;
      _showMessage(
        context,
        message is String && message.isNotEmpty
            ? message
            : 'Could not send coordinates. Check your connection and try again.',
      );
    }
  } catch (error) {
    if (context.mounted) {
      _showMessage(context, error.toString().replaceFirst('Bad state: ', ''));
    }
  }
  return false;
}

void _showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
