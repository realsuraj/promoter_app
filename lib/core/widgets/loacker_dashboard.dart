import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../network/api_client.dart';
import 'loacker_brand.dart';

/// Responsive home layout with attendance controls and a dedicated sales area.
class LoackerHomeLayout extends StatelessWidget {
  const LoackerHomeLayout({
    super.key,
    required this.headerBuilder,
    required this.punchBuilder,
    required this.summary,
    required this.action,
    required this.recentSales,
  });

  final Widget Function(bool compact) headerBuilder;
  final Widget Function(double tileHeight, bool compact) punchBuilder;
  final Widget summary;
  final Widget action;
  final Widget recentSales;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final wide =
          bounds.maxWidth >= 600 && bounds.maxWidth > bounds.maxHeight * 1.2;
      final compact = bounds.maxWidth < 400 || bounds.maxHeight < 560;
      final gap = compact ? 8.0 : 12.0;
      final padding = bounds.maxWidth < 400 ? 12.0 : 16.0;
      final summaryHeight = compact ? 60.0 : 76.0;
      final tileHeight = compact ? 60.0 : 68.0;
      final buttonHeight = compact ? 46.0 : 52.0;
      if (wide) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: ClampingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: bounds.maxHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: padding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            headerBuilder(true),
                            const SizedBox(height: 4),
                            SizedBox(height: 48, child: summary),
                          ],
                        ),
                      ),
                      SizedBox(width: padding),
                      Expanded(
                        child: Column(
                          children: [
                            punchBuilder(60, true),
                            const SizedBox(height: 6),
                            SizedBox(
                              height: 48,
                              width: double.infinity,
                              child: action,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: gap),
                  recentSales,
                ],
              ),
            ),
          ),
        );
      }
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                padding,
                compact ? 8 : 12,
                padding,
                16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KeyedSubtree(
                    key: const ValueKey('home-location-section'),
                    child: headerBuilder(compact),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: gap),
                    child: punchBuilder(tileHeight, compact),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: gap),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          key: const ValueKey('home-summary-section'),
                          height: summaryHeight,
                          child: summary,
                        ),
                        SizedBox(height: compact ? 6 : 10),
                        SizedBox(
                          key: const ValueKey('home-action-section'),
                          height: buttonHeight,
                          child: action,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: gap + 4),
                  recentSales,
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class LoackerGreeting extends StatefulWidget {
  const LoackerGreeting({
    super.key,
    required this.name,
    required this.details,
    required this.trailing,
    this.profilePhotoUrl,
    this.compact = false,
  });
  final String name;
  final Widget details;
  final Widget trailing;
  final String? profilePhotoUrl;
  final bool compact;

  @override
  State<LoackerGreeting> createState() => _LoackerGreetingState();
}

class _LoackerGreetingState extends State<LoackerGreeting> {
  Future<Uint8List>? _photo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadPhoto();
  }

  @override
  void didUpdateWidget(covariant LoackerGreeting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profilePhotoUrl != widget.profilePhotoUrl) _loadPhoto();
  }

  void _loadPhoto() {
    final url = widget.profilePhotoUrl;
    _photo =
        url == null || url.isEmpty
            ? null
            : context.read<ApiClient>().promoterPhoto(url, thumbnail: true);
  }

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      FutureBuilder<Uint8List>(
        future: _photo,
        builder:
            (context, snapshot) => Container(
              width: widget.compact ? 62 : 78,
              height: widget.compact ? 80 : 100,
              padding: const EdgeInsets.all(3),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE9C8C8)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: ColoredBox(
                  color: const Color(0xFFFBE5E6),
                  child:
                      snapshot.hasData
                          ? Image.memory(snapshot.data!, fit: BoxFit.cover)
                          : Icon(
                            Icons.person,
                            size: widget.compact ? 34 : 42,
                            color: loackerRed,
                          ),
                ),
              ),
            ),
      ),
      SizedBox(width: widget.compact ? 10 : 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Promoter',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: .6,
                          color: loackerRed,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Hello, ${widget.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: widget.compact ? 17 : 21,
                          fontWeight: FontWeight.w700,
                          color: loackerInk,
                          height: 1.15,
                        ),
                      ),
                    ],
                  ),
                ),
                widget.trailing,
              ],
            ),
            const SizedBox(height: 8),
            widget.details,
          ],
        ),
      ),
    ],
  );
}

class LoackerLocationRow extends StatelessWidget {
  const LoackerLocationRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.trailing,
  });
  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 16, color: loackerRed),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          value,
          semanticsLabel: '$label: $value',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: loackerInk,
          ),
        ),
      ),
      if (trailing != null) trailing!,
    ],
  );
}

class LoackerPunchTile extends StatelessWidget {
  const LoackerPunchTile({
    super.key,
    required this.filled,
    required this.label,
    required this.subtitle,
    required this.onPressed,
    this.height = 68,
    this.subtitleWidget,
  });
  final bool filled;
  final String label;
  final String subtitle;
  final VoidCallback? onPressed;
  final double height;
  final Widget? subtitleWidget;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: height),
    child: FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: Size.fromHeight(height),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        backgroundColor: filled ? loackerRed : Colors.white,
        foregroundColor: filled ? Colors.white : loackerRed,
        disabledBackgroundColor:
            filled ? const Color(0xFFFCECEA) : const Color(0xFFF6F6F8),
        disabledForegroundColor: const Color(0xFF777B86),
        side: BorderSide(
          color: onPressed == null ? const Color(0xFFE2DDE0) : loackerRed,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          subtitleWidget ??
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
        ],
      ),
    ),
  );
}

class LoackerShortcut extends StatelessWidget {
  const LoackerShortcut({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.description,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? description;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: description ?? label,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: loackerRed,
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        minimumSize: const Size(0, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );
}

class LoackerShortcutRow extends StatelessWidget {
  const LoackerShortcutRow({super.key, required this.actions});
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('home-shortcuts'),
    children: [
      for (var i = 0; i < actions.length; i++) ...[
        if (i > 0)
          Container(width: 1, height: 30, color: const Color(0xFFE4DEDC)),
        Expanded(child: actions[i]),
      ],
    ],
  );
}
