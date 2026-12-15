import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../../core/widgets/shimmer_loading.dart';
import '../../attendance/presentation/coordinate_approval_badge.dart';
import '../../authentication/presentation/import_access_file_flow.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../../sales/data/offline_sales_queue.dart';
import '../../sales/data/return_export_service.dart';
import '../../sales/presentation/return_export_dialog.dart';
import '../../sales/domain/promoter_models.dart';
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _data = _load();
    unawaited(_refreshOnline());
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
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
      if (await tokens.isOfflineSession()) {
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
        // Keep the cached profile while the server is unavailable.
      }
    } catch (_) {
      // Retain the cached profile while offline.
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
    final queue = await OfflineSalesQueue.open();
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
      'profile': profile,
      'localTarget': hasLocalTarget ? localTarget : null,
      'offlineMode': offlineSession,
    };
  }

  void _reload() {
    setState(() {
      _data = _load();
    });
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
        const SnackBar(
          content: Text(
            'Sign in with your employee ID and password to edit your profile.',
          ),
        ),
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
        ],
      ),
    );
  }

  Widget _settingsCard() => LoackerCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(
            'Settings',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        _settingTile(
          Icons.file_upload_outlined,
          'Import access file',
          _importAccessFile,
        ),
        _settingTile(
          Icons.file_download_outlined,
          'Export sales',
          () => _export(ExportDataType.sales),
        ),
        _settingTile(
          Icons.location_on_outlined,
          'Export presence',
          () => _export(ExportDataType.presence),
        ),
        _settingTile(
          Icons.archive_outlined,
          'Export all',
          () => _export(ExportDataType.all),
        ),
        const Divider(
          height: 1,
          indent: 16,
          endIndent: 16,
          color: Color(0xFFEEE9ED),
        ),
        _settingTile(Icons.logout, 'Sign out', () {
          context.read<AuthCubit>().logout();
        }),
      ],
    ),
  );

  Widget _settingTile(IconData icon, String label, VoidCallback onTap) =>
      ListTile(
        leading: Icon(icon, color: loackerAccent, size: 22),
        title: Text(label),
        trailing: const Icon(Icons.chevron_right, size: 20),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minLeadingWidth: 22,
        horizontalTitleGap: 12,
        enabled: !_busy,
        onTap: _busy ? null : onTap,
      );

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
              _settingsCard(),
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
