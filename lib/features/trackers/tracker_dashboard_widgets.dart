// ignore_for_file: deprecated_member_use

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/widgets/loacker_page.dart';

class TrackerPanel extends StatelessWidget {
  const TrackerPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE6E6ED)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0C22213B),
          blurRadius: 9,
          offset: Offset(0, 3),
        ),
      ],
    ),
    child: child,
  );
}

class TrackerHero extends StatelessWidget {
  const TrackerHero({super.key, required this.travel});

  final bool travel;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final showArt =
          constraints.maxWidth >= 340 &&
          MediaQuery.textScalerOf(context).scale(20) <= 24;
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFFFFFEFE), Color(0xFFFFEBEE)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: loackerBlush,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  travel
                      ? Icons.calendar_month_rounded
                      : Icons.storefront_rounded,
                  color: loackerAccent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      travel ? 'Travel Plan' : 'Store Visibility',
                      style: const TextStyle(
                        color: loackerPageInk,
                        fontSize: 21,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      travel
                          ? 'Manage your travel schedule'
                          : 'Track and manage store displays',
                      style: const TextStyle(
                        color: Color(0xFF565F72),
                        fontSize: 12,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              if (showArt) ...[
                const SizedBox(width: 4),
                SizedBox(
                  width: 78,
                  height: 52,
                  child: _TrackerArtwork(travel: travel, banner: true),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class TrackerStatusTile extends StatelessWidget {
  const TrackerStatusTile({
    super.key,
    required this.label,
    required this.count,
    required this.icon,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(13);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Color.alphaBlend(
          color.withValues(alpha: selected ? .17 : .07),
          Colors.white,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: color.withValues(alpha: selected ? .7 : .14)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: color.withValues(alpha: .23),
                  width: 3,
                ),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: color),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '$count',
                        style: const TextStyle(
                          color: loackerPageInk,
                          fontSize: 20,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: const TextStyle(
                    color: loackerPageInk,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TrackerEmptyCard extends StatelessWidget {
  const TrackerEmptyCard({
    super.key,
    required this.travel,
    required this.message,
    this.action,
    this.secondaryAction,
  });

  final bool travel;
  final String message;
  final Widget? action;
  final Widget? secondaryAction;

  @override
  Widget build(BuildContext context) => TrackerPanel(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
    child: Column(
      children: [
        SizedBox(
          width: 168,
          height: 86,
          child: _TrackerArtwork(travel: travel),
        ),
        const SizedBox(height: 5),
        Text(
          travel ? 'No trips found' : 'No store visibility found',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: loackerPageInk,
            fontSize: 18,
            height: 1.2,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF565F72), height: 1.35),
        ),
        if (action != null) ...[const SizedBox(height: 10), action!],
        if (secondaryAction != null) secondaryAction!,
      ],
    ),
  );
}

class _TrackerArtwork extends StatelessWidget {
  const _TrackerArtwork({required this.travel, this.banner = false});

  final bool travel;
  final bool banner;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: FittedBox(
      child: SizedBox(
        width: 156,
        height: 92,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 7,
              right: 7,
              bottom: 7,
              child: Container(
                height: 59,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(40),
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFFF3F4), Color(0xFFFFD8DE)],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 31,
              right: 31,
              bottom: 6,
              child: Container(
                height: 9,
                decoration: const BoxDecoration(
                  color: Color(0x18BC001E),
                  borderRadius: BorderRadius.all(Radius.elliptical(48, 5)),
                ),
              ),
            ),
            Transform.rotate(
              angle: -math.pi / 28,
              child: Container(
                width: 70,
                height: 63,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: const Color(0xFFFFCCD4)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x22A6001A),
                      blurRadius: 8,
                      offset: Offset(2, 4),
                    ),
                  ],
                ),
                child: Icon(
                  travel
                      ? banner
                          ? Icons.map_rounded
                          : Icons.calendar_month_rounded
                      : banner
                      ? Icons.shelves
                      : Icons.storefront_rounded,
                  color: loackerAccent,
                  size: 49,
                ),
              ),
            ),
            Positioned(
              right: banner ? 25 : null,
              left: banner ? null : 32,
              bottom: 9,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF3A50), Color(0xFFC70014)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Icon(
                  !travel && banner
                      ? Icons.check_rounded
                      : Icons.location_on_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
