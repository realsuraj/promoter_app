import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../attendance/data/attendance_tracking_service.dart';
import '../attendance/presentation/location_setup_screen.dart';
import '../../core/security/token_store.dart';
import '../../core/widgets/kiosk_icon.dart';

/// Hosts the primary tabs in a stateful shell so each tab keeps its own
/// navigator and screen state while the user switches between sections.
class PromoterNavigation extends StatefulWidget {
  const PromoterNavigation({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<PromoterNavigation> createState() => _PromoterNavigationState();
}

class _PromoterNavigationState extends State<PromoterNavigation> {
  @override
  void initState() {
    super.initState();
    unawaited(context.read<AttendanceTrackingService>().resumeIfPunchedIn());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_showLocationConsentIfNeeded());
    });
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
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected:
            (index) => widget.navigationShell.goBranch(
              index,
              // Selecting the current tab returns to its root screen.
              initialLocation: index == selectedIndex,
            ),
        destinations: const [
          NavigationDestination(
            icon: KioskIcon('cart', color: Color(0xFF64748B)),
            selectedIcon: KioskIcon('cart', color: Color(0xFF1157B1)),
            label: 'Sales',
          ),
          NavigationDestination(
            icon: KioskIcon('history', color: Color(0xFF64748B)),
            selectedIcon: KioskIcon('history', color: Color(0xFF1157B1)),
            label: 'History',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined, color: Color(0xFF64748B)),
            selectedIcon: Icon(Icons.inventory_2, color: Color(0xFF1157B1)),
            label: 'Products',
          ),
          NavigationDestination(
            icon: KioskIcon('employee', color: Color(0xFF64748B)),
            selectedIcon: KioskIcon('employee', color: Color(0xFF1157B1)),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
