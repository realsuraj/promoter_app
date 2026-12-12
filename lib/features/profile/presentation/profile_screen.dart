import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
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

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  late Future<Map<String, Object?>> _data;
  Timer? _refreshTimer;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _data = _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        setState(() => _data = _load(refreshRemote: false));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() => _data = _load(refreshRemote: false));
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<Map<String, Object?>> _load({bool refreshRemote = true}) async {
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
    if (refreshRemote && !backendDisabled && !offlineSession) {
      try {
        final profile = await api.getPromoterProfile();
        await queue.saveProfile(ownerId, profile.toJson());
      } catch (_) {
        // The locally cached profile remains available if the server is offline.
      }
    }
    AttendanceSnapshot? attendance;
    if (refreshRemote && !backendDisabled && !offlineSession) {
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
      if (mounted)
        setState(() {
          _data = _load();
        });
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
      if (mounted)
        setState(() {
          _data = _load();
        });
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

  Future<void> _export(ExportDataType type) async {
    try {
      final label = type == ExportDataType.sales ? 'sales' : 'presence';
      final period = await showExportPeriodDialog(context, exportLabel: label);
      if (period == null) return;
      final ownerId = await context.read<TokenStore>().userId();
      if (ownerId != null) {
        if (await ReturnExportService.download(ownerId, period, type) &&
            mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$label export saved to the selected location.'),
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
        setState(() {
          _data = _load();
        });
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

  Widget _profileCard(Map profile) {
    final hasCoordinates =
        profile['latitude'] is num && profile['longitude'] is num;
    final coordinates =
        hasCoordinates
            ? '${(profile['latitude'] as num).toStringAsFixed(6)}, ${(profile['longitude'] as num).toStringAsFixed(6)} · within ${((profile['geofenceRadiusMeters'] as num?)?.toDouble() ?? 10).toStringAsFixed(0)} m'
            : 'Not set by administrator';
    return LoackerCard(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 5),
      child: Column(
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 31,
                backgroundColor: loackerBlush,
                child: Icon(Icons.person, size: 43, color: Color(0xFFBE000A)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile['fullName']?.toString() ?? 'Your profile',
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.4,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: loackerBlush,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.badge_outlined,
                            size: 15,
                            color: loackerAccent,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Employee ID: ${profile['employeeCode'] ?? 'Not supplied'}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Update profile from access file',
                onPressed: _busy ? null : _importAccessFile,
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 48),
                  padding: const EdgeInsets.all(4),
                ),
                icon: const Icon(
                  Icons.edit_outlined,
                  color: loackerAccent,
                  size: 25,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          _ProfileDetail(
            icon: Icons.storefront_outlined,
            label: 'Assigned kiosk',
            value: profile['locationName']?.toString() ?? 'Not assigned',
          ),
          const Divider(height: 1, color: Color(0xFFEEE9ED)),
          _ProfileDetail(
            icon: Icons.location_on_outlined,
            label: 'Kiosk coordinates',
            value: coordinates,
            bold: false,
          ),
          const Divider(height: 1, color: Color(0xFFEEE9ED)),
          _ProfileDetail(
            icon: Icons.phone_outlined,
            label: 'Mobile',
            value: profile['mobile']?.toString() ?? 'Not supplied',
          ),
          const Divider(height: 1, color: Color(0xFFEEE9ED)),
          _ProfileDetail(
            icon: Icons.mail_outline,
            label: 'Email',
            value: profile['email']?.toString() ?? 'Not supplied',
          ),
        ],
      ),
    );
  }

  Widget _connectionCard(Map<String, Object?> data) => LoackerCard(
    padding: const EdgeInsets.all(7),
    child: Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(7, 2, 7, 3),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: loackerBlush,
                  borderRadius: BorderRadius.all(Radius.circular(20)),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  child: Icon(Icons.wifi, color: loackerAccent, size: 24),
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Connection Mode',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
        _ConnectionOption(
          title: 'Online',
          description: 'Sync sales with the server.',
          selected: !(data['offlineMode']! as bool),
          onTap:
              _busy || data['offlineSession']! as bool
                  ? null
                  : () => _setOfflineMode(false),
        ),
        const SizedBox(height: 3),
        _ConnectionOption(
          title: 'Offline',
          description:
              'Keep sales and presence on this device. Export them for your administrator.',
          selected: data['offlineMode']! as bool,
          onTap: _busy ? null : () => _setOfflineMode(true),
        ),
      ],
    ),
  );

  String _time(Object? value) =>
      value == null
          ? 'Not checked out'
          : DateFormat(
            'dd MMM yyyy, hh:mm a',
          ).format(DateTime.parse(value as String).toLocal());
  @override
  Widget build(BuildContext context) => LoackerPage(
    title: 'Profile',
    child: FutureBuilder<Map<String, Object?>>(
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
        final profile = data['profile'] as Map? ?? const {};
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
            setState(() {
              _data = _load();
            });
            await _data;
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: loackerPagePadding,
            children: [
              _profileCard(profile),
              const SizedBox(height: 16),
              _connectionCard(data),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF1FF),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.info_outline,
                      color: Color(0xFF071F93),
                      size: 27,
                    ),
                    SizedBox(width: 15),
                    Expanded(
                      child: Text(
                        'Your profile and products are supplied by your administrator.',
                        style: TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              LoackerCard(
                padding: EdgeInsets.zero,
                child: ExpansionTile(
                  title: const Text(
                    'Presence & account',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  leading: const Icon(
                    Icons.badge_outlined,
                    color: loackerAccent,
                  ),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  children: [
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
                        child: Text(
                          'Location tracking is active for this shift.',
                        ),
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
                      final distance = sample.event['distanceMeters'];
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.location_on_outlined),
                          title: Text(
                            captured == null
                                ? 'Location sample'
                                : _time(captured),
                          ),
                          subtitle: Text(
                            '${sample.presenceStatus} · '
                            '${distance is num ? '${distance.toStringAsFixed(0)} m from kiosk · ' : ''}'
                            'Accuracy ${accuracy is num ? '${accuracy.toStringAsFixed(0)} m' : 'unknown'} · $result',
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed:
                              _busy
                                  ? null
                                  : () => _export(ExportDataType.sales),
                          icon: const Icon(
                            Icons.file_download_outlined,
                            size: 18,
                          ),
                          label: const Text('Export sales'),
                        ),
                        OutlinedButton.icon(
                          onPressed:
                              _busy
                                  ? null
                                  : () => _export(ExportDataType.presence),
                          icon: const Icon(
                            Icons.location_on_outlined,
                            size: 18,
                          ),
                          label: const Text('Export presence'),
                        ),
                        TextButton.icon(
                          onPressed:
                              _busy
                                  ? null
                                  : () => context.read<AuthCubit>().logout(),
                          icon: const Icon(Icons.logout, size: 18),
                          label: const Text('Sign out'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _ProfileDetail extends StatelessWidget {
  const _ProfileDetail({
    required this.icon,
    required this.label,
    required this.value,
    this.bold = true,
  });
  final IconData icon;
  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: LayoutBuilder(
      builder: (context, bounds) {
        final stacked =
            bounds.maxWidth < 290 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.2;
        final labelText = Text(label, style: const TextStyle(fontSize: 12));
        final valueText = Text(
          value,
          style: TextStyle(
            fontSize: 13,
            height: 1.25,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, color: loackerAccent, size: 22),
            const SizedBox(width: 12),
            if (stacked)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [labelText, const SizedBox(height: 4), valueText],
                ),
              )
            else ...[
              Expanded(flex: 4, child: labelText),
              const SizedBox(width: 8),
              Expanded(flex: 6, child: valueText),
            ],
          ],
        );
      },
    ),
  );
}

class _ConnectionOption extends StatelessWidget {
  const _ConnectionOption({
    required this.title,
    required this.description,
    required this.selected,
    this.onTap,
  });
  final String title;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    checked: selected,
    inMutuallyExclusiveGroup: true,
    enabled: onTap != null,
    child: Material(
      color: selected ? const Color(0xFFFFE9E9) : Colors.transparent,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? loackerAccent : const Color(0xFFA29999),
                size: 24,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      description,
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
