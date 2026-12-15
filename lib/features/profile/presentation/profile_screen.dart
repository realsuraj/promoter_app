import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../../attendance/data/attendance_tracking_service.dart';
import '../../attendance/domain/local_attendance_day.dart';
import '../../attendance/domain/attendance_timeline.dart';
import '../../attendance/domain/shift_schedule.dart';
import '../../attendance/presentation/coordinate_approval_badge.dart';
import '../../authentication/presentation/import_access_file_flow.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../../sales/data/return_export_service.dart';
import '../../sales/presentation/return_export_dialog.dart';
import '../../sales/domain/promoter_models.dart';
import 'presence_shift_table.dart';
import 'edit_profile_dialog.dart';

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
  bool _refreshingOnline = false;
  AttendanceSnapshot? _lastAttendance;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _data = _load();
    unawaited(_refreshOnline());
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _reload();
        unawaited(_refreshOnline(refreshProfile: false));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _reload();
      unawaited(_refreshOnline());
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refreshOnline({bool refreshProfile = true}) async {
    if (_refreshingOnline) return;
    final tokens = context.read<TokenStore>();
    final api = context.read<ApiClient>();
    _refreshingOnline = true;
    try {
      if (await tokens.isOfflineSession() || await tokens.isBackendDisabled()) {
        return;
      }
      final ownerId = await tokens.userId();
      if (ownerId == null) return;
      try {
        final queue = await OfflineSalesQueue.open();
        if (refreshProfile ||
            (await queue.localProfile(ownerId))?['coordinateRequestStatus'] ==
                'PENDING') {
          final profile = await api.getPromoterProfile();
          await queue.saveProfile(ownerId, profile.toJson());
          if (mounted) _reload();
        }
      } catch (_) {
        // The local profile and saved fixes can still be read.
      }
      final attendance = await api.getAttendanceToday();
      if (mounted) setState(() => _lastAttendance = attendance);
    } catch (_) {
      // Retain the most recent server result while offline.
    } finally {
      _refreshingOnline = false;
    }
  }

  Future<Map<String, Object?>> _load() async {
    final tokens = context.read<TokenStore>();
    final ownerId = await tokens.userId();
    if (ownerId == null)
      throw StateError('Import your administrator access file.');
    final offlineSession = await tokens.isOfflineSession();
    final backendDisabled = await tokens.isBackendDisabled();
    final punchedAt = await tokens.punchedInAt();
    final punchedShiftEnd = await tokens.punchedInShiftEnd();
    final queue = await OfflineSalesQueue.open();
    await queue.linkLegacyAttendance(ownerId);
    final profile = await queue.localProfile(ownerId);
    final localTarget = await queue.readSnapshot(ownerId, 'target_location');
    final hasLocalTarget =
        localTarget is Map &&
        profile?['locationId'] != null &&
        localTarget['locationId'] == profile?['locationId'] &&
        PromoterProfile.validCoordinates(
          (localTarget['latitude'] as num?)?.toDouble(),
          (localTarget['longitude'] as num?)?.toDouble(),
        );
    return {
      'ownerId': ownerId,
      'profile': profile,
      'locationEvents': await queue.locationEvents(ownerId),
      'attendanceDays': await queue.attendanceDays(ownerId),
      'punches': await queue.presence(ownerId),
      'activePunchId': await tokens.punchedPresenceId(),
      'punchExpiry': punchedShiftEnd,
      'oneMinute':
          await queue.readSnapshot(
            ownerId,
            AttendanceTrackingService.oneMinutePreference,
          ) ==
          true,
      'trackingStatus': await AttendanceTrackingService.androidTrackingStatus(),
      'hasLocalTarget': hasLocalTarget,
      'localTarget': hasLocalTarget ? localTarget : null,
      'offlineMode': offlineSession || backendDisabled,
      'punchedIn':
          punchedAt != null &&
          punchedShiftEnd != null &&
          punchedAt.isBefore(DateTime.now().toUtc()) &&
          DateTime.now().toUtc().isBefore(punchedShiftEnd),
    };
  }

  void _reload() {
    setState(() {
      _data = _load();
    });
  }

  Future<void> _setOneMinute(String ownerId, bool enabled, bool active) async {
    final tracker = context.read<AttendanceTrackingService>();
    await (await OfflineSalesQueue.open()).saveSnapshot(
      ownerId,
      AttendanceTrackingService.oneMinutePreference,
      enabled,
    );
    if (mounted) _reload();
    if (active) {
      try {
        await tracker.start();
      } on Exception {
        // The scheduled refresh retries the saved preference.
      }
    }
  }

  Future<void> _setOfflineMode(bool offline) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final tokens = context.read<TokenStore>();
      final attendance = context.read<AttendanceTrackingService?>();
      if (await tokens.isOfflineSession() && !offline) {
        throw StateError(
          'Sign out, then sign in with your employee ID and account password to go online.',
        );
      }
      if (await tokens.isOfflineSession() ||
          await tokens.isBackendDisabled() == offline) {
        return;
      }
      await tokens.setBackendDisabled(offline);
      if (mounted) {
        _reload();
        if (!offline) unawaited(_refreshOnline());
      }
      await attendance?.resumeIfPunchedIn();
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

  Future<void> _export(ExportDataType type) =>
      showReturnExport(context, context.read<TokenStore>().userId(), type);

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

  Future<void> _editProfile(Map profile, bool offline) async {
    if (_busy) return;
    if (offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Go online to edit your profile.')),
      );
      return;
    }
    final api = context.read<ApiClient>();
    final tokens = context.read<TokenStore>();
    setState(() => _busy = true);
    try {
      final ownerId = await tokens.userId();
      if (ownerId == null || !mounted) return;
      final updated = await showEditProfileDialog(
        context,
        profile,
        api.updatePromoterProfile,
      );
      if (updated == null || !mounted) return;
      if (await tokens.userId() != ownerId) return;
      await (await OfflineSalesQueue.open()).saveProfile(
        ownerId,
        updated.toJson(),
      );
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Profile updated.')));
    } catch (_) {
      if (!mounted) return;
      unawaited(_refreshOnline());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not refresh the saved profile.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _profileCard(Map profile, Map? localTarget, bool offline) {
    final hasCoordinates =
        profile['latitude'] is num && profile['longitude'] is num;
    final coordinates =
        hasCoordinates
            ? '${(profile['latitude'] as num).toStringAsFixed(6)}, ${(profile['longitude'] as num).toStringAsFixed(6)} · within ${((profile['geofenceRadiusMeters'] as num?)?.toDouble() ?? 10).toStringAsFixed(0)} m'
            : localTarget == null
            ? 'Not registered'
            : '${(localTarget['latitude'] as num).toStringAsFixed(6)}, ${(localTarget['longitude'] as num).toStringAsFixed(6)} · registered on this phone';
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
                tooltip: 'Edit profile',
                onPressed:
                    _busy || profile.isEmpty
                        ? null
                        : () => _editProfile(profile, offline),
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
          if (profile['coordinateRequestStatus'] == 'APPROVED')
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: CoordinateApprovalBadge(),
              ),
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
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : _importAccessFile,
              icon: const Icon(Icons.file_upload_outlined),
              label: const Text('Import access file'),
            ),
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
          onTap: _busy ? null : () => _setOfflineMode(false),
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

  String _recordingStatus(PromoterProfile? profile, Map<String, Object?> data) {
    if (profile == null || !profile.hasLocationAndShift) {
      return 'Ask your administrator to assign a kiosk and shift.';
    }
    if (data['punchedIn'] != true)
      return 'Punch in on Sales to start GPS recording.';
    return switch (data['trackingStatus']) {
      'ACQUIRING' => 'Looking for a fresh GPS fix.',
      'LOCATION_UNAVAILABLE' =>
        'GPS fix unavailable. Turn on location and move to a spot with a clearer signal. The app will retry.',
      'SAVE_FAILED' =>
        'The last GPS fix could not be saved. The app will retry.',
      'STOPPED' =>
        'Background recording is stopped. Check precise location and background permission.',
      _ => 'GPS recording is active.',
    };
  }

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
        if (!snapshot.hasData) {
          return ListView(
            padding: loackerPagePadding,
            children: const [
              ShimmerLoading(
                label: 'Loading profile',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ShimmerBar(width: 62, height: 62, radius: 31),
                        SizedBox(width: 14),
                        Expanded(child: ShimmerBar(height: 24)),
                      ],
                    ),
                    SizedBox(height: 16),
                    ShimmerBar(height: 176, radius: 17),
                    SizedBox(height: 16),
                    ShimmerBar(height: 72, radius: 17),
                  ],
                ),
              ),
            ],
          );
        }
        final data = snapshot.data!;
        final profile = data['profile'] as Map? ?? const {};
        final locationEvents =
            data['locationEvents']! as List<QueuedLocationEvent>;
        final attendance = data['offlineMode'] == true ? null : _lastAttendance;
        final now = DateTime.now();
        final profileModel =
            profile.isNotEmpty
                ? PromoterProfile.fromJson(Map<String, dynamic>.from(profile))
                : null;
        final window =
            profileModel == null
                ? null
                : ShiftSchedule.forWorkDate(profileModel, now);
        final dayId =
            profileModel == null
                ? null
                : LocalAttendanceDay.fromProfile(profileModel, now)['id'];
        final interval =
            data['oneMinute'] == true
                ? 1
                : profileModel?.presenceIntervalMinutes;
        final todayEvents = locationEvents
            .where((sample) {
              if (sample.event['attendanceDayId'] != null)
                return sample.event['attendanceDayId'] == dayId;
              final at = DateTime.tryParse(
                sample.event['capturedAt']?.toString() ?? '',
              );
              return at != null &&
                  window != null &&
                  !at.isBefore(window.start) &&
                  at.isBefore(window.end);
            })
            .toList(growable: false);
        return RefreshIndicator(
          onRefresh: () async {
            setState(() {
              _data = _load();
            });
            await _data;
            if (mounted) await _refreshOnline();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: loackerPagePadding,
            children: [
              _profileCard(
                profile,
                data['localTarget'] as Map?,
                data['offlineMode'] == true,
              ),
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
                        'Your administrator manages your kiosk assignment and products.',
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
                  subtitle:
                      profileModel == null
                          ? null
                          : Text(
                            'GPS every $interval min · ${todayEvents.length} saved',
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
                      'Presence',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(_recordingStatus(profileModel, data)),
                    if (profileModel?.hasGeofence == false &&
                        data['hasLocalTarget'] != true)
                      const Text(
                        'Ask your administrator to set the kiosk coordinates for attendance tracking.',
                      ),
                    if (profileModel != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Record every minute'),
                        subtitle: Text(
                          'Assigned interval: ${profileModel.presenceIntervalMinutes} min',
                        ),
                        value: data['oneMinute'] == true,
                        onChanged:
                            (enabled) => _setOneMinute(
                              data['ownerId']! as String,
                              enabled,
                              data['punchedIn'] == true,
                            ),
                      ),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Samples saved this shift: ${todayEvents.length}',
                            ),
                            if (attendance != null) ...[
                              Text(
                                'Attendance: ${AttendanceTimeline.label(attendance.dailyStatus)}',
                              ),
                              Text(
                                'Recorded time: ${attendance.verifiedSeconds ~/ 60} minutes',
                              ),
                              Text(
                                'Current status: ${AttendanceTimeline.label(attendance.presenceStatus == 'LOCATION_UNCONFIGURED' && data['hasLocalTarget'] == true ? 'DEVICE_KIOSK_REPORTED' : attendance.presenceStatus)}',
                              ),
                            ] else
                              const Text(
                                'Saved GPS fixes appear here, including fixes waiting to sync.',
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
                    PresenceShiftTable(
                      days:
                          data['attendanceDays']! as List<Map<String, Object?>>,
                      punches: data['punches']! as List<Map<String, Object?>>,
                      samples: locationEvents,
                      deviceTarget: data['localTarget'] as Map?,
                      radius: profileModel?.geofenceRadiusMeters ?? 10,
                      now: now,
                      activePunchId: data['activePunchId'] as String?,
                      punchExpiry: data['punchExpiry'] as DateTime?,
                    ),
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
                        OutlinedButton.icon(
                          onPressed:
                              _busy ? null : () => _export(ExportDataType.all),
                          icon: const Icon(Icons.archive_outlined, size: 18),
                          label: const Text('Export all'),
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
