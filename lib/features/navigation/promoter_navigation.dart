import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../attendance/data/attendance_tracking_service.dart';
import '../attendance/presentation/location_setup_screen.dart';
import '../../core/security/token_store.dart';
import '../inventory/data/inventory_sync.dart';
import '../profile/presentation/promoter_photo_upload.dart';
import '../sales/data/offline_sales_queue.dart';

class PunchInNotification extends Notification {
  PunchInNotification({this.addMore = false, this.openCamera = false});
  final bool addMore, openCamera;
}

/// Hosts the primary tabs in a stateful shell so each tab keeps its own
/// navigator and screen state while the user switches between sections.
class PromoterNavigation extends StatefulWidget {
  const PromoterNavigation({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<PromoterNavigation> createState() => _PromoterNavigationState();
}

class _PromoterNavigationState extends State<PromoterNavigation>
    with WidgetsBindingObserver {
  InventorySync? _inventory;
  StreamSubscription<List<ConnectivityResult>>? _network;
  Timer? _retryInventory;
  bool _photoPromptOpen = false;
  bool _wasBackgrounded = false;
  bool _starting = true;
  bool _checkingAccess = false;
  String? _uploadedPunchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_resumeTracking());
    _inventory = context.read<InventorySync?>();
    if (_inventory != null) {
      _network = Connectivity().onConnectivityChanged.listen((levels) {
        if (levels.any((level) => level != ConnectivityResult.none)) {
          _syncInventory(pendingOnly: false);
        } else {
          _inventory?.markOffline();
        }
      }, onError: (Object _) {});
      _retryInventory = Timer.periodic(const Duration(seconds: 45), (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          _syncInventory();
        }
      });
      _syncInventory();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_onOpen()));
  }

  Future<void> _onOpen() async {
    try {
      await _showLocationConsentIfNeeded();
    } finally {
      _starting = false;
    }
    await _showPunchPhotoIfNeeded();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _wasBackgrounded = true;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeTracking());
      _syncInventory();
      if (_wasBackgrounded && !_starting && !_checkingAccess) {
        unawaited(_checkAccessThenPhotos());
      }
      _wasBackgrounded = false;
    }
  }

  Future<void> _checkAccessThenPhotos() async {
    await _showLocationConsentIfNeeded(activeOnly: true);
    if (mounted) await _showPunchPhotoIfNeeded();
  }

  Future<void> _showPunchPhotoIfNeeded({
    bool addMore = false,
    bool openCamera = false,
  }) async {
    if (!mounted || _starting || _photoPromptOpen) return;
    _photoPromptOpen = true;
    final tokens = context.read<TokenStore>();
    try {
      if (await tokens.isOfflineSession() ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent == false)
        return;
      final owner = await tokens.userId();
      final punchId = await tokens.punchedPresenceId();
      final shiftEnd = await tokens.punchedInShiftEnd();
      if (owner == null ||
          punchId == null ||
          (!addMore && punchId == _uploadedPunchId) ||
          shiftEnd == null ||
          !DateTime.now().isBefore(shiftEnd)) {
        return;
      }
      final queue = await OfflineSalesQueue.open();
      const completedPhoto = 'uploaded_punch_photo';
      if (!addMore &&
          await queue.readSnapshot(owner, completedPhoto) == punchId)
        return;
      final recovered = await recoverPromoterPhoto(owner, punchId: punchId);
      if (!mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          await tokens.userId() != owner ||
          await tokens.punchedPresenceId() != punchId ||
          !mounted) {
        return;
      }
      final url = await Navigator.of(context, rootNavigator: true).push<String>(
        MaterialPageRoute(
          builder:
              (_) => PromoterPhotoUpload.attendance(
                owner: owner,
                punchId: punchId,
                recovered: recovered,
                openCamera: openCamera,
              ),
        ),
      );
      if (url == null) return;
      _uploadedPunchId = punchId;
      await queue.saveSnapshot(owner, completedPhoto, punchId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Store photos added to attendance.')),
        );
      }
    } catch (error) {
      debugPrint('Could not open punch-in photo: ${error.runtimeType}');
    } finally {
      _photoPromptOpen = false;
    }
  }

  void _syncInventory({bool pendingOnly = true}) {
    final work = _inventory?.synchronize(pendingOnly: pendingOnly);
    if (work != null) unawaited(work.catchError((Object _) {}));
  }

  Future<void> _resumeTracking() async {
    try {
      await context.read<AttendanceTrackingService>().resumeIfPunchedIn();
    } catch (error) {
      if (!mounted) return;
      final detail =
          error is PlatformException ? error.message : error.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Attendance tracking could not resume. $detail'),
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_network?.cancel());
    _retryInventory?.cancel();
    super.dispose();
  }

  Future<void> _showLocationConsentIfNeeded({bool activeOnly = false}) async {
    if (!mounted || _checkingAccess) return;
    _checkingAccess = true;
    try {
      final tokens = context.read<TokenStore>();
      final end = await tokens.punchedInShiftEnd();
      final active = end != null && await tokens.isPunchedInFor(end);
      if (activeOnly && !active) return;
      final consent = await tokens.locationConsentGiven();
      if (!mounted) return;
      final issue =
          active && consent
              ? await context
                  .read<AttendanceTrackingService>()
                  .checkAndReportAccess()
              : null;
      if (consent && issue == null) return;
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (await showLocationConsentPrompt(context, issue: issue) &&
          active &&
          mounted) {
        await _resumeTracking();
      }
    } on PlatformException {
      // The tracking service retries on its next authorization check.
    } finally {
      _checkingAccess = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedIndex = widget.navigationShell.currentIndex;
    return NotificationListener<PunchInNotification>(
      onNotification: (event) {
        unawaited(
          _showPunchPhotoIfNeeded(
            addMore: event.addMore,
            openCamera: event.openCamera,
          ),
        );
        return true;
      },
      child: Scaffold(
        body: widget.navigationShell,
        bottomNavigationBar: PromoterBottomBar(
          selectedIndex: selectedIndex,
          onSelected:
              (index) => widget.navigationShell.goBranch(
                index,
                initialLocation: index == selectedIndex,
              ),
        ),
      ),
    );
  }
}

class PromoterBottomBar extends StatelessWidget {
  const PromoterBottomBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.vertical(top: Radius.circular(23)),
      border: Border.fromBorderSide(BorderSide(color: Color(0xFFEDE8E8))),
      boxShadow: [
        BoxShadow(
          color: Color(0x05000000),
          blurRadius: 8,
          offset: Offset(0, -2),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(23)),
      child: Material(
        color: Colors.white,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              5,
              MediaQuery.sizeOf(context).height < 500 ? 4 : 6,
              5,
              MediaQuery.sizeOf(context).height < 500 ? 6 : 8,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const tabs = [
                  (
                    label: 'Sales',
                    icon: Icons.storefront_outlined,
                    selectedIcon: Icons.storefront_rounded,
                  ),
                  (
                    label: 'History',
                    icon: Icons.receipt_long_outlined,
                    selectedIcon: Icons.receipt_long_rounded,
                  ),
                  (
                    label: 'Inventory',
                    icon: Icons.inventory_2_outlined,
                    selectedIcon: Icons.inventory_2_rounded,
                  ),
                  (
                    label: 'Profile',
                    icon: Icons.person_outline_rounded,
                    selectedIcon: Icons.person_rounded,
                  ),
                ];
                final compact = MediaQuery.sizeOf(context).height < 500;
                final fontSize = compact ? 10.0 : 11.0;
                final labelHeight = MediaQuery.textScalerOf(
                  context,
                ).scale(fontSize);
                final itemWidth = constraints.maxWidth / tabs.length;
                final pillWidth = itemWidth.clamp(0.0, 50.0).toDouble();
                final pillHeight = compact ? 25.0 : 29.0;
                final motion =
                    MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 240);

                return SizedBox(
                  height: pillHeight + labelHeight + 13,
                  child: Stack(
                    children: [
                      AnimatedPositionedDirectional(
                        duration: motion,
                        curve: Curves.easeOutCubic,
                        start:
                            itemWidth * selectedIndex +
                            (itemWidth - pillWidth) / 2,
                        top: 2,
                        width: pillWidth,
                        height: pillHeight,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0xFFFFEEEB),
                            borderRadius: BorderRadius.all(Radius.circular(16)),
                          ),
                        ),
                      ),
                      Row(
                        children: List.generate(tabs.length, (index) {
                          final tab = tabs[index];
                          final selected = selectedIndex == index;
                          final color =
                              selected
                                  ? const Color(0xFFB91520)
                                  : const Color(0xFF525765);
                          return Expanded(
                            child: Semantics(
                              selected: selected,
                              button: true,
                              label: tab.label,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => onSelected(index),
                                child: ExcludeSemantics(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Column(
                                      children: [
                                        SizedBox(
                                          height: pillHeight,
                                          child: Center(
                                            child: Icon(
                                              selected
                                                  ? tab.selectedIcon
                                                  : tab.icon,
                                              color: color,
                                              size: compact ? 19 : 22,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        AnimatedDefaultTextStyle(
                                          duration: motion,
                                          curve: Curves.easeOutCubic,
                                          style: TextStyle(
                                            color: color,
                                            fontSize: fontSize,
                                            height: 1.1,
                                            fontWeight:
                                                selected
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                          ),
                                          child: Text(
                                            tab.label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}
