import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../attendance/data/attendance_tracking_service.dart';
import '../../authentication/presentation/import_access_file_flow.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../../sales/data/return_export_service.dart';
import '../../sales/presentation/export_period_dialog.dart';
import '../../sales/domain/promoter_models.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<Map<String, Object?>> _data;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<Map<String, Object?>> _load() async {
    final tokens = context.read<TokenStore>();
    final api = context.read<ApiClient>();
    final ownerId = await tokens.userId();
    if (ownerId == null)
      throw StateError('Import your administrator access file.');
    final offlineSession = await tokens.isOfflineSession();
    final backendDisabled = await tokens.isBackendDisabled();
    final punchedAt = await tokens.punchedInAt();
    final punchedShiftEnd = await tokens.punchedInShiftEnd();
    final queue = await OfflineSalesQueue.open();
    if (!backendDisabled && !offlineSession) {
      try {
        final profile = await api.getPromoterProfile();
        await queue.saveProfile(ownerId, profile.toJson());
      } catch (_) {
        // The locally cached profile remains available if the server is offline.
      }
    }
    AttendanceSnapshot? attendance;
    if (!backendDisabled && !offlineSession) {
      try {
        attendance = await api.getAttendanceToday();
      } catch (_) {}
    }
    return {
      'ownerId': ownerId,
      'profile': await queue.localProfile(ownerId),
      'locationEvents': await queue.locationEvents(ownerId),
      'attendance': attendance,
      'offlineMode': offlineSession || backendDisabled,
      'offlineSession': offlineSession,
      'punchedIn':
          punchedAt != null &&
          punchedShiftEnd != null &&
          punchedAt.isBefore(DateTime.now().toUtc()) &&
          DateTime.now().toUtc().isBefore(punchedShiftEnd),
    };
  }

  Future<void> _punchIn() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await context.read<AttendanceTrackingService>().punchIn();
      if (mounted) setState(() => _data = _load());
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setOfflineMode(bool offline) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final tokens = context.read<TokenStore>();
      if (await tokens.isOfflineSession() && !offline) {
        throw StateError('Online mode requires signing in while connected.');
      }
      await tokens.setBackendDisabled(offline);
      if (mounted) setState(() => _data = _load());
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export({bool share = false}) async {
    try {
      final period = await showExportPeriodDialog(context);
      if (period == null) return;
      final ownerId = await context.read<TokenStore>().userId();
      if (ownerId != null) {
        if (share) {
          await ReturnExportService.share(ownerId, period);
        } else if (await ReturnExportService.download(ownerId, period) &&
            mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Export saved to the selected location.'),
            ),
          );
        }
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not export: $error')));
    }
  }

  Future<void> _importAccessFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ownerId = await context.read<TokenStore>().userId();
      if (!mounted) return;
      if (ownerId == null) throw StateError('Sign in before importing a file.');
      final imported = await importAccessFileForOwner(
        context,
        ownerId: ownerId,
      );
      if (!mounted) return;
      if (imported) {
        setState(() => _data = _load());
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Access file imported.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _time(Object? value) =>
      value == null
          ? 'Not checked out'
          : DateFormat(
            'dd MMM yyyy, hh:mm a',
          ).format(DateTime.parse(value as String).toLocal());
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Profile & Presence'),
      actions: [
        IconButton(
          tooltip: 'Import access file',
          onPressed: _busy ? null : _importAccessFile,
          icon: const Icon(Icons.file_open_outlined),
        ),
        IconButton(
          tooltip: 'Download sales & presence',
          onPressed: _export,
          icon: const Icon(Icons.file_download_outlined),
        ),
        IconButton(
          tooltip: 'Share sales & presence',
          onPressed: () => _export(share: true),
          icon: const Icon(Icons.share_outlined),
        ),
        IconButton(
          tooltip: 'Sign out',
          onPressed: () => context.read<AuthCubit>().logout(),
          icon: const Icon(Icons.logout),
        ),
      ],
    ),
    body: FutureBuilder<Map<String, Object?>>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text(
              'Profile could not be opened. Sign in with your admin file again.',
            ),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final data = snapshot.data!;
        final profile = data['profile'] as Map;
        final locationEvents =
            data['locationEvents']! as List<QueuedLocationEvent>;
        final attendance = data['attendance'] as AttendanceSnapshot?;
        final now = DateTime.now();
        final todayEvents = locationEvents
            .where((sample) {
              final captured =
                  DateTime.tryParse(
                    sample.event['capturedAt']?.toString() ?? '',
                  )?.toLocal();
              return captured != null &&
                  captured.year == now.year &&
                  captured.month == now.month &&
                  captured.day == now.day;
            })
            .toList(growable: false);
        return RefreshIndicator(
          onRefresh: () async {
            setState(() => _data = _load());
            await _data;
          },
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.account_circle_outlined, size: 48),
                      const SizedBox(height: 10),
                      Text(
                        profile['fullName'] as String,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text('Employee ID: ${profile['employeeCode']}'),
                      Text('Assigned kiosk: ${profile['locationName']}'),
                      if (profile['latitude'] is num &&
                          profile['longitude'] is num)
                        Text(
                          'Kiosk coordinates: ${(profile['latitude'] as num).toStringAsFixed(6)}, ${(profile['longitude'] as num).toStringAsFixed(6)} · within ${((profile['geofenceRadiusMeters'] as num?)?.toDouble() ?? 10).toStringAsFixed(0)} m',
                        )
                      else
                        const Text(
                          'Kiosk coordinates: Not set by administrator',
                        ),
                      if (profile['mobile'] != null)
                        Text('Mobile: ${profile['mobile']}'),
                      if (profile['email'] != null)
                        Text('Email: ${profile['email']}'),
                      const SizedBox(height: 8),
                      const Text(
                        'Your profile and products are supplied by your administrator.',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          'Connection mode',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      RadioListTile<bool>(
                        value: false,
                        groupValue: data['offlineMode']! as bool,
                        title: const Text('Online'),
                        subtitle: const Text('Sync sales with the server.'),
                        onChanged:
                            _busy || data['offlineSession']! as bool
                                ? null
                                : (_) => _setOfflineMode(false),
                      ),
                      RadioListTile<bool>(
                        value: true,
                        groupValue: data['offlineMode']! as bool,
                        title: const Text('Offline'),
                        subtitle: const Text(
                          'Keep sales and presence on this device. Export them for your administrator.',
                        ),
                        onChanged: _busy ? null : (_) => _setOfflineMode(true),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'GPS-verified presence',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Punch in to start recording one precise GPS sample every 15 minutes during your assigned shift. Verified time counts only samples inside the kiosk boundary.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed:
                    _busy || data['punchedIn']! as bool ? null : _punchIn,
                icon: Icon(
                  data['punchedIn']! as bool ? Icons.check : Icons.login,
                ),
                label: Text(
                  data['punchedIn']! as bool ? 'Punched in' : 'Punch in',
                ),
              ),
              if (data['punchedIn']! as bool)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Location tracking is active for this shift.'),
                ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Samples saved today: ${todayEvents.length}'),
                      if (attendance != null) ...[
                        Text(
                          'Verified time: ${attendance.verifiedSeconds ~/ 60} minutes',
                        ),
                        Text(
                          'Current status: ${attendance.presenceStatus.replaceAll('_', ' ')}',
                        ),
                      ] else
                        const Text(
                          'Samples will be verified after they reach the administrator.',
                        ),
                      if (todayEvents.any(
                        (sample) => sample.status == 'PENDING',
                      ))
                        const Text(
                          'Some samples are waiting to sync or export.',
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Recent location samples',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (locationEvents.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No location samples saved yet.'),
                ),
              ...locationEvents.take(10).map((sample) {
                final captured = sample.event['capturedAt']?.toString();
                final accuracy = sample.event['accuracyMeters'];
                final result = sample.serverStatus ?? sample.status;
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.location_on_outlined),
                    title: Text(
                      captured == null ? 'Location sample' : _time(captured),
                    ),
                    subtitle: Text(
                      'Accuracy ${accuracy is num ? '${accuracy.toStringAsFixed(0)} m' : 'unknown'} · $result',
                    ),
                  ),
                );
              }),
            ],
          ),
        );
      },
    ),
  );
}
