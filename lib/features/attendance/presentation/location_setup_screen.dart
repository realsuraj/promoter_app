// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../../sales/domain/promoter_models.dart';

class LocationSetupScreen extends StatefulWidget {
  const LocationSetupScreen({super.key});

  @override
  State<LocationSetupScreen> createState() => _LocationSetupScreenState();
}

class _LocationSetupScreenState extends State<LocationSetupScreen> {
  late Future<PromoterProfile> _profile;
  bool _working = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _profile = _loadProfile();
  }

  Future<PromoterProfile> _loadProfile() async {
    final tokens = context.read<TokenStore>();
    final api = context.read<ApiClient>();
    if (await tokens.isBackendDisabled() || await tokens.isOfflineSession()) {
      final ownerId = await tokens.userId();
      if (ownerId == null)
        throw StateError('No local promoter profile is available.');
      final cached = await (await OfflineSalesQueue.open()).localProfile(
        ownerId,
      );
      if (cached == null)
        throw StateError('No local promoter profile is available.');
      return PromoterProfile.fromJson(cached);
    }
    return api.getPromoterProfile();
  }

  Future<void> _enableLocation(PromoterProfile profile) async {
    if (_working) return;
    final tokens = context.read<TokenStore>();
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        await Geolocator.openLocationSettings();
        setState(
          () =>
              _message =
                  'Turn on GPS, then return here and check access again.',
        );
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied)
        permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.deniedForever ||
          permission == LocationPermission.denied) {
        await Geolocator.openAppSettings();
        setState(
          () =>
              _message =
                  'Allow location access in app settings, then return here.',
        );
        return;
      }
      if (permission != LocationPermission.always) {
        await Geolocator.requestPermission();
        permission = await Geolocator.checkPermission();
      }
      if (permission != LocationPermission.always) {
        await Geolocator.openAppSettings();
        setState(
          () =>
              _message =
                  'Background verification needs “Allow all the time”. Open app location settings, select it, then return.',
        );
        return;
      }
      final accuracy = await Geolocator.getLocationAccuracy();
      if (accuracy != LocationAccuracyStatus.precise) {
        await Geolocator.openAppSettings();
        setState(
          () =>
              _message =
                  'Precise location is required for geofence verification. Enable it in app settings.',
        );
        return;
      }
      if (!profile.hasGeofence) {
        setState(
          () =>
              _message =
                  'Your administrator must set the kiosk latitude and longitude before location verification can start.',
        );
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      final distance = Geolocator.distanceBetween(
        profile.latitude!,
        profile.longitude!,
        position.latitude,
        position.longitude,
      );
      if (position.accuracy > profile.geofenceRadiusMeters) {
        setState(
          () =>
              _message =
                  'GPS accuracy is ${position.accuracy.toStringAsFixed(1)} m. Improve the GPS signal to verify within ${profile.geofenceRadiusMeters.toStringAsFixed(0)} m.',
        );
        return;
      }
      if (distance > profile.geofenceRadiusMeters) {
        setState(
          () =>
              _message =
                  'You are ${distance.toStringAsFixed(1)} m from the assigned kiosk. Move within ${profile.geofenceRadiusMeters.toStringAsFixed(0)} m to continue.',
        );
        return;
      }
      await tokens.setLocationConsentGiven();
      if (mounted) context.go('/sales');
    } catch (_) {
      setState(
        () =>
            _message =
                'Location access could not be checked. Verify GPS and app permissions, then try again.',
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Location setup'),
      actions: [
        IconButton(
          tooltip: 'Sign out',
          onPressed: () => context.read<AuthCubit>().logout(),
          icon: const Icon(Icons.logout),
        ),
      ],
    ),
    body: FutureBuilder<PromoterProfile>(
      future: _profile,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return _centerMessage(
            'Your promoter assignment could not be loaded. Connect to the internet or contact an administrator.',
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final profile = snapshot.data!;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Icon(Icons.location_on_outlined, size: 48),
            const SizedBox(height: 12),
            Text(
              'Location is used to verify attendance',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'After you punch in, the app saves one precise location sample every 15 minutes during your assigned shift. Samples are checked against your kiosk boundary to calculate verified working time. When offline, they stay on this device until sync or export. Location is not collected outside authorized shift hours.',
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.fullName,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text('Kiosk: ${profile.locationName ?? 'Not assigned'}'),
                    Text(
                      profile.hasGeofence
                          ? 'Kiosk coordinates: ${profile.latitude!.toStringAsFixed(6)}, ${profile.longitude!.toStringAsFixed(6)}'
                          : 'Kiosk coordinates: Not set by administrator',
                    ),
                    Text(
                      'Allowed distance: ${profile.geofenceRadiusMeters.toStringAsFixed(0)} m',
                    ),
                    Text(
                      'Shift: ${profile.shiftName == null ? 'Not assigned' : '${profile.shiftName} · ${profile.shiftStartsAt}–${profile.shiftEndsAt}'}',
                    ),
                  ],
                ),
              ),
            ),
            if (!profile.hasLocationAndShift || !profile.hasGeofence) ...[
              const SizedBox(height: 12),
              Text(
                !profile.hasLocationAndShift
                    ? 'A location and working shift must be assigned by your administrator before attendance verification can begin.'
                    : 'Your administrator must add kiosk coordinates before attendance verification can begin.',
              ),
            ] else ...[
              const SizedBox(height: 12),
              const Text(
                'Allow precise location and background access. If the operating system pauses location for battery reasons, verified time will stop when samples become stale.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _working ? null : () => _enableLocation(profile),
                icon:
                    _working
                        ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                        : const Icon(Icons.my_location),
                label: Text(
                  _working ? 'Checking access…' : 'Enable location access',
                ),
              ),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _message!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _centerMessage(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );
}
