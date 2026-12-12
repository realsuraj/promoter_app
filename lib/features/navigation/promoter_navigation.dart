import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../attendance/data/attendance_tracking_service.dart';
import '../attendance/presentation/location_setup_screen.dart';
import '../../core/security/token_store.dart';
import '../../core/widgets/loacker_page.dart';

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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_resumeTracking());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_showLocationConsentIfNeeded());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resumeTracking());
    }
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
    super.dispose();
  }

  Future<void> _showLocationConsentIfNeeded() async {
    if (!mounted || await context.read<TokenStore>().locationConsentGiven()) {
      return;
    }
    if (mounted) await showLocationConsentPrompt(context);
  }

  @override
  Widget build(BuildContext context) {
    final selectedIndex = widget.navigationShell.currentIndex;
    return Scaffold(
      body: widget.navigationShell,
      bottomNavigationBar: PromoterBottomBar(
        selectedIndex: selectedIndex,
        onSelected:
            (index) => widget.navigationShell.goBranch(
              index,
              initialLocation: index == selectedIndex,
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
                const labels = ['Sales', 'History', 'Products', 'Profile'];
                const icons = [
                  Icons.shopping_cart_outlined,
                  Icons.assignment_outlined,
                  Icons.inventory_2_outlined,
                  Icons.person_outline,
                ];
                final compact = MediaQuery.sizeOf(context).height < 500;
                final itemWidth = constraints.maxWidth / labels.length;
                final itemHeight = compact ? 48.0 : 56.0;

                return SizedBox(
                  height: itemHeight,
                  child: Stack(
                    children: [
                      // One continuous indicator glides between tabs and
                      // highlights both the icon and its label.
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeInOutCubic,
                        left: itemWidth * selectedIndex + 3,
                        top: 1,
                        width: itemWidth - 6,
                        height: itemHeight - 2,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: loackerBlush,
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                      ),
                      Row(
                        children: List.generate(labels.length, (index) {
                          final selected = selectedIndex == index;
                          return Expanded(
                            child: Semantics(
                              selected: selected,
                              button: true,
                              label: labels[index],
                              child: InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: () => onSelected(index),
                                child: SizedBox.expand(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      AnimatedScale(
                                        scale: selected ? 1.08 : 1,
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        child:
                                            selected && index == 2
                                                ? const LoackerBoxIcon(size: 24)
                                                : Icon(
                                                  icons[index],
                                                  color:
                                                      selected
                                                          ? loackerAccent
                                                          : const Color(
                                                            0xFF454B62,
                                                          ),
                                                  size: compact ? 21 : 24,
                                                ),
                                      ),
                                      const SizedBox(height: 2),
                                      AnimatedDefaultTextStyle(
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        style: TextStyle(
                                          color:
                                              selected
                                                  ? loackerAccent
                                                  : loackerPageInk,
                                          fontSize: compact ? 11 : 12,
                                          fontWeight:
                                              selected
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                        ),
                                        child: Text(labels[index]),
                                      ),
                                    ],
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
