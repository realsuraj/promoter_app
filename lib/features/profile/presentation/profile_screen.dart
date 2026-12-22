import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../core/network/api_client.dart';
import '../../../core/security/token_store.dart';
import '../../../core/updates/app_version.dart';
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
import 'promoter_photo_gallery.dart';
import 'promoter_photo_upload.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    this.onCheckForUpdates,
    this.installedVersion,
  });

  final VoidCallback? onCheckForUpdates;
  final Future<AppVersion?>? installedVersion;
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_restorePhotoPicker());
    });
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

  Future<void> _restorePhotoPicker() async {
    final tokens = context.read<TokenStore>();
    try {
      if (await tokens.isOfflineSession()) return;
      final owner = await tokens.userId();
      if (owner == null) return;
      final recovered = await recoverPromoterPhoto(owner);
      if (recovered != null &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        await _openPhotoUpload(
          profile: recovered.profile,
          recovered: recovered,
        );
      }
    } catch (_) {
      // A picker cancelled by Android can be opened again from the profile.
    }
  }

  Future<void> _openPhotoUpload({
    required bool profile,
    RecoveredPhoto? recovered,
  }) async {
    final tokens = context.read<TokenStore>();
    final owner = await tokens.userId();
    if (!mounted ||
        owner == null ||
        await tokens.isOfflineSession() ||
        !mounted)
      return;
    final url = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder:
            (_) => PromoterPhotoUpload(
              owner: owner,
              profile: profile,
              recovered: recovered,
            ),
      ),
    );
    if (!mounted || url == null) return;
    if (profile) {
      try {
        final queue = await OfflineSalesQueue.open();
        final current = await queue.localProfile(owner);
        if (current != null)
          await queue.saveProfile(owner, {...current, 'profilePhotoUrl': url});
        if (mounted) _reload();
      } catch (_) {
        if (mounted) unawaited(_refreshOnline());
      }
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            profile ? 'Profile photo updated.' : 'Work photo uploaded.',
          ),
        ),
      );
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
              _ProfilePhoto(
                url: offline ? null : profile['profilePhotoUrl'] as String?,
                onChange:
                    offline ? null : () => _openPhotoUpload(profile: true),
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
          if (profile['locationCity'] case final String city) ...[
            const Divider(height: 1, color: Color(0xFFEEE9ED)),
            _ProfileDetail(
              icon: Icons.location_city_outlined,
              label: 'City',
              value: city,
            ),
          ],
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
          if (!offline) ...[
            const Divider(height: 1, color: Color(0xFFEEE9ED)),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _openPhotoUpload(profile: false),
                icon: const Icon(Icons.file_upload_outlined),
                label: const Text('Upload work photo'),
                style: FilledButton.styleFrom(
                  backgroundColor: loackerAccent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed:
                    () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const PromoterPhotoGallery(),
                      ),
                    ),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('View photos'),
              ),
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  Widget _settingsCard() => LoackerCard(
    padding: EdgeInsets.zero,
    child: _settingsContents(),
  );

  Widget _settingsContents() => Material(
    type: MaterialType.transparency,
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
        if (widget.installedVersion case final installedVersion?)
          FutureBuilder<AppVersion?>(
            future: installedVersion,
            builder:
                (context, snapshot) => ListTile(
                  leading: const Icon(
                    Icons.info_outline,
                    color: loackerAccent,
                    size: 22,
                  ),
                  title: const Text('App version'),
                  subtitle: Text(
                    snapshot.connectionState == ConnectionState.done
                        ? snapshot.data?.label ?? 'Unavailable'
                        : 'Loading…',
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  minLeadingWidth: 22,
                  horizontalTitleGap: 12,
                ),
          ),
        if (widget.onCheckForUpdates case final checkForUpdates?)
          _settingTile(
            Icons.system_update,
            'Check for updates',
            checkForUpdates,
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

class _ProfilePhoto extends StatelessWidget {
  const _ProfilePhoto({required this.url, this.onChange});
  final String? url;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final avatar =
        url == null
            ? const _DefaultAvatar()
            : _UploadedAvatar(key: ValueKey(url), url: url!);
    if (onChange == null) return avatar;
    return SizedBox(
      width: 72,
      height: 72,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topLeft,
            child:
                url == null
                    ? avatar
                    : Tooltip(
                      message: 'View profile photo',
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap:
                            () => showPromoterPhoto(
                              context,
                              url!,
                              'Profile photo',
                            ),
                        child: avatar,
                      ),
                    ),
          ),
          Positioned(
            bottom: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Change profile photo',
              onPressed: onChange,
              style: IconButton.styleFrom(
                backgroundColor: loackerAccent,
                foregroundColor: Colors.white,
                fixedSize: const Size.square(32),
                minimumSize: const Size.square(32),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                side: const BorderSide(color: Colors.white, width: 2),
              ),
              icon: const Icon(Icons.photo_camera_outlined, size: 16),
            ),
          ),
        ],
      ),
    );
  }
}

class _UploadedAvatar extends StatefulWidget {
  const _UploadedAvatar({super.key, required this.url});
  final String url;

  @override
  State<_UploadedAvatar> createState() => _UploadedAvatarState();
}

class _UploadedAvatarState extends State<_UploadedAvatar> {
  late final Future<Uint8List> _image;

  @override
  void initState() {
    super.initState();
    _image = context.read<ApiClient>().promoterPhoto(
      widget.url,
      thumbnail: true,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _image,
    builder:
        (_, snapshot) =>
            snapshot.hasData
                ? CircleAvatar(
                  radius: 31,
                  backgroundColor: loackerBlush,
                  backgroundImage: MemoryImage(snapshot.data!),
                )
                : const _DefaultAvatar(),
  );
}

class _DefaultAvatar extends StatelessWidget {
  const _DefaultAvatar();

  @override
  Widget build(BuildContext context) => const CircleAvatar(
    radius: 31,
    backgroundColor: loackerBlush,
    child: Icon(Icons.person, size: 43, color: Color(0xFFBE000A)),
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
